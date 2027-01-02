import 'dart:async';
import 'dart:io';
import 'dart:math';

/// 节点「敲门」延迟：只 TCP 连到节点服务器自己的 host:port。
///
/// 用户 2026-12-28 00:13 定版：平时排序/选快慢只用这一种探针——
/// 不打任何站点，所以既不会被站点限频，量级也和路由器后台的延迟可比。
/// 返回毫秒；连不上返回 -1。
Future<int> tcpKnock(String host, int port, {int timeoutMs = 2500}) async {
  if (host.isEmpty || port <= 0) return -1;
  final watch = Stopwatch()..start();
  Socket? socket;
  try {
    socket = await Socket.connect(
      host,
      port,
      timeout: Duration(milliseconds: timeoutMs),
    );
    return watch.elapsedMilliseconds;
  } catch (_) {
    return -1;
  } finally {
    try {
      socket?.destroy();
    } catch (_) {}
    watch.stop();
  }
}

/// 一次 204 探测结果。[limited] 表示失败原因全部是探针地址被限频/停用，
/// 不能据此判定节点或端口不通，更不能把节点写进 dead 名单。
class ProbeOutcome {
  const ProbeOutcome({required this.ok, this.limited = false});

  final bool ok;
  final bool limited;
}

/// 从还没试过的探针地址里选下一个：优先没被停用的；全被停用时也按顺序试一个
/// （不能因为旧地址还在停用期就 0 次尝试直接判端口不通）。
String? nextProbeUrl(
  List<String> urls,
  Set<String> tried,
  bool Function(String host) blocked,
) {
  final remaining = urls.where((url) => !tried.contains(url)).toList();
  if (remaining.isEmpty) return null;
  String hostOf(String url) => Uri.tryParse(url)?.host ?? url;
  for (final url in remaining) {
    if (!blocked(hostOf(url))) return url;
  }
  return remaining.first;
}

/// 探针限频器（用户 2026-12-28 00:13 要求「探针太频繁会被站点限制」）。
///
/// 三条硬口径：
/// 1. 同一出口对同一探针地址限频：默认 0.7 秒一次起，失败按 2 的幂退避到 60 秒；
/// 2. 每次探针前加随机抖动，避免整点撞在一起；
/// 3. 遇到 403/429 立刻停用该地址 10 分钟，并换下一个回退地址（不换出口）。
class ProbeGovernor {
  ProbeGovernor._();

  static final ProbeGovernor I = ProbeGovernor._();

  /// 同一地址两次探针的最小间隔
  static const int minGapMs = 700;

  /// 失败退避上限
  static const int maxGapMs = 60000;

  /// 403/429 之后该地址停用多久
  static const int forbiddenMs = 10 * 60 * 1000;

  final Map<String, int> _nextAllowed = {};
  final Map<String, int> _blockedUntil = {};
  final Map<String, int> _failStreak = {};
  final Map<String, int> _sent = {};
  final Map<String, int> _forbidden = {};
  final Random _rnd = Random();

  /// 每个地址一条排队链：同一地址的并发探针必须**串行**过闸，
  /// 否则几个 Future 同时读到的都是同一个 _nextAllowed，一起放行 = 没限频
  /// （用户 2026-12-28 01:42 第 18 条）。
  final Map<String, Future<void>> _tail = {};

  bool blocked(String host) => _now() < (_blockedUntil[host] ?? 0);

  /// 该地址累计发过多少次探针（给日志/界面看）
  int sentCount(String host) => _sent[host] ?? 0;

  int forbiddenCount(String host) => _forbidden[host] ?? 0;

  /// 限频 + 抖动：同一地址串行排队，等到允许的时点再放行
  Future<void> waitTurn(String host) {
    final prev = _tail[host] ?? Future<void>.value();
    final completer = Completer<void>();
    final mine = completer.future;
    _tail[host] = mine;
    final task = prev.then((_) async {
      try {
        final wait = (_nextAllowed[host] ?? 0) - _now() + _rnd.nextInt(180);
        if (wait > 0) {
          await Future<void>.delayed(Duration(milliseconds: wait));
        }
        _nextAllowed[host] = _now() + minGapMs;
        _sent[host] = (_sent[host] ?? 0) + 1;
      } finally {
        if (!completer.isCompleted) completer.complete();
        if (identical(_tail[host], mine)) _tail.remove(host);
      }
    });
    return task;
  }

  void noteOk(String host) {
    _failStreak.remove(host);
  }

  void noteFail(String host) {
    final streak = (_failStreak[host] ?? 0) + 1;
    _failStreak[host] = streak;
    // 2 的幂退避，封顶 maxGapMs（60000）：以前算到 1<<6 只有 44.8 秒，
    // 和注释/口径写的 60 秒不一致
    final backoff = min(maxGapMs, minGapMs * (1 << min(streak, 7)));
    _nextAllowed[host] = _now() + backoff;
  }

  /// 403/429：这个地址先别用了，10 分钟后再试
  void noteForbidden(String host) {
    _blockedUntil[host] = _now() + forbiddenMs;
    _forbidden[host] = (_forbidden[host] ?? 0) + 1;
  }

  /// 从回退地址里挑第一个「没被停用」的；全被停用就返回第一个（宁可试也别空转）
  String? pick(List<String> urls) {
    for (final url in urls) {
      final host = Uri.tryParse(url)?.host ?? url;
      if (!blocked(host)) return url;
    }
    return urls.isEmpty ? null : urls.first;
  }

  String describe(List<String> urls) {
    final parts = <String>[];
    for (final url in urls) {
      final host = Uri.tryParse(url)?.host ?? url;
      final flag = blocked(host) ? '停用' : '可用';
      parts.add('$host $flag/${sentCount(host)}次');
    }
    return parts.join('、');
  }

  /// 结构化一行：探针次数 / 停用次数 / 当前状态（写进 egress.log）
  String statsLine(List<String> urls) {
    final parts = <String>[];
    for (final url in urls) {
      final host = Uri.tryParse(url)?.host ?? url;
      parts.add(
        '$host sent=${sentCount(host)} forbidden=${forbiddenCount(host)} '
        'streak=${_failStreak[host] ?? 0} ${blocked(host) ? 'blocked' : 'ok'}',
      );
    }
    return parts.join(' | ');
  }

  int _now() => DateTime.now().millisecondsSinceEpoch;
}
