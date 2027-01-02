/// 把「实例 + 内核进程 + 指标采集 + PAC」串起来的应用状态。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'config_gen.dart';
import 'geodata.dart';
import 'kernel.dart';
import 'l10n.dart';
import 'models.dart';
import 'net_ifaces.dart';
import 'net_knock.dart';
import 'pac.dart';
import 'platform/app_autostart.dart';
import 'platform/desktop_shell.dart';
import 'platform/install_repair.dart';
import 'platform/self_stats.dart';
import 'platform/system_proxy.dart';
import 'pool.dart';
import 'rulesets.dart';
import 'store.dart';
import 'sub_package.dart';

/// 把异常压成一句人话（app_state 层不带 UI，格式化在这里自己做一份最小实现）
String _errText(Object err) {
  final text = err is StateError ? err.message : err.toString();
  return text
      .replaceFirst(
        RegExp(
          r'^(Exception|Bad state|SocketException|HandshakeException|TimeoutException)[: ]+',
        ),
        '',
      )
      .trim();
}

/// 「出口 IP 打码」开关的全局镜像（由 AppState 从 store 同步）：
/// 界面里所有展示出口 IP / 订阅来源名的地方都经过 [ipDisplay] / [subDisplay]。
bool gMaskExitIp = false;

/// 界面显示出口 IP 的统一入口：打码开着时 IPv4 只露前两段（54.238.*.*），
/// IPv6 只露前两组；其他文本原样返回。
String ipDisplay(String ip) {
  final raw = ip.trim();
  if (!gMaskExitIp || raw.isEmpty) return ip;
  if (raw.contains(':')) {
    final parts = raw.split(':').where((p) => p.isNotEmpty).toList();
    if (parts.length <= 2) return raw;
    return '${parts[0]}:${parts[1]}:*:*';
  }
  final parts = raw.split('.');
  if (parts.length != 4) return raw;
  return '${parts[0]}.${parts[1]}.*.*';
}

/// 界面显示「来自哪个订阅」的统一入口：打码开着时只留首字（吹雪云 → 吹***）
String subDisplay(String name) {
  final raw = name.trim();
  if (!gMaskExitIp || raw.isEmpty) return name;
  final runes = raw.runes.toList();
  final head = String.fromCharCode(runes.first);
  return '$head***';
}

/// 一次 DNS 泄漏自检的结果：解析器地区与出口地区不一致 = 有泄漏风险
class DnsLeakResult {
  String resolverIp = '';
  String resolverGeo = '';
  String exitCountry = '';
  bool mismatch = false;
  bool busy = false;
  String error = '';
  int at = 0;
}

class ProxyGroup {
  ProxyGroup({
    required this.name,
    required this.type,
    required this.now,
    required this.all,
  });

  final String name;
  final String type;
  final String now;
  final List<String> all;

  /// 是不是「内核自己挑节点」的组。
  ///
  /// 真机坑（2026-12-26）：mihomo `/proxies` 返回的 type 是大小写混排的
  /// `URLTest` / `Fallback` / `LoadBalance`，早先用 `type == 'url-test'` 判，
  /// 一个都没判中，于是把 AUTO 当成可选组列出来，对它 PUT 内核还会**静默接受**
  /// （AUTO.now 变了、真正生效的 PROXY 没变），用户看到「选了节点、出口没变」。
  /// 所以这里一律规范化后比较。
  bool get isAuto => isAutoGroupType(type);
}

/// 规范化 mihomo 的组类型：去掉分隔符、转小写
String normalizeGroupType(String type) =>
    type.toLowerCase().replaceAll('-', '').replaceAll('_', '').trim();

/// url-test / fallback / load-balance 这类自动组不接受手动选节点
bool isAutoGroupType(String type) {
  final t = normalizeGroupType(type);
  return t == 'urltest' || t == 'fallback' || t == 'loadbalance';
}

/// 一次下载测速的结果
class SpeedResult {
  double mbps = 0;
  int bytes = 0;
  int ms = 0;
  String target = '';
  String error = '';
}

/// 规则模拟结果
class RouteSimulation {
  const RouteSimulation({
    required this.kind,
    required this.title,
    required this.detail,
    this.instanceId = '',
  });

  /// domain / process / empty
  final String kind;
  final String title;
  final String detail;
  final String instanceId;
}

class AppState extends ChangeNotifier {
  AppState(this.store);

  final AppStore store;
  final Map<String, InstRuntime> runtimes = {};

  /// 高频指标（每秒采样）单独走这个计数器：
  /// 只让「数字/曲线」这类小组件重建，整页不跟着每秒重画，
  /// 悬停动画和提示气泡才不会被打断。
  final ValueNotifier<int> tick = ValueNotifier<int>(0);

  /// 独立 1 秒时钟：只给「Xs 前」这类相对时间用，不依赖网络轮询是否卡住
  final ValueNotifier<int> clock = ValueNotifier<int>(0);

  PacServer? _pac;
  Timer? _timer;
  int _ticks = 0;

  String kernelVersion = '';
  String kernelPath = '';
  bool kernelOk = false;
  String lastError = '';

  /// 保存界面语言（立即生效：main.dart 会整体重建 MaterialApp）
  Future<void> setLanguage(String lang) async {
    final next = (lang == 'en' || lang == 'zh-hant' || lang == 'ja')
        ? lang
        : 'zh';
    if (store.language == next) return;
    store.language = next;
    await store.save();
    L.lang = next;
    notifyListeners();
  }

  /// 保存「节点自动刷新间隔」（分钟，0=关）与静默启动
  Future<void> setAutoRefreshMin(int minutes) async {
    store.autoRefreshMin = minutes.clamp(0, 24 * 60);
    await store.save();
    notifyListeners();
  }

  Future<void> setSilentStart(bool on) async {
    store.silentStart = on;
    await store.save();
    notifyListeners();
  }

  int get pacPort => _pac?.port ?? store.pacPort;

  /// PAC 端口被占后换口的说明（空 = 没换），界面照实提示
  String pacPortNote = '';

  /// 兼容口（7897）迁移说明（空 = 没动过），界面照实提示
  String compatPortNote = '';

  /// 单口默认端口迁移说明（空 = 没迁移）
  String get singlePortNote => store.singlePortMigrated
      ? L.f(
          '单端口默认端口已从 {0} 换成 {1}：{0} 是 Clash / FlClash 的公共默认口，容易撞车；你之前没改过默认，所以跟着换（自己改过的端口不会被换）',
          [store.singlePortMigrationFrom, store.singlePortMigrationTo],
        )
      : '';

  /// 全局网络选项（TUN / IPv6 / DNS 覆写 / 出站网卡）：每次生成配置都现读 store，
  /// 这样用户在设置页改完、重启实例就一定落到新配置里。
  NetOptions get netOptions => netOptionsFor(null);

  /// 某个端口档案实际生效的网络选项（出站网卡按档案覆盖全局）
  NetOptions netOptionsFor(Instance? inst) => NetOptions(
    tun: store.tunMode,
    ipv6Mode: store.ipv6Mode,
    dnsOverride: store.dnsOverride,
    dnsServers: store.dnsServers,
    egressInterface: egressInterfaceFor(inst),
  );

  /// 生效的出站网卡名（空 = 不绑）：档案 auto = 这个口强制不绑；
  /// 档案有网卡名就用档案的；档案空才跟全局默认。三态解析在 [resolveEgressInterface]。
  String egressInterfaceFor(Instance? inst) => resolveEgressInterface(
    inst?.egressInterface ?? '',
    store.egressInterface,
  );

  /// 当前可用的出站网卡名（已连接的那些）；界面下拉只列这些
  List<String> networkInterfaces = const [];

  /// 上一次扫描网卡的时间（毫秒），0 = 还没扫过
  int _interfacesAt = 0;

  /// 扫描网卡。只在需要时扫（设置页/档案对话打开、或显式点刷新），
  /// 不挂在每帧上——之前用户投诉过设置页「一直在获取」。
  Future<List<String>> refreshNetworkInterfaces({bool force = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && networkInterfaces.isNotEmpty && now - _interfacesAt < 60000) {
      return networkInterfaces;
    }
    final found = await listConnectedInterfaces();
    if (found.isNotEmpty) {
      networkInterfaces = found;
      _interfacesAt = now;
      notifyListeners();
    }
    return networkInterfaces;
  }

  /// 保存全局默认出站网卡（空 = 自动）
  Future<void> saveEgressInterface(String name) async {
    store.egressInterface = name.trim();
    await store.save();
    notifyListeners();
  }

  /// 保存全局网络选项；返回是否需要重启实例才能生效
  Future<void> saveNetOptions({
    bool? tun,
    String? ipv6Mode,
    bool? dnsOverride,
    List<String>? dnsServers,
    String? runMode,
  }) async {
    if (tun != null) store.tunMode = tun;
    if (ipv6Mode != null) store.ipv6Mode = ipv6Mode;
    if (dnsOverride != null) store.dnsOverride = dnsOverride;
    if (runMode != null) {
      final next = runMode == 'service' ? 'service' : 'user';
      // 切运行模式得重启应用：TUN 跟着回到默认关（用户 2026-12-30：
      // 「重启的时候要默认关闭」），别让旧模式的 true 带过去
      if (next != store.runMode) store.tunMode = false;
      store.runMode = next;
    }
    if (dnsServers != null) {
      store.dnsServers = dnsServers
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toList();
    }
    await store.save();
    notifyListeners();
  }

  /// PAC 服务是否真的在监听（只读，供界面显示运行状态）
  bool get pacRunning => _pac != null;

  String pacUrl(String id) => 'http://127.0.0.1:$pacPort/pac/$id.pac';

  /// 分流版 PAC（域名 → 实例端口）
  String get pacAllUrl => 'http://127.0.0.1:$pacPort/pac/all.pac';

  /// 系统代理（HKCU）当前指向谁：界面必须显示，否则用户以为「开了多端口就自动分流」
  SystemProxyState systemProxy = const SystemProxyState();

  /// 系统代理 / PAC 被别的客户端占着的提示（Clash Verge 残留最常见）
  String? get systemProxyWarning => systemProxyConflict(systemProxy);

  Future<void> refreshSystemProxy() async {
    systemProxy = await readSystemProxy();
    notifyListeners();
  }

  /// 是否由本应用接管系统网络代理（默认关）
  bool get systemTakenOver => store.systemTakeover;

  /// 系统设置是否被本应用改成了「指向本应用」。
  /// 判据必须和注册表实际值一致：PAC 要比对本应用这一条地址（同端口），
  /// 手动代理要「开着 + 指向 127.0.0.1:<本应用端口>」，只看到别的客户端写的东西不算。
  bool get systemPointsToUs {
    final pac = systemProxy.pacUrl.trim();
    if (pac.isNotEmpty) {
      if (pac == pacAllUrl) return true;
      // 同一台机器上换了端口（旧版残留）也算「指向本应用」，但必须是我们自己的路径
      if (pac.startsWith('http://127.0.0.1:') && pac.contains('/pac/'))
        return true;
      return false;
    }
    if (!systemProxy.enabled) return false;
    final server = systemProxy.server.trim();
    if (!server.startsWith('127.0.0.1:')) return false;
    final port = int.tryParse(server.substring('127.0.0.1:'.length));
    if (port == null) return false;
    return port == store.singlePort ||
        store.instances.any((i) => i.port == port);
  }

  /// 用户打开过接管、但注册表里已经不是本应用（被别的客户端抢回）。
  /// 界面必须红字说出来，不能显示「已接管」骗人。
  bool get systemHijacked => store.systemTakeover && !systemPointsToUs;

  /// 谁在抢：按注册表里的地址猜「大概率是谁」，只作为提示，不当结论
  String get systemOwnerHint {
    final server = systemProxy.server.trim();
    final pac = systemProxy.pacUrl.trim();
    if (server.endsWith(':7897')) return 'Clash Verge（默认端口 7897）';
    if (server.isNotEmpty) return '另一个代理客户端（$server）';
    if (pac.isNotEmpty) return '另一个代理客户端（PAC $pac）';
    return '其它程序或它自己的守护进程';
  }

  /// 接管系统网络代理：先备份原值（只备份一次），再写系统设置。
  /// 用户没点这个开关，任何启动/切模式/起实例都不会写注册表。
  Future<String> takeoverSystem({int? port}) async {
    // 用户 2026-12-28 报：客户端开在后台、一个端口都没启用，网络却被接管了；
    // 然后点开关提示「已开启」但开关不动，也关不掉。
    // 没有在跑的端口就绝不写系统代理：PAC/手动代理都会指向死端口，等于把网掐了。
    if (alivePorts.isEmpty) {
      return '现在没有端口在跑：接管会把系统代理指向死端口（等于断网），先启动至少一个端口再接管';
    }
    final mode = port == null ? 'pac' : 'port';
    if (store.sysBackup.isEmpty) {
      final raw = await readRawProxy();
      if (raw.isEmpty) return '读不到当前系统代理设置，已中止（不改动系统）';
      store.sysBackup
        ..clear()
        ..addAll(raw);
    }
    // PAC 模式要同时写一条「兜底手动代理」：只写 AutoConfigURL 时，不读 PAC 的
    // 程序（WinHTTP/.NET/自带网络栈的客户端）会当成没开代理直接直连，用户看到
    // 的就是「接管已生效、浏览器出口还是自己 IP」。兜底端口必须是真正在跑的。
    final fallbackPort = port == null ? _takeoverFallbackPort() : null;
    final result = port == null
        ? await applyPacProxy(pacAllUrl, fallbackPort: fallbackPort)
        : await applyManualProxy('127.0.0.1:$port');
    if (!result.ok) {
      // 写失败就把备份清掉，避免下次「恢复」把没改过的设置写一遍
      store.sysBackup.clear();
      return '接管失败：${result.message}';
    }
    store
      ..systemTakeover = true
      ..takeoverMode = mode;
    takeoverNote = '';
    takeoverNoteDetail = '';
    await store.save();
    await refreshSystemProxy();
    // 写完必须回读：外部客户端（Clash Verge / FlClash）的守护会在十几秒内
    // 把系统代理改回自己，只报「命令执行成功」等于骗用户。
    if (!systemPointsToUs) {
      return '已写入，但系统设置已被改回（${systemProxy.summary}）——可能被别的客户端守护抢占，界面会标红，可点「重新接管」再试';
    }
    // PAC 服务本身要能取到：地址写对了但服务没起/端口变了，浏览器会一直加载失败，
    // 表现同样像「接管没生效」。这里直接请求一次，把根因说清楚。
    if (port == null) {
      final pacBody = await _fetchPacText(pacAllUrl);
      if (!pacBody.contains('FindProxyForURL')) {
        return '已写入系统 PAC，但本机 PAC 服务取不到内容（${pacAllUrl.isEmpty ? '地址为空' : pacAllUrl}）——'
            '浏览器会一直卡在加载代理脚本。请检查 PAC 服务状态后点「重新接管」';
      }
    }
    return port == null
        ? '已接管系统网络代理（PAC 分流${fallbackPort == null ? '' : '，兜底 127.0.0.1:$fallbackPort'}）：${result.message}'
        : '已接管系统网络代理（全部流量 → 127.0.0.1:$port）';
  }

  /// 接管时给 PAC 兜底 / 手动代理用的端口。
  /// 口径（2026-12-27 18:42）：默认指向「原规则」口（若有且在跑），
  /// 其次默认路由实例，其次任意在跑的端口；全停返回 null（调用方用拒绝端口）。
  int? _takeoverFallbackPort() {
    for (final inst in scaleInstances) {
      if (inst.usesOriginalRules && runtimeOf(inst.id).running)
        return inst.port;
    }
    final fallback = store.find(store.defaultRouteId);
    if (fallback != null && runtimeOf(fallback.id).running)
      return fallback.port;
    for (final inst in scaleInstances) {
      if (runtimeOf(inst.id).running) return inst.port;
    }
    if (runtimeOf(kSingleId).running) return store.singlePort;
    return null;
  }

  /// 取一次 PAC 正文，用来确认服务真的在发内容（不是只看注册表写了什么）
  Future<String> _fetchPacText(String url) async {
    if (url.isEmpty) return '';
    try {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 3);
      final req = await client.getUrl(Uri.parse(url));
      final res = await req.close().timeout(const Duration(seconds: 5));
      final text = await utf8
          .decodeStream(res)
          .timeout(const Duration(seconds: 5));
      client.close(force: true);
      return text;
    } catch (_) {
      return '';
    }
  }

  /// 最近一次「接管被自动处置」的标记：'' 无 / 'stopped' 已关接管并还原 /
  /// 'stop-failed' 想还原但恢复失败（界面必须如实说，别装成已还原）。
  String takeoverNote = '';

  /// 'stop-failed' 时的原始错误信息（给界面带一句话说明）
  String takeoverNoteDetail = '';

  /// 上一次轮询时在跑的端口数：用来识别「从有端口变成全停」这个瞬间
  int _aliveSeen = 0;

  /// 接管是不是**真的**在生效：用户开着 + 注册表指向本应用 + 至少一个端口在跑。
  /// 「已生效」这个标签必须只用它，不能只看开关或只看注册表。
  bool get takeoverEffective =>
      store.systemTakeover && systemPointsToUs && alivePorts.isNotEmpty;

  /// 接管区的状态说明：四种状态必须互斥且和注册表实际值一致
  /// - 没开：默认状态
  /// - 开着但端口全停：未生效（PAC 里没有任何出口，不指死端口）
  /// - 开着但注册表被改回：未生效（被抢占）
  /// - 开着且指向本应用且有端口在跑：已生效
  String get takeoverStateReason {
    if (!store.systemTakeover) return '';
    if (!systemPointsToUs) {
      return '未生效：系统设置已被${systemOwnerHint}改回去';
    }
    if (alivePorts.isEmpty) {
      return '未生效：当前没有端口在跑，PAC 只在端口起来后才指到它（不会指向死端口）';
    }
    return '';
  }

  bool _takeoverSyncBusy = false;

  /// 端口全停时把接管落到一致状态：自动关掉接管并恢复接管前的系统值。
  /// 用户 2026-12-27 定版：全停时不许显示「已生效」，PAC 不许指死端口。
  /// 只在「本来有端口在跑、现在全停了」时触发——用户空着机器手动打开接管时
  /// 不替他把开关关掉，只由界面写清「未生效 + 原因」。
  Future<String?> syncTakeoverWithTargets() async {
    if (_takeoverSyncBusy) return null;
    if (!store.systemTakeover) return null;
    if (alivePorts.isNotEmpty) return null;
    if (_aliveSeen == 0) return null;
    _takeoverSyncBusy = true;
    try {
      final msg = await releaseSystem();
      takeoverNote = store.systemTakeover ? 'stop-failed' : 'stopped';
      if (takeoverNote == 'stop-failed') takeoverNoteDetail = msg;
      _aliveSeen = 0;
      _egressLog('接管：端口全停 → $takeoverNote（$msg）');
      notifyListeners();
      return takeoverNote;
    } finally {
      _takeoverSyncBusy = false;
    }
  }

  /// 关接管：把接管前的原值原样还回去（原本没有的项删掉），不清空
  Future<String> releaseSystem() async {
    if (store.sysBackup.isEmpty) {
      store.systemTakeover = false;
      await store.save();
      await refreshSystemProxy();
      return '没有接管备份，系统设置未改动';
    }
    final result = await restoreProxy(
      Map<String, String?>.from(store.sysBackup),
    );
    if (result.ok) {
      store.sysBackup.clear();
      store.systemTakeover = false;
      await store.save();
    }
    await refreshSystemProxy();
    return result.ok ? result.message : '恢复失败：${result.message}';
  }

  /// 设置页「检查并修复」：安装注册表/旧快捷方式 + 系统代理与 PAC 残留。
  /// 只修指向本应用、且本应用此刻并没有在接管的那些项；别的客户端的设置不动。
  Future<List<String>> repairInstallAndProxy({bool fix = true}) async {
    final lines = <String>[];
    lines.addAll(await repairInstallRegistry(fix: fix));

    final proxy = await readSystemProxy();
    final taking =
        store.systemTakeover && systemPointsToUs && alivePorts.isNotEmpty;
    if (taking) {
      lines.add('系统代理：正在由本应用接管且已生效（${proxy.summary}），未改动');
      return lines;
    }
    if (!_proxyLooksOurs(proxy)) {
      lines.add('系统代理：没有本应用残留（${proxy.summary}）');
      return lines;
    }
    if (!fix) {
      lines.add('将清掉本应用残留的系统代理/PAC（${proxy.summary}）');
      return lines;
    }
    if (store.sysBackup.isNotEmpty) {
      final msg = await releaseSystem();
      lines.add(
        store.systemTakeover
            ? '还原系统代理失败：$msg（残留 ${proxy.summary}）'
            : '已按接管前的备份还原系统代理/PAC（清掉残留 ${proxy.summary}）',
      );
    } else {
      final result = await clearSystemProxy();
      if (result.ok) {
        store.systemTakeover = false;
        await store.save();
        await refreshSystemProxy();
        lines.add('已清掉本应用残留的系统代理/PAC（${proxy.summary}）');
      } else {
        lines.add('清理系统代理失败：${result.message}（残留 ${proxy.summary}）');
      }
    }
    return lines;
  }

  /// 系统代理/PAC 是不是指向本应用（本机回环 + 本应用端口或 /pac/ 路径）
  bool _proxyLooksOurs(SystemProxyState proxy) {
    if (proxy.pacUrl.contains('/pac/')) return true;
    final server = proxy.server.trim();
    if (!server.startsWith('127.0.0.1:')) return false;
    final port = int.tryParse(server.split(':').last);
    if (port == null) return false;
    if (port == store.singlePort || port == pacPort) return true;
    for (final inst in store.instances) {
      if (inst.port == port) return true;
    }
    return false;
  }

  /// 开机自启（用户级 Run 键）：状态以注册表为准，不住内存里假设
  bool appAutoStart = false;

  Future<void> refreshAppAutoStart() async {
    appAutoStart = await isAppAutoStartOn();
    notifyListeners();
  }

  Future<bool> toggleAppAutoStart(bool on) async {
    appAutoStart = await setAppAutoStart(on);
    notifyListeners();
    return appAutoStart;
  }

  /// PAC 里还指着的死端口（实例已停）：停实例后必须提示，不能让浏览器打到死端口
  List<int> get pacDeadPorts {
    final alive = <int>{};
    for (final inst in scaleInstances) {
      if (runtimeOf(inst.id).running) alive.add(inst.port);
    }
    if (store.find(kSingleId) != null && runtimeOf(kSingleId).running) {
      alive.add(store.singlePort);
    }
    final ports = <int>{};
    for (final rule in store.routeRules) {
      if (!rule.enabled) continue;
      final inst = store.find(rule.instanceId);
      if (inst == null) continue;
      if (!alive.contains(inst.port)) ports.add(inst.port);
    }
    final fallback = store.find(store.defaultRouteId);
    if (fallback != null && !alive.contains(fallback.port)) {
      ports.add(fallback.port);
    }
    return ports.toList()..sort();
  }

  /// 当前在跑的端口集合（多实例 + 单口）
  Set<int> get alivePorts {
    final alive = <int>{};
    for (final inst in scaleInstances) {
      if (runtimeOf(inst.id).running) alive.add(inst.port);
    }
    if (store.find(kSingleId) != null && runtimeOf(kSingleId).running) {
      alive.add(store.singlePort);
    }
    return alive;
  }

  String _pacBody(String id) {
    if (id == 'all') {
      // 停掉的实例不写进 PAC：浏览器拿到一个没人监听的端口只会 ERR_PROXY_CONNECTION_FAILED，
      // 比明确走兜底更糟。停用的规则另在界面上红字提示（pacDeadPorts）。
      return buildRoutePac(livePacRoutes, _fallbackDirective);
    }
    final inst = _lookup(id);
    if (inst == null) return '';
    // 实例没在跑：这条 PAC 绝不能写它的端口（浏览器会打到没人监听的端口），
    // 也不能回落 DIRECT（等于把真实 IP 漏出去），统一返回「拒绝」。
    if (!alivePorts.contains(inst.port)) {
      return buildRoutePac(const <PacRoute>[], 'PROXY 127.0.0.1:9');
    }
    return buildPac(inst.port);
  }

  /// 规则里指向的端口档案换算成端口；停用的规则、已被删掉的实例自动跳过。
  /// 同一「匹配方式+域名」只保留第一条（顺序即优先级），生成 PAC 时也不带重复项。
  List<PacRoute> get pacRoutes {
    final result = <PacRoute>[];
    final seen = <String>{};
    for (final rule in store.routeRules) {
      if (!rule.enabled) continue;
      final inst = store.find(rule.instanceId);
      if (inst == null) continue;
      if (!seen.add('${rule.match}|${rule.domain}')) continue;
      result.add(PacRoute(rule.domain, inst.port, match: rule.match));
    }
    return result;
  }

  /// 只有端口真在监听、且出口仍然可用的规则才写进 PAC。
  /// 端口没起 = 死端口，跳过；实例在跑但没有可用节点（pool.error 非空）= 出口不通，也跳过，
  /// 让这些域名回到兜底，而不是指向一个必然失败的端口。
  List<PacRoute> get livePacRoutes {
    final alive = alivePorts;
    final result = <PacRoute>[];
    for (final rule in store.routeRules) {
      if (!rule.enabled) continue;
      final inst = store.find(rule.instanceId);
      if (inst == null) continue;
      if (!alive.contains(inst.port)) continue;
      // 「出口IP互斥」只是撞 IP 提示：端口出口是通的，不能当死端口把
      // PAC 规则删掉（否则全量口一挂互斥提示，它名下的规则全跳过）
      final err = runtimeOf(inst.id).pool.error;
      if (err.isNotEmpty && !err.contains('互斥')) continue;
      result.add(PacRoute(rule.domain, inst.port, match: rule.match));
    }
    return result;
  }

  /// 兜底指令：默认实例在跑就用它，否则用任意在跑的端口；
  /// **永远不写「; DIRECT」**——节点挂了让浏览器直连等于把用户真实 IP 漏出去，
  /// 也是「接管已生效但出口还是用户 IP」的直接原因（用户 2026-12-27 实测）。
  /// 一个端口都没在跑时不指死端口：勾了拒绝就指向丢弃端口，没勾就跟 PAC 一样拒绝。
  String get _fallbackDirective {
    final fallback = _takeoverFallbackPort();
    if (fallback == null) return 'PROXY 127.0.0.1:9';
    return 'PROXY 127.0.0.1:$fallback';
  }

  /// PAC 兜底端口（没在跑的端口就返回 null）：规则页「PAC 当前生效」只读预览用
  int? get pacFallbackPort => _takeoverFallbackPort();

  bool get pacRejectFallback => store.pacRejectFallback;

  /// 保存分流规则：按「匹配方式 + 域名」去重（同名同方式只留第一条），保留顺序即优先级
  Future<void> saveRoutes(
    List<RouteRule> rules,
    String defaultRouteId, {
    bool? rejectFallback,
  }) async {
    final seen = <String>{};
    final cleaned = <RouteRule>[];
    for (final rule in rules) {
      final match = rule.match;
      final domain = match == kMatchKeyword
          ? rule.domain.trim().toLowerCase()
          : normalizeRouteDomain(rule.domain);
      if (domain.isEmpty) continue;
      if (!seen.add('$match|$domain')) continue;
      cleaned.add(
        RouteRule(
          domain: domain,
          instanceId: rule.instanceId,
          match: match,
          enabled: rule.enabled,
        ),
      );
    }
    store.routeRules
      ..clear()
      ..addAll(cleaned);
    store.defaultRouteId = defaultRouteId;
    if (rejectFallback != null) store.pacRejectFallback = rejectFallback;
    await store.save();
    notifyListeners();
  }

  /// 规则冲突检测：
  /// - 完全重复（同方式同域名）
  /// - 被前面的通配（后缀规则）遮蔽：后面更具体的规则永远命中不到
  /// 返回 规则下标 → 提示文案
  Map<int, String> routeConflicts() {
    final result = <int, String>{};
    final rules = store.routeRules;
    for (var i = 0; i < rules.length; i++) {
      final rule = rules[i];
      final domain = rule.domain.trim().toLowerCase();
      if (domain.isEmpty) continue;
      for (var j = 0; j < i; j++) {
        final prev = rules[j];
        final prevDomain = prev.domain.trim().toLowerCase();
        if (prevDomain.isEmpty) continue;
        if (prevDomain == domain && prev.match == rule.match) {
          result[i] = '与第 ${j + 1} 条完全重复';
          break;
        }
        final shadowed = switch (prev.match) {
          kMatchKeyword => domain.contains(prevDomain),
          kMatchExact => prevDomain == domain,
          _ => domain == prevDomain || domain.endsWith('.$prevDomain'),
        };
        if (shadowed) {
          result[i] =
              '被第 ${j + 1} 条（${matchKindLabel(prev.match)} $prevDomain）先命中';
          break;
        }
      }
    }
    return result;
  }

  /// 规则指向的端口档案现在没在运行 → 命中它等于连一个死端口
  bool routeTargetDead(RouteRule rule) {
    if (rule.instanceId.isEmpty) return false;
    final inst = store.find(rule.instanceId);
    if (inst == null) return true;
    return !runtimeOf(inst.id).running;
  }

  InstRuntime runtimeOf(String id) =>
      runtimes.putIfAbsent(id, () => InstRuntime());

  /// 不新建的运行态（只读场景用，避免给不存在的实例凭空造一个 runtime）
  InstRuntime? runtimeForLookup(String id) => runtimes[id];

  /// 当前真正在用的实例集合：单端口模式下只有一个「单端口」，不再算那 5 个空闲实例
  List<Instance> get scaleInstances =>
      singleMode ? [buildSingleInstance()] : store.orderedInstances;

  int get runningCount =>
      scaleInstances.where((i) => runtimeOf(i.id).running).length;
  int get connsTotal =>
      scaleInstances.fold(0, (sum, i) => sum + runtimeOf(i.id).metrics.conns);
  double get upTotal =>
      scaleInstances.fold(0.0, (sum, i) => sum + runtimeOf(i.id).metrics.up);
  double get downTotal =>
      scaleInstances.fold(0.0, (sum, i) => sum + runtimeOf(i.id).metrics.down);

  /// 全局速率曲线（所有实例相加）
  final List<double> globalUpHist = [];
  final List<double> globalDownHist = [];

  int get totalUpAll =>
      scaleInstances.fold(0, (sum, i) => sum + runtimeOf(i.id).metrics.totalUp);
  int get totalDownAll => scaleInstances.fold(
    0,
    (sum, i) => sum + runtimeOf(i.id).metrics.totalDown,
  );

  Future<void> init() async {
    await store.load();
    // 累计启动时间只算「本次启动」：冷启动全部端口都已停止，上一轮残留的时长归零
    final hadStaleRunTotals = store.runTotalMs.isNotEmpty;
    store.runTotalMs.clear();
    gMaskExitIp = store.maskExitIp;
    // 提权没提权先测一次：TUN 开关要靠它判断「能不能开」，不能等进设置页才知道
    await refreshElevated();
    // 端口迁移立刻落盘：不然每次启动都会重新判断一次「这还是旧默认」，
    // 提示会反复弹，用户以为自己没改过它却“又变了”。
    if (store.singlePortMigrated || hadStaleRunTotals) await store.save();
    L.lang = store.language;
    // 上一轮被强杀留下的内核会占着端口：先清掉，否则用户点启动只会看到「端口被占用」
    await _reapOrphanKernels();
    // 兼容口：多实例第一个端口挪到 7897（只动老版本自动分配的 17890，用户手改过的不动）
    await migrateCompatPort();
    // 控制口对齐（17891 ↔ 18891）：老版本把 18890 留给了第一个实例，
    // 从 17890 起的控制口整体错位一格，这里在冷启动时挪回来，代理端口一律不动。
    await alignCtrlPorts();
    await refreshKernel();
    // 解析订阅、建共享节点池（失败不影响启动，只是池子为空）
    try {
      await refreshPool();
    } catch (err) {
      lastError = '节点池构建失败：$err';
    }
    // 老实例不自动改配置：它们各自的节点选择存在各自的内核缓存里，
    // 强行切到内联节点池会丢掉已有选择。需要共享池的端口用「新建端口档案」建。
    final server = PacServer(_pacBody);
    // PAC 端口也要先体检：被占（旧版残留 / 别的客户端）时换一个空闲口起，
    // 并把原因说清楚，不许静默失败让「接管」写一个没人监听的 PAC。
    var pacPortTry = store.pacPort;
    if (!await store.portFree(pacPortTry)) {
      final free = await store.suggestFreePort(from: pacPortTry + 1);
      pacPortNote = L.f('PAC 端口 {0} 已被占用，已改用 {1}（接管 / PAC 地址跟着变）', [
        pacPortTry,
        free,
      ]);
      lastError = pacPortNote;
      pacPortTry = free;
    }
    try {
      await server.start(pacPortTry);
      _pac = server;
      store.pacPort = server.port;
    } catch (err) {
      lastError = 'PAC 服务启动失败：$err';
    }
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      clock.value++;
      _poll();
    });
    notifyListeners();
    // 系统代理当前指向谁：只读一次，界面据此提示「是不是被别的客户端占着」
    unawaited(refreshSystemProxy());
    // 上次打开过「接管」的话，启动后补写一次：不然勾着却显示「未开启」，
    // 等于开关是假的。写不进去（被 Clash Verge 之类抢回）由界面红字说明。
    // 用户 2026-12-28 报：只开在后台、一个端口都没启用，网络却被接管。
    // 所以顺序必须是「先把自启端口拉起来，再看有没有端口」，不能先写注册表。
    final autos = store.instances.where((i) => i.autoStart).toList();
    unawaited(
      Future<void>(() async {
        for (final inst in autos) {
          try {
            await startInstance(inst.id);
          } catch (_) {}
        }
        // 自启端口是异步拉起的：最多等 20 秒看有没有端口真的在跑
        for (var i = 0; i < 20; i++) {
          if (alivePorts.isNotEmpty) break;
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        if (!store.systemTakeover) return;
        if (alivePorts.isEmpty) {
          final msg = await releaseSystem();
          takeoverNote = 'stopped';
          takeoverNoteDetail = '';
          _egressLog('启动时没有端口在跑：已自动关闭接管并恢复系统代理（$msg）');
          notifyListeners();
          return;
        }
        if (!systemPointsToUs) {
          await takeoverSystem(
            port: store.takeoverMode == 'port' ? alivePorts.first : null,
          );
        }
      }),
    );
  }

  // 老实例（整条订阅直连 provider）不自动改写：它们各自的节点选择存在各自实例目录的
  // 内核缓存里，强行改成内联节点池会丢掉已有选择。想用共享节点池的端口，
  // 用「新建端口档案」建立（可多选订阅 + 选地区/节点）。

  Future<void> refreshKernel() async {
    final resolved = resolveKernelPath(store.kernelPath);
    if (resolved == null) {
      kernelOk = false;
      kernelPath = '';
      kernelVersion = '';
      notifyListeners();
      return;
    }
    kernelPath = resolved;
    try {
      final result = await Process.run(resolved, [
        '-v',
      ]).timeout(const Duration(seconds: 8));
      final out = (result.stdout as String).trim();
      kernelVersion = out.split('\n').first.trim();
      kernelOk = result.exitCode == 0 && kernelVersion.isNotEmpty;
    } catch (_) {
      kernelOk = false;
      kernelVersion = '';
    }
    notifyListeners();
  }

  // ------------------------------------------------------------ 轮询

  Future<void> _poll() async {
    _ticks++;
    final accruedRun = _accrueRunTime();
    if (accruedRun && _ticks % 30 == 0) unawaited(_saveRunTotals());
    // 九站自动检测的到期判定放在应用级心跳里：跟页面无关，
    // 所以切页不会重置计时、也不会立刻重测（用户 2026-12-28 报的 bug）
    tickSites();
    // 单端口 AUTO 持久模式：周期复核 + 当前节点失效立即复核（用户 2026-12-28）
    _autoReviewTick();
    // 侧边栏 CPU / 内存：每 2 秒采一次（采样本身是两次 FFI 调用，别每秒都做）
    if (_ticks % 2 == 0) _sampleSelfStats();
    // 接管必须跟着端口实时同步：从「有端口在跑」变成「全停」的瞬间就把接管关掉
    // 并恢复接管前的系统值，否则会出现「0/5 全停、开关还勾着、写着已生效」的假状态。
    final aliveNow = alivePorts.length;
    if (store.systemTakeover && _aliveSeen > 0 && aliveNow == 0) {
      unawaited(syncTakeoverWithTargets());
    }
    if (!_takeoverSyncBusy) _aliveSeen = aliveNow;
    // 状态对齐：内核自己退了（崩溃/被杀）不能还挂着「运行中」。每秒按自己记的
    // PID 查一次，比等控制口连续失败三次（要 15 秒）快得多，顶栏不会滞后。
    var repaired = false;
    for (final inst in scaleInstances) {
      final rt = runtimeOf(inst.id);
      if (rt.running && rt.pid > 0 && !isPidAlive(rt.pid)) {
        store.runTotalMs[inst.id] = 0;
        rt
          ..status = InstStatus.stopped
          ..pid = 0
          ..error = '内核已退出（不是本应用停的），已标记为停止';
        rt.metrics
          ..up = 0
          ..down = 0
          ..conns = 0;
        repaired = true;
      }
    }
    if (repaired) notifyListeners();
    // 系统代理实际指向：接管着就必须每 5 秒回读一次注册表。
    // 真机踩过：Clash Verge / FlClash 会在 10 秒左右把 AutoConfigURL 抢回自己，
    // 如果只看「用户点过开关」就报「已接管」，界面会骗人。
    if (_ticks % 5 == 0 && store.systemTakeover) {
      unawaited(refreshSystemProxy());
    }
    // 单端口模式下只采单端口这一路，多实例模式下采全部实例
    final running = scaleInstances
        .where((i) => runtimeOf(i.id).running)
        .toList();
    if (running.isEmpty) {
      _pushGlobal(0, 0);
      // 只推指标，不动结构：页面不会因为每秒采样整体重建
      tick.value++;
      return;
    }
    if (_ticks % 4 == 0) {
      await Future.wait(running.map(_pollProxies));
    }
    // 出口 IP 互斥：每 5 秒比一次各口真实出口（打开开关才跑，内部自带防抖与冷却）
    if (store.egressMutex && _ticks % 5 == 0) {
      unawaited(enforceEgressMutex());
    }
    // 出口巡检：没有有效出口（刚启动/刚切节点/节点挂了）就重新测+必要时换节点。
    // 真机 2026-12-26 复测：端口停在死节点上（🇯🇵日本•移联01 REALITY 认证失败）
    // 两分多钟界面毫无反应，用户就是「运行中但完全不通」。所以判定频率提到 5 秒一次，
    // 单实例限流 20 秒（ensureEgress 内部还有 _egressBusy 防重入，不会把内核压死）。
    if (_ticks % 5 == 0) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      for (final inst in running) {
        final rt = runtimeOf(inst.id);
        final last = _egressAt[inst.id] ?? 0;
        if (nowMs - last < 20000) continue;
        // 出口 IP 有值还不够：出口必须是「当前节点」测出来的才算数。
        // 只判 exitIp 非空会让卡在死节点上的端口永远不被复查（真机上 17893 卡了十几分钟）。
        final consistent =
            rt.metrics.exitNode.isNotEmpty &&
            rt.metrics.exitNode == rt.metrics.node;
        if (rt.metrics.exitIp.isNotEmpty &&
            rt.metrics.exitIpError.isEmpty &&
            consistent) {
          // 出口看起来有效，也要定期真探一次「经这个端口还能不能上网」。
          // 真机 17892：出口 IP 拿到 JP、节点名也是 JP，但经端口请求健康地址
          // 一直 502/000 十几分钟，界面还在显示正常——这就是用户说的「假装运行中」。
          // 但探测本身也会占用端口：单次失败不算数（免费节点本来丢包），
          // 必须连续 _healthMissNeed 次才作废，且自检正在跑时直接跳过，
          // 否则会「探测失败→自检→自检打断端口→再探测失败」自己把自己晃死
          // （真机 14:05 就是这样把 17891/17893 打得 000 交替）。
          if (_egressBusy.contains(inst.id)) continue;
          final hAt = _healthAt[inst.id] ?? 0;
          if (nowMs - hAt < 30000) continue;
          _healthAt[inst.id] = nowMs;
          // 慢节点（香港家宽专线实测整条请求 ~6s）用 3s/条、3 条地址的预算会被
          // 判成「探测失败」，两次之后就把它当死节点作废、反复自检，端口跟着抖。
          // 这里给足 12s、只打一个地址——慢但能用的节点就不会再被误杀。
          final healthProbe = await _probe204Ex(inst, timeoutMs: 12000);
          if (healthProbe.limited) {
            _egressLog('${inst.id} 健康探测受限（探针地址被限频），本次不作废出口');
            _healthMiss.remove(inst.id);
            continue;
          }
          if (healthProbe.ok) {
            _healthMiss.remove(inst.id);
            continue;
          }
          final miss = (_healthMiss[inst.id] ?? 0) + 1;
          _healthMiss[inst.id] = miss;
          final resetAt = _healthResetAt[inst.id] ?? 0;
          if (miss < _healthMissNeed || nowMs - resetAt < 90000) continue;
          _healthMiss.remove(inst.id);
          _healthResetAt[inst.id] = nowMs;
          _egressLog(
            '${inst.id} 健康探测连续 $miss 次失败（出口 ${rt.metrics.exitIp}），作废出口重新自检',
          );
          rt.metrics
            ..exitIp = ''
            ..exitIpError = '';
        }
        _egressAt[inst.id] = nowMs;
        unawaited(ensureEgress(inst.id));
      }
    }
    // 红字自愈：报「没有可用节点」但节点其实通了，10 秒内自动把误报抹掉
    if (_ticks % 10 == 6) {
      for (final inst in running) {
        unawaited(_healError(inst.id));
      }
    }
    // 出口 IP 120 秒刷一次（节点/地区变了也会在切节点时立刻重测）
    if (_ticks % 60 == 3) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      await Future.wait(
        running
            .where((i) {
              final m = runtimeOf(i.id).metrics;
              return m.exitIp.isEmpty || nowMs - m.exitIpAt > 120000;
            })
            .map((i) => checkIp(i.id, silent: true)),
      );
    }
    // 高优先节点恢复后切回（带冷却，不会来回抖）
    if (_ticks % 45 == 20) {
      for (final inst in running) {
        unawaited(maybeSwitchBack(inst.id));
      }
    }
    // 订阅自动更新（按各订阅自填的间隔，到点才动；失败保留旧节点只标红）
    if (_ticks % 30 == 7) {
      unawaited(autoRefreshProfiles());
    }
    // 节点池自动刷新（用户设了间隔才做）：只重建节点池，
    // 不碰 inst.manualNode / pinnedNode —— 刷新绝不能把用户手动选的节点换掉
    if (_ticks % 30 == 12 && store.autoRefreshMin > 0) {
      final now = DateTime.now();
      if (now.difference(_lastPoolRefreshAt).inMinutes >=
          store.autoRefreshMin) {
        _lastPoolRefreshAt = now;
        unawaited(refreshPool());
      }
    }
    await Future.wait(running.map(_pollConnections));
    // 地区池自动切换：内部有间隔与冷却，不会每秒狂测
    for (final inst in running) {
      if (!inst.usesPool || inst.pickKind != 'region') continue;
      if (!inst.autoFailover || inst.pinned) continue;
      if (store.prefsFor(inst.id).pinnedNode.isNotEmpty) continue;
      unawaited(poolHealthCheck(inst.id));
    }
    _pushGlobal(upTotal, downTotal);
    tick.value++;
  }

  void _pushGlobal(double up, double down) {
    globalUpHist.add(up);
    globalDownHist.add(down);
    if (globalUpHist.length > 90) globalUpHist.removeAt(0);
    if (globalDownHist.length > 90) globalDownHist.removeAt(0);
  }

  Future<void> _pollConnections(Instance inst) async {
    final rt = runtimeOf(inst.id);
    try {
      final data = await KernelApi.request(
        inst,
        '/connections',
        timeoutMs: 2500,
      );
      if (data == null) return;
      final conns = data['connections'];
      final totalUp = (data['uploadTotal'] as num?)?.toInt() ?? 0;
      final totalDown = (data['downloadTotal'] as num?)?.toInt() ?? 0;
      final prevUp = rt.metrics.totalUp;
      final prevDown = rt.metrics.totalDown;
      rt.metrics.conns = conns is List ? conns.length : 0;
      rt.metrics.totalUp = totalUp;
      rt.metrics.totalDown = totalDown;
      var upRate = 0.0;
      var downRate = 0.0;
      if (prevUp > 0 && totalUp >= prevUp) {
        upRate = (totalUp - prevUp).toDouble();
      }
      if (prevDown > 0 && totalDown >= prevDown) {
        downRate = (totalDown - prevDown).toDouble();
      }
      rt.metrics.up = upRate;
      rt.metrics.down = downRate;
      rt.metrics.pushHistory(upRate, downRate);
      if (conns is List) {
        rt.connRows
          ..clear()
          ..addAll(
            conns
                .whereType<Map<String, dynamic>>()
                .take(800)
                .map((item) => ConnRow.fromJson(item, port: inst.port)),
          );
      }
    } catch (_) {
      // 内核重启或还没就绪，下一轮再试
    }
  }

  Future<void> _pollProxies(Instance inst) async {
    final rt = runtimeOf(inst.id);
    try {
      // 5 个实例时 /proxies 是一份几十 KB 的 JSON，实测会顶到 2.5 秒超时，
      // 超时就判「内核已退出」会让整套巡检停摆（真机 13:05 就发生了一次）。
      final data = await KernelApi.request(inst, '/proxies', timeoutMs: 5000);
      final proxies = data?['proxies'];
      if (proxies is! Map) {
        await _kernelMiss(inst, rt);
        return;
      }
      rt.ctrlMiss = 0;
      final primary = proxies['PROXY'] ?? proxies['GLOBAL'];
      if (primary is Map) {
        var nowName = '${primary['now'] ?? ''}';
        // PROXY 指着 AUTO 这种子组时，真正出网的是子组里的节点：
        // 卡片显示的必须是那个真实节点，否则「当前节点」永远写着 AUTO，和出口对不上。
        final inner = proxies[nowName];
        if (nowName != 'PROXY' && inner is Map) {
          final picked = '${inner['now'] ?? ''}';
          if (picked.isNotEmpty) nowName = picked;
        }
        rt.metrics.node = nowName;
        rt.metrics.nodeType = (primary['type'] ?? '') as String;
      }
    } catch (_) {
      await _kernelMiss(inst, rt);
    }
  }

  /// 控制口还活着吗：直接 TCP 连一下，不解 JSON、不走任何代理。
  Future<bool> _ctrlReachable(Instance inst) async {
    try {
      final socket = await Socket.connect(
        '127.0.0.1',
        inst.ctrlPort,
        timeout: const Duration(milliseconds: 900),
      );
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 控制口连续不通就把状态改成「内核已退出」：
  /// 用户在任务管理器里结束过内核、或者内核自己崩了，界面不能还显示「运行中」。
  ///
  /// 真机 2026-12-26 证据：5 个实例同时自检时 `/proxies` 偶发超时，旧代码连续 3 次
  /// 超时就判死，结果是「界面 0/5 已停止、内核还在跑、端口照旧能连」，巡检自己也停了。
  /// 所以判死前必须先用 TCP 探一次控制口：连得上就不算死，只清零计数。
  Future<void> _kernelMiss(Instance inst, InstRuntime rt) async {
    if (!rt.running) return;
    if (await _ctrlReachable(inst)) {
      rt.ctrlMiss = 0;
      return;
    }
    rt.ctrlMiss++;
    // 上面那次裸 TCP 连不上已经是硬证据（端口没人监听 = 进程没了），
    // 再等 3 轮会让 PAC 在 30 秒里一直指向死端口、浏览器报 ERR_PROXY_CONNECTION_FAILED。
    // 所以 TCP 判死只留 2 轮（≈10 秒）作防抖。
    if (rt.ctrlMiss < 2) return;
    // 内核确实连不上了：按**自己启动的 PID** 收尸，不留僵尸内核占着端口
    // （严禁按进程名匹配杀进程，会误杀 verge-mihomo 把整机网络弄断）
    if (rt.pid > 0) killPid(rt.pid);
    store.runTotalMs[inst.id] = 0;
    rt
      ..status = InstStatus.error
      ..error = '内核已退出（控制口无响应），点启动可重新拉起'
      ..pid = 0
      ..ctrlMiss = 0;
    rt.metrics
      ..exitIp = ''
      ..exitCountry = ''
      ..exitCountryCode = ''
      ..exitIpError = ''
      ..exitNode = ''
      ..exitChecking = false;
    notifyListeners();
  }

  /// 走该实例端口实测出口 IP；失败时把原因留在 metrics.exitIpError
  ///
  /// 一致性约束（用户在真机踩过）：出口必须由该实例自己的端口真实请求得到，
  /// 切换节点/启动瞬间旧出口立即失效，不能拿上一次（可能是别的节点/别的实例）的值冒充。
  ///
  /// [fast]：只试第一个（http）端点、单轮、5 秒超时。用于「刚切完节点先确认能用」，
  /// 不然 https 端点在某些节点上 TLS 握手失败会把整个自检拖到一分钟。
  Future<String> checkIp(
    String id, {
    bool silent = false,
    bool fast = false,
  }) async {
    final inst = _lookup(id);
    if (inst == null) return '';
    final rt = runtimeOf(id);
    if (!rt.running) return '';
    // 旧出口立刻作废：宁可显示「检测中」，也不显示一个对不上的地区
    rt.metrics
      ..exitChecking = true
      ..exitIp = ''
      ..exitCountry = ''
      ..exitCountryCode = ''
      ..exitIpError = ''
      ..exitNode = ''
      ..exitKind = ''
      ..exitIsp = ''
      ..exitAsn = ''
      ..exitProxy = false
      ..exitOrgDone = false;
    notifyListeners();
    // 刚拉起内核时代理口可能还没开始接连接，先确认控制口就绪，再最多试两轮
    try {
      await KernelApi.waitReady(inst, timeout: const Duration(seconds: 4));
    } catch (_) {}
    final endpoints = fast
        ? kIpEndpoints.take(3).toList()
        : kIpEndpoints.take(5).toList();
    final rounds = fast ? 1 : 2;
    final budget = fast ? 5000 : 6000;
    String last = '';
    for (var round = 0; round < rounds; round++) {
      for (final endpoint in endpoints) {
        final started = DateTime.now();
        try {
          // 新起 curl 进程取出口：切节点后不会被旧隧道缓存住（见 fetchExitIp 注释）
          final body = await KernelApi.fetchExitIp(
            inst.port,
            endpoint,
            timeoutMs: budget,
          );
          final probe = IpProbe.parse(body);
          if (probe.ip.isEmpty) throw StateError('返回内容里没有 IP');
          rt.metrics.exitIp = probe.ip;
          rt.metrics.exitCountry = taiwanSafe(probe.country);
          rt.metrics.exitCountryCode = probe.countryCode;
          // 有些端点只回 IP 不回归属地（真机见过只有 IP 没有国家的情况）。
          // 拿到 IP 就用同一个端口再问一次这个 IP 的归属地，补齐「旗帜 + 国家名」；
          // 补不到就保持空，界面只显示 IP，不瞎猜国家。
          if (probe.country.isEmpty && probe.countryCode.isEmpty) {
            try {
              final geo = await KernelApi.fetchExitIp(
                inst.port,
                'http://ip-api.com/json/${probe.ip}'
                '?fields=status,country,countryCode',
                timeoutMs: 4000,
              );
              final decoded = jsonDecode(geo);
              if (decoded is Map) {
                final name = (decoded['country'] ?? '') as String;
                final code = (decoded['countryCode'] ?? '') as String;
                rt.metrics.exitCountry = taiwanSafe(name);
                rt.metrics.exitCountryCode = code;
              }
            } catch (_) {
              // 补不上归属地不影响「出口 IP 是真的」这件事
            }
          }
          rt.metrics.exitIpAt = DateTime.now().millisecondsSinceEpoch;
          rt.metrics.exitIpError = '';
          rt.metrics.exitChecking = false;
          // 用户 2026-12-28：出口类型（机房/住宅/移动网络）随 IP 一起给。
          // ip-api 主源一次就带回来了；从兜底裸 IP 源拿的没有归属信息，
          // 稍后用同一个端口按 IP 补查一次（缓存 + 限频，见 _lookupIpOrg）。
          final org = probe.org;
          if (org != null) {
            _applyIpOrg(rt.metrics, org);
            _cacheIpOrg(probe.ip, org);
          } else {
            rt.metrics
              ..exitKind = ''
              ..exitIsp = ''
              ..exitAsn = ''
              ..exitProxy = false
              ..exitOrgDone = false;
          }
          // 记下这个出口对应的节点：界面据此判断「选中的节点」和「出口」是否一致。
          // 多实例的原规则口例外：出口由订阅规则决定，跟「当前节点」本来就不是一回事，
          // 记空字符串，界面就不会一直挂「出口待复核」（真机 22:45 全量口）。
          rt.metrics.exitNode = (inst.usesOriginalRules && id != kSingleId)
              ? ''
              : rt.metrics.node;
          if (rt.metrics.exitNode.isNotEmpty && probe.ip.isNotEmpty) {
            _nodeExitIp[rt.metrics.exitNode] = probe.ip;
          }
          rt.metrics.latencyMs = DateTime.now()
              .difference(started)
              .inMilliseconds;
          // 这个节点真的从本机出去了：记进全局「已验证可用」名单，
          // 别的端口自检时优先试它（跨实例共享，见 _goodNodeAt）
          _markGood(rt.metrics.node);
          // 端口速览与端口档案共用同一状态源（用户 2026-12-28 实测）：
          // 换地区池 / 自动切换 / 重测后一旦拿到新出口，旧的不通结论立即作废，
          // 不许速览还挂着上一次的「不通 + curl 退出码」。
          _syncPortRowAfterProbe(id, probe.ip);
          notifyListeners();
          if (org == null) unawaited(_lookupIpOrg(inst, probe.ip));
          return probe.ip;
        } catch (err) {
          last = err is StateError ? err.message : err.toString();
        }
      }
      if (round == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 700));
      }
    }
    rt.metrics.exitChecking = false;
    rt.metrics.exitIpError = last.isEmpty ? '检测失败' : _ipErr(last);
    notifyListeners();
    // 用户 2026-12-28 04:0x：fast 失败**不再**递归跑完整五端点两轮
    // （一轮 5×6s + 第二轮 = 一两分钟「检测中」不动，用户看到的就是横杠长期挂）。
    // fast 自己已经打了 3 个端点，失败就把原因亮出来，由调用方（切节点/启动自检）决定要不要再来。
    if (fast) return '';
    rt.metrics.exitChecking = false;
    rt.metrics.exitIpError = last.isEmpty ? '出口检测没有拿到结果' : _ipErr(last);
    notifyListeners();
    return '';
  }

  /// 一次成功的出口实测之后，把这一口的旧结论作废：
  /// 地区池错误清掉，批量重测里记的 fail 快照改成这次的新结果。
  /// 界面（端口速览）本来就只读 metrics，这里保证「上一次的失败」不会以任何形式残留。
  void _syncPortRowAfterProbe(String id, String ip) {
    final rt = runtimeOf(id);
    // 「出口IP互斥」红字归 enforceEgressMutex 管：一次成功实测不能把它抹掉，
    // 否则撞 IP 提示一闪就没、下一个 tick 又因去重不再写（全量/香港1 撞 IP 就是这样）。
    if (rt.pool.error.isNotEmpty &&
        !rt.pool.error.startsWith('出口IP互斥') &&
        !rt.pool.error.startsWith('出口 IP 互斥')) {
      rt.pool.error = '';
    }
    final st = portRetest[id];
    if (st == null || st.status == 'probing') return;
    st
      ..status = 'ok'
      ..error = ''
      ..ip = ip
      ..node = rt.metrics.node
      ..ms = rt.metrics.latencyMs
      ..place =
          '${rt.metrics.exitCountry}${rt.metrics.exitCountryCode.isEmpty ? '' : ' ${rt.metrics.exitCountryCode}'}'
              .trim();
  }

  /// 出口归属信息（运营商 / ASN / 机房·住宅·移动判定）：**按出口 IP 缓存**。  /// 同一个 IP 6 小时内不重复查；出口变了（IP 不同）才重查，避免触发 ip-api 429。
  final Map<String, IpOrgInfo> _ipOrgCache = {};
  final Map<String, int> _ipOrgAt = {};
  final Set<String> _ipOrgPending = {};
  static const int _kIpOrgTtlMs = 6 * 60 * 60 * 1000;

  /// ip-api 免费额度 45 次/分钟：后一次请求至少隔 1.5 秒（≈40/分钟）
  static const int _kIpOrgGapMs = 1500;
  int _ipOrgLastAt = 0;

  void _applyIpOrg(InstMetrics m, IpOrgInfo org) {
    m
      ..exitKind = org.kind
      ..exitIsp = org.operator
      ..exitAsn = org.asn
      ..exitProxy = org.proxy
      ..exitOrgDone = true;
  }

  void _cacheIpOrg(String ip, IpOrgInfo org) {
    if (ip.isEmpty) return;
    if (_ipOrgCache.length > 300) {
      _ipOrgCache.clear();
      _ipOrgAt.clear();
    }
    _ipOrgCache[ip] = org;
    _ipOrgAt[ip] = DateTime.now().millisecondsSinceEpoch;
  }

  /// 按出口 IP 补查归属信息。查不到（429 / 字段缺失 / 网络失败）就留「类型未知」，不猜。
  Future<void> _lookupIpOrg(Instance inst, String ip) async {
    final target = ip.trim();
    if (target.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final cached = _ipOrgCache[target];
    if (cached != null && now - (_ipOrgAt[target] ?? 0) < _kIpOrgTtlMs) {
      final m = runtimeOf(inst.id).metrics;
      if (m.exitIp == target) {
        _applyIpOrg(m, cached);
        _egressLog('${inst.id} 出口归属缓存命中 $target（${cached.kind}），不重复查 ip-api');
        notifyListeners();
      }
      return;
    }
    if (!_ipOrgPending.add(target)) return;
    try {
      final wait = _kIpOrgGapMs - (now - _ipOrgLastAt);
      if (wait > 0) await Future<void>.delayed(Duration(milliseconds: wait));
      _ipOrgLastAt = DateTime.now().millisecondsSinceEpoch;
      _egressLog('${inst.id} 查出口归属 $target（ip-api，限频 ${_kIpOrgGapMs}ms）');
      final org = await KernelApi.fetchIpOrg(inst.port, target);
      if (org == null) {
        _egressLog('${inst.id} 出口归属 $target 查不到，界面显示「类型未知」（不猜）');
        return;
      }
      _cacheIpOrg(target, org);
      _egressLog(
        '${inst.id} 出口归属 $target → ${org.kind} / ${org.operator} / ${org.asn}',
      );
      final m = runtimeOf(inst.id).metrics;
      if (m.exitIp == target) {
        _applyIpOrg(m, org);
        notifyListeners();
      }
    } catch (err) {
      _egressLog('${inst.id} 出口归属 $target 查询失败：$err（显示类型未知）');
    } finally {
      _ipOrgPending.remove(target);
    }
  }

  /// 出口检测的报错要人话：真机上出现过整整一屏「HandshakeException: Connection terminated」
  String _ipErr(Object err) {
    final text = err is StateError ? err.message : '$err';
    if (text.contains('Handshake') || text.contains('handshake')) {
      return '节点 443 不通（TLS 握手失败），点重测可再试';
    }
    if (text.contains('SocketException') ||
        text.contains('Connection') ||
        text.contains('terminated')) {
      return '连接被断开，点重测可再试';
    }
    if (text.contains('Timeout') || text.contains('无响应')) {
      return '隧道无响应（节点可能已失效）';
    }
    return _errText(err);
  }

  /// 红字自愈：卡片报「没有可用节点」但当前节点其实能出网时，别让红字挂几分钟。
  /// 只清误报，不换节点、不动用户的钉住/优先设置。
  final Set<String> _selfHealBusy = {};
  final Map<String, int> _healAt = {};

  Future<void> _healError(String id) async {
    final inst = _lookup(id);
    if (inst == null) return;
    final rt = runtimeOf(id);
    if (!rt.running || rt.pool.error.isEmpty) return;
    // 「出口IP互斥」是配置冲突提示，不是「节点挂」：节点能出网也照样撞 IP，
    // 不能让红字自愈把它清掉（清了下次 tick 又会写、日志刷屏、提示闪烁）。
    if (rt.pool.error.startsWith('出口IP互斥') ||
        rt.pool.error.startsWith('出口 IP 互斥')) {
      return;
    }
    // 20 秒一次就够：太勤会让卡片在「检测中」和红字之间来回闪
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - (_healAt[id] ?? 0) < 20000) return;
    if (!_selfHealBusy.add(id)) return;
    _healAt[id] = nowMs;
    try {
      final now = rt.metrics.node.isEmpty ? rt.pool.node : rt.metrics.node;
      // 报错时说「没有可用节点」，那这里就用当前选中节点再验一次（只读测延迟，不切组）
      if (now.isNotEmpty && now != 'AUTO') {
        if (await probeNodeDelay(id, now, timeoutMs: 4000) <= 0) return;
      }
      if (!await _probe204(inst, timeoutMs: 4000)) return;
      rt.pool
        ..error = ''
        ..node = now
        ..record(now, true);
      if (rt.pool.why.isEmpty) rt.pool.why = '当前节点可用（自动复检通过）';
      notifyListeners();
      // 出口 IP 也必须能拿到：只探健康地址可能是内核 502 的半死状态
      await checkIp(id, silent: true, fast: true);
      final rtAfter = runtimeOf(id);
      if (rtAfter.metrics.exitIp.isEmpty) {
        rtAfter.pool.error = '出口 IP 拿不到（节点半死或内核 502），已在后台继续找可用节点';
        notifyListeners();
      }
    } finally {
      _selfHealBusy.remove(id);
    }
  }

  // ------------------------------------------------------------ 节点池

  /// 每个端口最近一次 DNS 泄漏自检结果
  final Map<String, DnsLeakResult> dnsLeaks = {};

  /// 经该端口自己的代理请求一个会回显 DNS 解析器信息的服务。
  /// 解析器地区与出口地区不一致时标 mismatch（说明 DNS 没跟着代理走，有泄漏风险）。
  Future<DnsLeakResult> checkDnsLeak(String id) async {
    final inst = _lookup(id);
    final rt = runtimeOf(id);
    if (inst == null || !rt.running) {
      throw StateError('端口没在运行，先启动再自检');
    }
    final result = dnsLeaks.putIfAbsent(id, () => DnsLeakResult());
    result
      ..busy = true
      ..error = '';
    notifyListeners();
    try {
      final body = await KernelApi.fetchViaProxy(
        inst.port,
        'http://edns.ip-api.com/json',
        timeoutMs: 9000,
      );
      final data = jsonDecode(body);
      final dns = data is Map ? data['dns'] : null;
      if (dns is Map) {
        result.resolverIp = '${dns['ip'] ?? ''}';
        result.resolverGeo = '${dns['geo'] ?? ''}';
      }
      if (result.resolverIp.isEmpty) {
        throw StateError('返回里没有 DNS 解析器信息');
      }
      result.exitCountry = rt.metrics.exitCountry;
      result.mismatch =
          result.resolverGeo.isNotEmpty &&
          result.exitCountry.isNotEmpty &&
          !_sameCountry(result.resolverGeo, result.exitCountry);
      result.at = DateTime.now().millisecondsSinceEpoch;
    } catch (err) {
      result.error = _errText(err);
    } finally {
      result.busy = false;
      notifyListeners();
    }
    return result;
  }

  /// 粗略判两个地区描述是不是同一个地方（一端是 "China"/"CN"，另一端是 "中国"）
  bool _sameCountry(String a, String b) {
    final left = a.toLowerCase();
    final right = b.toLowerCase();
    if (left.contains(right) || right.contains(left)) return true;
    const alias = {
      '香港': 'hong kong',
      '日本': 'japan',
      '新加坡': 'singapore',
      '美国': 'united states',
      '韩国': 'south korea',
      '台湾': 'taiwan',
      '英国': 'united kingdom',
      '德国': 'germany',
      '中国': 'china',
    };
    for (final entry in alias.entries) {
      final inLeft = left.contains(entry.key) || left.contains(entry.value);
      final inRight = right.contains(entry.key) || right.contains(entry.value);
      if (inLeft && inRight) return true;
    }
    return false;
  }

  // ------------------------------------------------------------ 节点池

  PoolSnapshot _pool = PoolSnapshot.empty;

  /// 最近一次构建好的共享节点池（所有端口档案共用这一份）
  PoolSnapshot get pool => _pool;

  /// 每个端口档案上次健康检查的时间（毫秒）
  final Map<String, int> _poolCheckedAt = {};

  /// 每个端口档案上次出口巡检的时间（毫秒），避免每秒钟都去测
  final Map<String, int> _egressAt = {};

  /// 被拒绝（节点全挂）后下一次重试的间隔（分钟）：多口按端口自检间隔
  /// （poolInterval），单口按「节点测延迟定时」；都没设就 1 分钟。
  int nextRetryMinutes({bool single = false}) {
    final primary = single ? store.nodeProbeIntervalMin : store.poolInterval;
    final fallback = single ? store.poolInterval : store.nodeProbeIntervalMin;
    final min = primary > 0 ? primary : fallback;
    return min > 0 ? min.clamp(1, 3600) : 1;
  }

  int nextDelayProbeAt({bool single = false}) {
    return DateTime.now().millisecondsSinceEpoch +
        nextRetryMinutes(single: single) * 60000;
  }

  /// 每个实例上次「经本端口探健康地址」的时间（毫秒）。
  /// 出口 IP 有值不代表这个端口现在还能上网：真机 17892 拿到 JP 出口 IP 后，
  /// 经端口请求 generate_204 一直是 502/000，界面却照旧显示「正常 + 出口 JP」。
  /// 所以即使出口看起来有效，也要定期真探一次，探不通就把出口作废重新自检。
  final Map<String, int> _healthAt = {};

  /// 健康探测连续失败计数与上次作废时间（防抖：连续 _healthMissNeed 次才作废，
  /// 作废后 90 秒内不再作废，避免探测把人自己晃死）。
  static const int _healthMissNeed = 2;
  final Map<String, int> _healthMiss = {};
  final Map<String, int> _healthResetAt = {};

  DateTime _lastPoolBuildAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 上次「按间隔自动刷新节点池」的时间（界面显示「上次刷新时间」）
  DateTime _lastPoolRefreshAt = DateTime.fromMillisecondsSinceEpoch(0);

  DateTime get lastPoolRefreshAt => _lastPoolRefreshAt;
  bool _poolBuilding = false;

  /// 重新解析所有订阅，重组节点池（去重 + 地区归类）。
  /// 解析结果只在这里产生一次，端口档案都从这份池子里取节点。
  Future<PoolSnapshot> refreshPool() async {
    if (_poolBuilding) return _pool;
    _poolBuilding = true;
    try {
      final snapshot = await PoolBuilder(store, order: store.poolOrder).build();
      _pool = snapshot;
      _lastPoolBuildAt = DateTime.now();
      notifyListeners();
      return snapshot;
    } finally {
      _poolBuilding = false;
    }
  }

  /// 池子超过 30 秒没重建就先重建（启动端口档案前用，保证节点是最新的）
  Future<void> _ensurePoolFresh() async {
    if (DateTime.now().difference(_lastPoolBuildAt).inSeconds > 30) {
      await refreshPool();
    }
  }

  /// 某个端口档案能用的候选节点（按订阅范围 + 选择方式过滤）
  List<PoolNode> poolCandidates(Instance inst) {
    if (inst.poolIds.isEmpty) return const [];
    final inScope = _pool.nodes
        .where((node) => inst.poolIds.contains(node.profileId))
        .toList();
    if (inScope.isEmpty) return const [];
    switch (inst.pickKind) {
      case 'node':
        final target = inst.pickValue.trim();
        if (target.isEmpty) return const [];
        return inScope.where((node) => node.name == target).toList();
      case 'region':
        final region = inst.pickValue.trim();
        if (region.isEmpty) return inScope;
        return inScope.where((node) => node.region == region).toList();
      default:
        return inScope;
    }
  }

  /// 从池子里挑延迟最低的节点（0/-1 视为不可用）
  ///
  /// 目前单端口的 AUTO 选优走的是「敲门排序 + 204 确认」那条链路，
  /// 这个纯延迟挑选器先留着给多实例的自动挑选复用，暂未接线，故忽略未使用告警。
  // ignore: unused_element
  PoolNode? _bestCandidate(List<PoolNode> candidates, {String exclude = ''}) {
    PoolNode? best;
    for (final node in candidates) {
      if (node.name == exclude) continue;
      final delay = node.delay;
      if (delay <= 0) continue;
      if (best == null || delay < best.delay) best = node;
    }
    return best;
  }

  /// 链式代理的跳板：节点里 dialer-proxy 引用的那个节点也必须写进配置，
  /// 否则内核会报 "dialer-proxy not found" 直接起不来。跳板只进 proxies、不进选择组。
  List<PoolNode> poolTransitFor(List<PoolNode> candidates) {
    final selected = candidates.map((node) => node.name).toSet();
    final result = <PoolNode>[];
    final seen = <String>{...selected};
    void visit(PoolNode node) {
      final ref = node.raw['dialer-proxy'];
      if (ref is! String || ref.isEmpty) return;
      if (!seen.add(ref)) return;
      final transit = _pool.byName(ref);
      if (transit == null) return;
      result.add(transit);
      visit(transit);
    }

    for (final node in candidates) {
      visit(node);
    }
    return result;
  }

  /// 地区池健康检查 + 断线自动切换。
  ///
  /// 规则：当前节点可用且没超阈值 → 什么都不做；
  /// 当前节点失败或超阈值 → 在冷却期外切到同池延迟最低的另一个节点；
  /// 池里全部不可用 → 明确记错误（界面显示「已拒绝连接」），绝不悄悄直连。
  Future<void> poolHealthCheck(String id, {bool force = false}) async {
    final inst = store.find(id);
    if (inst == null) return;
    if (!inst.usesPool || inst.pickKind != 'region') return;
    final rt = runtimeOf(id);
    if (!rt.running) return;
    if (!_poolChecking.add(id)) return; // 同一端口不并发检查（会互相清空延迟数据）
    final now = DateTime.now().millisecondsSinceEpoch;
    final interval = store.poolInterval.clamp(10, 3600) * 1000;
    final last = _poolCheckedAt[id] ?? 0;
    if (!force && now - last < interval) {
      _poolChecking.remove(id);
      return;
    }
    try {
      _poolCheckedAt[id] = now;
      await _poolHealthCheckInner(inst, rt, now);
    } finally {
      _poolChecking.remove(id);
    }
  }

  final Set<String> _poolChecking = {};

  Future<void> _poolHealthCheckInner(
    Instance inst,
    InstRuntime rt,
    int now,
  ) async {
    final id = inst.id;

    final candidates = poolCandidates(inst);
    if (candidates.isEmpty) {
      rt.pool.error = '这个地区池里没有节点（${regionLabel(inst.pickValue)}）';
      notifyListeners();
      return;
    }

    Map<String, int> delays;
    {
      // 逐个节点测，单个死节点只记 -1；用整组测速时只要有一个超时就整组 504，健康检查会整体失效
      final current0 = rt.metrics.node.isNotEmpty
          ? rt.metrics.node
          : rt.pool.node;
      final probe = <String>{...candidates.take(20).map((node) => node.name)};
      if (current0.isNotEmpty) probe.add(current0);
      delays = await testNodeDelays(id, probe.toList());
    }
    if (delays.values.every((value) => value <= 0)) {
      // 一个都测不通：不管是节点全挂还是本机断网，都当「池不可用」处理并明确拒绝，
      // 配置里也是 PROXY -> REJECT，不会悄悄直连。
      // 但端口继续跑、节点不动，等下一次测延迟（用户 2026-12-29 22:06）。
      rt.pool
        ..delays.clear()
        ..error = '${regionLabel(inst.pickValue)}池全部节点不可用，已拒绝连接（保持当前节点，到点再测）'
        ..switchReason = '全部不可用';
      _egressAt[id] = nextDelayProbeAt();
      notifyListeners();
      return;
    }
    rt.pool.delays
      ..clear()
      ..addAll(delays);
    for (final node in candidates) {
      final delay = delays[node.name];
      if (delay != null) {
        node.delay = delay;
        if (delay > 0) rt.pool.dead.remove(node.name);
      }
    }

    // 手动选节点：只刷新延迟数据（给列表显示），绝不换 PROXY 组
    if (store.prefsFor(id).isManual) {
      final manual = store.prefsFor(id).manualNode;
      rt.pool
        ..node = manual
        ..error = ''
        ..why = '手动选择「$manual」（AUTO 不会擅自切回）';
      notifyListeners();
      return;
    }

    final current = rt.metrics.node.isNotEmpty ? rt.metrics.node : rt.pool.node;
    final currentDelay = delays[current] ?? -1;
    final threshold = inst.delayThreshold > 0
        ? inst.delayThreshold
        : store.poolThreshold;

    // 用户 2026-12-28 00:13：平时每轮只用敲门延迟；**完整 204 复核当前节点**
    // 降频到 5 分钟一次（切节点时另有一次确认，不受这里限制）。
    final fullDue = now - (_lastFull204[id] ?? 0) > 300000;
    var currentOk = currentDelay > 0 && currentDelay <= threshold;
    if (currentOk && fullDue && current.isNotEmpty) {
      final egress = await _probe204Ex(inst, timeoutMs: 8000);
      if (egress.limited) {
        // 探针地址全部被限频：没法判定节点真假，保持当前节点、不标 dead、不换线
        _egressLog('完整 204 复核：探针地址全部受限，暂缓判定 ${inst.name}（保持当前节点 $current）');
        rt.pool.error = '检测受限：探针地址被限频，暂时无法复核出口（保持当前节点，稍后重试）';
        notifyListeners();
        return;
      }
      _lastFull204[id] = now;
      if (!egress.ok) {
        currentOk = false;
        _egressLog('完整 204 复核：当前节点 $current 敲门 ${currentDelay}ms 但 204 不通');
      } else {
        _egressLog('完整 204 复核：当前节点 $current 经 ${inst.port} 通');
      }
    }

    if (currentOk) {
      final keepMutex = _isMutexError(rt.pool.error);
      final keepError = rt.pool.error;
      rt.pool
        ..node = current
        ..error = keepMutex ? keepError : '';
      final node = _pool.byName(current);
      if (node != null) {
        rt.pool
          ..source = node.profileName
          ..region = node.region;
      }
      tick.value++;
      return;
    }

    if (now < rt.pool.cooldownUntil) {
      // 冷却期内不来回抖，等下一轮
      notifyListeners();
      return;
    }

    // 用户 2026-12-28 00:13：切候选前必须**完整 204 经本端口确认真出网**才切；
    // 确认不过就标「代理不可用」并换下一个候选；全都不行就明确拒绝，绝不直连。
    final rawOrdered = _rankCandidates(
      rt,
      candidates,
      delays,
      exclude: current,
    );
    // 出口 IP 互斥开启时：自动选优也要避开其它运行端口正在用的节点/已知撞 IP 节点，
    // 否则互斥刚把端口换走，自动选优下一轮又按最低延迟挑回同一个节点（真机 21:49 循环）。
    final occupiedNodes = _mutexOccupiedNodes(exceptId: id);
    final collidingNodes = _mutexCollidingNodes(
      _mutexOccupiedIps(exceptId: id),
      exceptId: id,
    );
    final ordered = store.egressMutex
        ? rawOrdered
              .where((node) => !occupiedNodes.contains(node.name))
              .where((node) => !collidingNodes.contains(node.name))
              .toList()
        : rawOrdered;
    if (ordered.isEmpty) {
      if (store.egressMutex && rawOrdered.isNotEmpty) {
        rt.pool
          ..error = '出口IP互斥：同地区池里没有别的节点可避开其它运行端口的出口（保持当前节点）'
          ..switchReason = '互斥：无可用候选';
        _egressAt[id] = nextDelayProbeAt();
        notifyListeners();
        return;
      }
      rt.pool.error =
          '${regionLabel(inst.pickValue)}池全部节点不可用，已拒绝连接（保持当前节点，到点再测）';
      rt.pool.switchReason = '全部不可用';
      _egressAt[id] = nextDelayProbeAt();
      notifyListeners();
      return;
    }

    final reason = current.isEmpty
        ? '没有正在使用的节点，自动选优'
        : (currentDelay <= 0
              ? '当前节点 $current 不可用'
              : '当前节点延迟 ${currentDelay}ms 超过阈值 ${threshold}ms');
    String? confirmed;
    var mutexBlocked = false;
    var probeLimited = false;
    for (final cand in ordered) {
      try {
        await selectNode(id, 'PROXY', cand.name, lockManual: false);
      } catch (err) {
        _egressLog('切到 ${cand.name} 失败：$err');
        continue;
      }
      final probe = await _probe204Ex(inst, timeoutMs: 6000);
      if (!probe.ok) {
        if (probe.limited) {
          // 探针全被限频：不是节点的问题，不能写 dead 名单，直接停手保持当前节点
          probeLimited = true;
          _egressLog('候选 ${cand.name} 204 复核受限（探针地址被限频），不标死、保持当前节点');
          break;
        }
        // 敲门通但 204 不通：代理环节不可用（认证/参数/SOCKS 被拒等），不进候选
        rt.pool.delays[cand.name] = -1;
        rt.pool.dead.add(cand.name);
        rt.pool.record(cand.name, false);
        _egressLog(
          '候选 ${cand.name} 敲门 ${delays[cand.name] ?? -1}ms 但 204 不通，标代理不可用，换下一个',
        );
        continue;
      }
      if (store.egressMutex) {
        // 节点名不同但落地出口可能是同一个 IP：204 通后再按本端口实测出口核对一次
        await checkIp(id, silent: true, fast: true);
        final candIp = rt.metrics.exitIp.trim();
        if (candIp.isNotEmpty && _mutexExitCollides(id, candIp)) {
          mutexBlocked = true;
          _egressLog('候选 ${cand.name} 出口 $candIp 已被其它端口占用（互斥），换下一个');
          continue;
        }
      }
      confirmed = cand.name;
      rt.pool
        ..node = cand.name
        ..source = cand.profileName
        ..region = cand.region
        ..switchedAt = now
        ..switchReason = reason
        ..error = ''
        ..cooldownUntil = now + store.poolCooldown.clamp(0, 3600) * 1000;
      _lastFull204[id] = now;
      _egressLog(
        '自动切换：$current → ${cand.name}（敲门 ${delays[cand.name] ?? -1}ms，204 已确认；原因：$reason）',
      );
      notifyListeners();
      unawaited(checkIp(id, silent: true));
      break;
    }
    if (confirmed == null) {
      // 全都不行也不许停在最后一个试过的死节点上：切回探测前的节点，端口继续跑，
      // 到用户设的测延迟时间再重测（用户 2026-12-29 22:06）。
      if (current.isNotEmpty) {
        try {
          await KernelApi.request(
            inst,
            '/proxies/PROXY',
            method: 'PUT',
            body: {'name': current},
            timeoutMs: 5000,
          );
          rt.metrics.node = current;
        } catch (_) {}
      }
      rt.pool.error = probeLimited
          ? '检测受限：探针地址被限频，暂时无法确认候选出口（保持「${current.isEmpty ? '无' : current}」，稍后重试）'
          : mutexBlocked
          ? '出口IP互斥：同地区池候选的出口都与其它运行端口冲突（保持「${current.isEmpty ? '无' : current}」，到点再测）'
          : '${regionLabel(inst.pickValue)}池候选 204 不通，已拒绝连接（保持「${current.isEmpty ? '无' : current}」，到点再测）';
      rt.pool.switchReason = probeLimited
          ? '探针受限'
          : mutexBlocked
          ? '互斥：候选出口全冲突'
          : '候选 204 全失败';
      _egressAt[id] = nextDelayProbeAt();
      notifyListeners();
    }
  }

  /// 按敲门延迟从快到慢排候选（只留敲门通、且不在死名单里的）
  List<PoolNode> _rankCandidates(
    InstRuntime rt,
    List<PoolNode> candidates,
    Map<String, int> delays, {
    String exclude = '',
  }) {
    final list = candidates
        .where((node) => node.name != exclude)
        .where((node) => !rt.pool.dead.contains(node.name))
        .where((node) => (delays[node.name] ?? -1) > 0)
        .toList();
    list.sort(
      (a, b) => (delays[a.name] ?? 999999).compareTo(delays[b.name] ?? 999999),
    );
    return list;
  }

  /// 上一次「完整 204 复核当前节点」的时间（每实例，5 分钟一次）
  final Map<String, int> _lastFull204 = {};

  // ------------------------------------------------------------ 规则模拟

  /// 模拟分流：给一个域名或进程名，返回命中哪条规则、走哪个端口、当前出口节点
  RouteSimulation simulateRoute(String input) {
    final raw = input.trim();
    if (raw.isEmpty) {
      return const RouteSimulation(
        kind: 'empty',
        title: '什么都没输入',
        detail: '填一个域名（如 youtube.com）或进程名（如 chrome.exe）再试',
      );
    }
    final lowerInput = raw.toLowerCase();
    final looksLikeProcess =
        lowerInput.endsWith('.exe') ||
        lowerInput.endsWith('.bat') ||
        lowerInput.endsWith('.cmd') ||
        raw.contains('\\');
    if (looksLikeProcess) {
      for (final rule in store.softwareRules) {
        if (!rule.enabled) continue;
        if (rule.process.toLowerCase() == raw.toLowerCase()) {
          final inst = store.find(rule.instanceId);
          return RouteSimulation(
            kind: 'process',
            title: '命中软件规则：${rule.process}',
            detail: inst == null
                ? '目标端口档案已被删除，这条规则不生效'
                : '目标端口：${inst.name} · 127.0.0.1:${inst.port}\n生效方式：PAC 看不到进程，必须把这个端口填进该软件自己的代理设置；或在 TUN/全局流量进内核后用 PROCESS-NAME 命中（当前未启用 TUN）',
            instanceId: rule.instanceId,
          );
        }
      }
      return RouteSimulation(
        kind: 'process',
        title: '没有命中任何软件规则：$raw',
        detail: 'PAC 不能按进程分流；要么在该软件里直接填某个端口，要么加一条软件规则做记录',
      );
    }

    final host = normalizeRouteDomain(raw);
    final candidates = <String>[host];
    if (raw.toLowerCase() != host) candidates.add(raw.toLowerCase());

    for (var i = 0; i < store.routeRules.length; i++) {
      final rule = store.routeRules[i];
      if (!rule.enabled) continue;
      final domain = rule.domain.trim().toLowerCase();
      if (domain.isEmpty) continue;
      final hit = switch (rule.match) {
        kMatchExact => candidates.any((h) => h == domain),
        kMatchKeyword => candidates.any((h) => h.contains(domain)),
        _ => candidates.any((h) => h == domain || h.endsWith('.$domain')),
      };
      if (!hit) continue;
      final inst = store.find(rule.instanceId);
      if (inst == null) {
        return RouteSimulation(
          kind: 'domain',
          title: '第 ${i + 1} 条规则命中，但目标端口档案已被删除',
          detail: '这条规则现在没有出口，等于连接失败',
        );
      }
      final rt = runtimeOf(inst.id);
      final node = rt.metrics.node.isNotEmpty ? rt.metrics.node : rt.pool.node;
      return RouteSimulation(
        kind: 'domain',
        title: '命中第 ${i + 1} 条规则：${matchKindLabel(rule.match)} $domain',
        detail:
            '目标端口档案：${inst.name} · 127.0.0.1:${inst.port}\n${rt.running ? '端口运行中 · 当前节点：${node.isEmpty ? '未知' : node}' : '端口没在运行：命中后会连不上（PAC 不会替你退回直连）'}',
        instanceId: inst.id,
      );
    }

    final fallback = store.find(store.defaultRouteId);
    final reject = store.pacRejectFallback;
    return RouteSimulation(
      kind: 'domain',
      title: '没有命中规则，走默认走向',
      detail: fallback == null
          ? (reject ? '默认：拒绝连接（勾了「失败就拒绝」，不退回直连）' : '默认：直连（本机网络）')
          : '默认：${fallback.name} · 127.0.0.1:${fallback.port}${reject ? '（失败就拒绝连接）' : '（失败退回直连）'}',
      instanceId: fallback?.id ?? '',
    );
  }

  // ------------------------------------------------------------ 增删改

  String _randomId() {
    final rand = Random.secure();
    final bytes = List<int>.generate(4, (_) => rand.nextInt(256));
    return 'i_${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
  }

  String _randomSecret() {
    final rand = Random.secure();
    return List<int>.generate(
      16,
      (_) => rand.nextInt(256),
    ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// 兼容口：多实例的**第一个端口**用 7897，新端口从 kMultiPortStart 往后排。
  /// 只迁移「从来没手改过」的老默认端口（17890）：用户自己填过的端口一律不动。
  /// 7897 已被别的程序占着就顺延（继续用原端口），绝不抢。
  Future<void> migrateCompatPort() async {
    if (store.instances.isEmpty) return;
    // 只做一次：做完（或确认不需要做）就打标记，之后用户把第一个端口改成
    // 17890 也好、改成别的也好，系统都不再插手。
    if (store.compatPortMigrated) return;
    if (store.instances.any((i) => i.port == kCompatPort)) {
      store.compatPortMigrated = true;
      await store.save();
      return;
    }
    final first = store.orderedInstances.first;
    if (first.port != kMultiPortStart) {
      store.compatPortMigrated = true;
      await store.save();
      return;
    }
    if (!await store.portFree(kCompatPort)) {
      compatPortNote = L.f('兼容口 {0} 已被其它程序占用，已顺延：第一个端口继续用 {1}，新增端口从 {2} 往后排', [
        kCompatPort,
        first.port,
        kMultiPortStart,
      ]);
      _egressLog(compatPortNote);
      store.compatPortMigrated = true;
      await store.save();
      return;
    }
    first.port = kCompatPort;
    store.compatPortMigrated = true;
    await store.save();
    compatPortNote = L.f('第一个端口已换到兼容口 {0}，新增端口从 {1} 往后排', [
      kCompatPort,
      kMultiPortStart,
    ]);
    _egressLog(compatPortNote);
  }

  /// 控制口对齐：一个端口档案的「控制端口」默认就是「端口 + 1000」（17891 ↔ 18891）。
  /// 老版本在 7897 继承 18890 之后，从 17890 起的控制口整体错位一格（17890 ↔ 18891），
  /// 而且新档案还会撞到别人正在用的控制口。**只在第一次**统一挪回来：代理端口一律不动，
  /// 只改控制口；撞到已被占用的号就顺延。
  ///
  /// 之后（[AppStore.ctrlPortAligned] 已置位）只修真正的撞号，不再按「端口 + 1000」
  /// 强行重算——否则用户手填的控制端口每次启动都会被改回去（用户 2026-12-29 报）。
  Future<void> alignCtrlPorts() async {
    if (store.instances.isEmpty) return;
    if (store.ctrlPortAligned) {
      await _fixCtrlCollisions();
      return;
    }
    final ordered = [...store.instances]
      ..sort((a, b) => a.port.compareTo(b.port));
    // 先把所有代理端口占位：控制口绝不能落到别人的代理口上
    final taken = <int>{for (final inst in ordered) inst.port};
    var changed = 0;
    for (final inst in ordered) {
      // 只收拾两种真问题：老版本那个整体错位一格的号（端口+1001 / 7897 的 18890），
      // 以及跟别人撞号的。用户自己填过、又不撞号的控制口，一个都不动。
      final legacyOffByOne =
          inst.ctrlPort == inst.port + 1001 ||
          (inst.port == kCompatPort && inst.ctrlPort == 18890);
      final collide =
          taken.contains(inst.ctrlPort) || inst.ctrlPort == inst.port;
      if (!legacyOffByOne && !collide) {
        taken.add(inst.ctrlPort);
        continue;
      }
      var cand = inst.port + 1000;
      if (cand > 65535) cand = inst.port - 1000;
      for (var i = 0; i < 400 && taken.contains(cand); i++) {
        cand += 1;
        if (cand > 65535) cand = inst.port - 1000 + i + 1;
      }
      taken.add(cand);
      if (inst.ctrlPort != cand) {
        inst.ctrlPort = cand;
        changed++;
      }
    }
    store.ctrlPortAligned = true;
    await store.save();
    if (changed == 0) return;
    _egressLog('控制端口已按「端口 + 1000」对齐：$changed 个端口档案改了控制口（代理端口未动）');
  }

  /// 迁移完成后的日常校验：只处理「两个档案控制口相同 / 控制口撞到别人的代理口」。
  /// 用户自己填的、不撞号的号一律原样保留。
  Future<void> _fixCtrlCollisions() async {
    final ports = <int>{for (final inst in store.instances) inst.port};
    final seen = <int>{};
    var fixed = 0;
    for (final inst in store.instances) {
      var cand = inst.ctrlPort;
      var guard = 0;
      while ((seen.contains(cand) || ports.contains(cand)) && guard < 400) {
        cand += 1;
        if (cand > 65535) cand = inst.ctrlPort - 400 + guard;
        guard++;
      }
      seen.add(cand);
      if (cand != inst.ctrlPort) {
        inst.ctrlPort = cand;
        fixed++;
      }
    }
    if (fixed == 0) return;
    await store.save();
    _egressLog('控制端口撞号：$fixed 个端口档案的控制口顺延到空闲号（代理端口未动）');
  }

  /// 新建端口档案时预填的端口：第一个档案用兼容口 7897（被占则顺延到 17890 起），
  /// 之后的档案一律从 17890 往后排，不再碰 7897。
  Future<({int port, String note})> pickInstancePort() async {
    if (store.instances.isEmpty) {
      if (await store.portFree(kCompatPort)) {
        return (port: kCompatPort, note: '');
      }
      final free = await store.suggestFreePort(from: kMultiPortStart);
      return (
        port: free,
        note: L.f('兼容口 {0} 已被其它程序占用，已顺延到 {1}', [kCompatPort, free]),
      );
    }
    return (port: await store.suggestFreePort(from: kMultiPortStart), note: '');
  }

  Future<Instance> createInstance({
    required String name,
    required int port,
    required int ctrlPort,
    required String subscription,
    required String mode,
    required String note,
    List<String>? poolIds,
    String? pickKind,
    String? pickValue,
    bool? udp,
    bool? autoStart,
    bool? autoFailover,
    int? speedInterval,
    int? delayThreshold,
    bool? pinned,
    bool? allowLan,
    String? lanUser,
    String? lanPass,
    bool? ruleDomesticDirect,
    bool? ruleAdBlock,
    String? streamRegion,
    String? egressInterface,
  }) async {
    final portError = await store.checkPortConflict(port, ctrlPort);
    if (portError != null) throw StateError(portError);
    final sub = subscription.trim();
    final pool = (poolIds ?? const <String>[])
        .where((id) => id.isNotEmpty)
        .toList();
    if (sub.isNotEmpty && pool.isEmpty) _checkSubscription(sub);
    final inst = Instance(
      id: _randomId(),
      name: name.trim().isEmpty
          ? '实例 ${store.instances.length + 1}'
          : name.trim(),
      port: port,
      ctrlPort: ctrlPort,
      secret: _randomSecret(),
      subscription: sub,
      mode: mode,
      note: note.trim(),
      poolIds: pool,
      pickKind: pickKind ?? (pool.isEmpty ? 'sub' : 'region'),
      pickValue: pickValue ?? '',
      udp: udp ?? true,
      autoStart: autoStart ?? false,
      autoFailover: autoFailover ?? true,
      speedInterval: speedInterval ?? 0,
      delayThreshold: delayThreshold ?? store.poolThreshold,
      pinned: pinned ?? false,
      allowLan: allowLan ?? false,
      lanUser: lanUser ?? '',
      lanPass: lanPass ?? '',
      ruleDomesticDirect: ruleDomesticDirect ?? false,
      ruleAdBlock: ruleAdBlock ?? false,
      streamRegion: streamRegion ?? '',
      egressInterface: (egressInterface ?? '').trim(),
    );
    store.instances.add(inst);
    await store.save();
    notifyListeners();
    return inst;
  }

  Future<void> updateInstance(
    String id, {
    required String name,
    required int port,
    required int ctrlPort,
    required String subscription,
    required String mode,
    required String note,
    List<String>? poolIds,
    String? pickKind,
    String? pickValue,
    bool? udp,
    bool? autoStart,
    bool? autoFailover,
    int? speedInterval,
    int? delayThreshold,
    bool? pinned,
    bool? allowLan,
    String? lanUser,
    String? lanPass,
    bool? ruleDomesticDirect,
    bool? ruleAdBlock,
    String? streamRegion,
    String? egressInterface,
  }) async {
    final inst = _lookup(id);
    if (inst == null) throw StateError('实例不存在');
    // 以前这里直接抛「请先停止再修改」，用户改完点保存其实什么都没落库，
    // 关掉编辑卡再打开就全是旧值（用户 2026-12-29 报「改了又回去」）。
    // 现在：改动照常落库，正在跑的这个口改完自动重启一次，让新设置真的生效。
    final wasRunning =
        runtimeOf(id).running || runtimeOf(id).status == InstStatus.starting;
    final portError = await store.checkPortConflict(
      port,
      ctrlPort,
      ignoreId: id,
    );
    if (portError != null) throw StateError(portError);
    final sub = subscription.trim();
    final pool = (poolIds ?? inst.poolIds)
        .where((pid) => pid.isNotEmpty)
        .toList();
    if (sub.isNotEmpty && pool.isEmpty) _checkSubscription(sub);
    inst
      ..name = name.trim().isEmpty ? inst.name : name.trim()
      ..port = port
      ..ctrlPort = ctrlPort
      ..subscription = sub
      ..mode = mode
      ..note = note.trim()
      ..poolIds = pool
      ..pickKind = pickKind ?? inst.pickKind
      ..pickValue = pickValue ?? inst.pickValue
      ..udp = udp ?? inst.udp
      ..autoStart = autoStart ?? inst.autoStart
      ..autoFailover = autoFailover ?? inst.autoFailover
      ..speedInterval = speedInterval ?? inst.speedInterval
      ..delayThreshold = delayThreshold ?? inst.delayThreshold
      ..pinned = pinned ?? inst.pinned
      ..allowLan = allowLan ?? inst.allowLan
      ..lanUser = lanUser ?? inst.lanUser
      ..lanPass = lanPass ?? inst.lanPass
      ..ruleDomesticDirect = ruleDomesticDirect ?? inst.ruleDomesticDirect
      ..ruleAdBlock = ruleAdBlock ?? inst.ruleAdBlock
      ..streamRegion = streamRegion ?? inst.streamRegion
      ..egressInterface = (egressInterface ?? inst.egressInterface).trim()
      ..updatedAt = DateTime.now().millisecondsSinceEpoch;
    runtimeOf(id).pool.reset();
    await store.save();
    notifyListeners();
    if (wasRunning) {
      // 端口 / 选择方式 / 规则来源这些改完不重启是不会生效的，别让界面写着新设置、
      // 内核还在旧配置上跑。重启失败就把原因记下来，不吞掉。
      try {
        await restartInstance(id);
      } catch (err) {
        _egressLog('改完设置后重启 ${inst.name} 失败：${_errText(err)}');
      }
    }
  }

  /// 改多端口档案的「规则来源」三档：fixed（固定出口，默认）/ original（原规则）/ custom（自定义规则集）
  /// 原规则档会弹提醒（出口不固定、不可绑 MuseIsle），提醒文案由界面显示，这里只落库+重启。
  Future<void> setRuleSource(String id, String source) async {
    final inst = store.find(id);
    if (inst == null) return;
    if (!const ['fixed', 'original', 'custom'].contains(source)) return;
    inst
      ..ruleSource = source
      ..updatedAt = DateTime.now().millisecondsSinceEpoch;
    if (source == 'original' && inst.ruleProfileId.isEmpty) {
      // 默认挑第一条有规则的订阅，省得用户还得自己选
      for (final profile in store.profiles) {
        if (profile.ruleCount > 0) {
          inst.ruleProfileId = profile.id;
          break;
        }
      }
      if (inst.ruleProfileId.isEmpty && inst.poolIds.isNotEmpty) {
        inst.ruleProfileId = inst.poolIds.first;
      }
    }
    runtimeOf(id).pool.reset();
    await store.save();
    notifyListeners();
    if (runtimeOf(id).running) {
      await restartInstance(id);
    }
  }

  /// 原规则档指定跑哪一条订阅的整包（规则和组都从这条订阅来）
  Future<void> setRuleProfile(String id, String profileId) async {
    final inst = store.find(id);
    if (inst == null) return;
    inst
      ..ruleProfileId = profileId
      ..updatedAt = DateTime.now().millisecondsSinceEpoch;
    runtimeOf(id).pool.reset();
    await store.save();
    notifyListeners();
    if (runtimeOf(id).running) {
      await restartInstance(id);
    }
  }

  /// 订阅里某个策略组的选点（按订阅记忆）：组名对不上就当没选过
  Future<void> setProfileGroupPick(
    String profileId,
    String group,
    String node,
  ) async {
    final picks = store.profilePicks.putIfAbsent(
      profileId,
      () => <String, String>{},
    );
    if (node.isEmpty) {
      picks.remove(group);
    } else {
      picks[group] = node;
    }
    await store.save();
    notifyListeners();
  }

  /// 用户自定义规则（前置覆盖层）：按订阅分开存
  Future<void> setProfileRules(String profileId, List<String> rules) async {
    store.profileRules[profileId] = rules
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
    await store.save();
    notifyListeners();
  }

  /// 出口 IP 互斥开关（用户 2026-12-27 20:00 定版）：默认关，状态持久保存。
  bool get egressMutex => store.egressMutex;

  Future<void> setEgressMutex(bool on) async {
    store.egressMutex = on;
    // 开关状态一变就把上一轮的冷却/重试计数清空：否则重新打开开关时
    // 还背着旧的冷却与去重状态，撞 IP 的端口会卡在「开关开着但不处理」。
    _mutexSwitchCount.clear();
    _mutexCooldown.clear();
    if (!on) {
      // 关掉就把互斥造成的红字清掉，不再干预任何端口
      for (final inst in [buildSingleInstance(), ...scaleInstances]) {
        final rt = runtimeOf(inst.id);
        // 互斥红字的实际前缀是「出口IP互斥」（不带空格），以前只比带空格的，
        // 关掉开关时红字根本清不掉
        if (_isMutexError(rt.pool.error)) {
          rt.pool.error = '';
        }
      }
    }
    await store.save();
    notifyListeners();
    if (on) unawaited(enforceEgressMutex(reason: '打开开关'));
  }

  /// 节点列表「隐藏超时节点」开关：落盘，切页/重启不会自己弹回去
  Future<void> setHideTimeoutNodes(bool on) async {
    store.hideTimeoutNodes = on;
    await store.save();
    notifyListeners();
  }

  /// 第一个端口卡片收起/展开：落盘，重启保持
  Future<void> toggleFirstPortCollapsed() async {
    store.firstPortCollapsed = !store.firstPortCollapsed;
    await store.save();
    notifyListeners();
  }

  /// 总览页「全局流量」卡折叠／展开（落盘，切页重启都保持）。
  Future<void> toggleTrafficCollapsed() async {
    store.trafficCollapsed = !store.trafficCollapsed;
    await store.save();
    notifyListeners();
  }

  /// 「复制链接」用哪个协议（socks5h / socks5 / http / https），落盘。
  Future<void> setLinkScheme(String scheme) async {
    if (store.linkScheme == scheme) return;
    store.linkScheme = scheme;
    await store.save();
    notifyListeners();
  }

  final Set<String> _mutexBusy = {};
  final Map<String, int> _mutexSwitchCount = {};
  final Map<String, int> _mutexCooldown = {};

  /// 本进程内见过的「节点名 → 最近一次实测出口 IP」。
  /// 同一机场常见多个节点名落到同一个出口 IP；互斥换节点时用这份缓存提前避开，
  /// 不用每轮都试到同一个 IP 再退回。
  final Map<String, String> _nodeExitIp = {};
  int _runTickAt = 0;
  bool _runSaving = false;

  bool _isMutexError(String msg) =>
      msg.startsWith('出口IP互斥') || msg.startsWith('出口 IP 互斥');

  /// 其它运行端口正占用的出口 IP（互斥开启时才参与自动选优避让）
  Set<String> _mutexOccupiedIps({String? exceptId}) {
    final set = <String>{};
    if (!store.egressMutex) return set;
    for (final inst in scaleInstances) {
      if (inst.id == exceptId) continue;
      final rt = runtimeOf(inst.id);
      if (!rt.running) continue;
      final ip = rt.metrics.exitIp.trim();
      if (ip.isNotEmpty) set.add(ip);
    }
    return set;
  }

  /// 其它运行端口正在用的节点名（互斥开启时自动选优不挑这些节点）
  Set<String> _mutexOccupiedNodes({String? exceptId}) {
    final set = <String>{};
    if (!store.egressMutex) return set;
    for (final inst in scaleInstances) {
      if (inst.id == exceptId) continue;
      final rt = runtimeOf(inst.id);
      if (!rt.running) continue;
      final node = rt.metrics.node.isNotEmpty ? rt.metrics.node : rt.pool.node;
      if (node.isNotEmpty) set.add(node);
    }
    return set;
  }

  /// 已知会落到「被占用出口 IP」的候选节点名（节点名不同但出口 IP 相同的情况）
  Set<String> _mutexCollidingNodes(
    Set<String> occupiedIps, {
    String? exceptId,
  }) {
    final set = <String>{..._mutexOccupiedNodes(exceptId: exceptId)};
    if (occupiedIps.isEmpty) return set;
    _nodeExitIp.forEach((node, ip) {
      if (occupiedIps.contains(ip)) set.add(node);
    });
    return set;
  }

  /// 当前候选出口是否与其它运行端口冲突（互斥开关打开时才判）
  bool _mutexExitCollides(String id, String ip) {
    if (!store.egressMutex) return false;
    final target = ip.trim();
    if (target.isEmpty) return false;
    return _mutexOccupiedIps(exceptId: id).contains(target);
  }

  /// 把上次采样以来「正在运行」的端口时间累加进 store.runTotalMs。
  /// 只统计本次启动：停口、内核退出或重开应用都会归零（用户 2027-01-02 要求）。
  /// 时钟回拨/休眠跳变时最多只补 5 秒，避免一觉醒来多出几十小时。
  bool _accrueRunTime() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final prev = _runTickAt;
    _runTickAt = now;
    if (prev <= 0) return false;
    final delta = (now - prev).clamp(0, 5000);
    if (delta <= 0) return false;
    var changed = false;
    for (final inst in scaleInstances) {
      if (!runtimeOf(inst.id).running) continue;
      store.runTotalMs[inst.id] = (store.runTotalMs[inst.id] ?? 0) + delta;
      changed = true;
    }
    return changed;
  }

  /// 端口档案本次启动的累计运行时长（毫秒；停口/重启/重开应用重置）
  int runTotalMsOf(String id) => store.runTotalMs[id] ?? 0;

  Future<void> _saveRunTotals() async {
    if (_runSaving) return;
    _runSaving = true;
    try {
      await store.save();
    } catch (_) {
      // 累计时长落盘失败不打断端口运行，下个周期再落
    } finally {
      _runSaving = false;
    }
  }

  /// 出口 IP 互斥时的让步位次：越小越先让步。
  /// 全量（兼容口 7897）排最后 → 位次 -1；其余按端口升序，端口越大越优先保住。
  int _mutexRank(Instance inst) => inst.port == kCompatPort ? -1 : inst.port;

  /// 出口 IP 互斥：把每个运行端口的真实出口 IP 放一起比，
  /// 撞了就让「没手动锁定」的那口在同地区池里换下一个节点，换完再实测，直到不重复。
  /// 防抖：每口最多换 3 次、每次至少隔 20 秒；找不到不重复的出口就明确报错、绝不放行。
  /// 出口 IP 互斥：把每个运行端口的真实出口 IP 放一起比，
  /// 撞了就让「没手动锁定」的那口在同地区池里换下一个节点，换完再实测，直到不重复。
  /// 防抖：每口最多换 3 次、每次至少隔 20 秒；找不到不重复的出口就明确报错、绝不放行。
  Future<void> enforceEgressMutex({String reason = ''}) async {
    if (!store.egressMutex) return;
    if (!_mutexBusy.add('global')) return;
    try {
      // 只用 scaleInstances 一份：单端口模式下它本身就是「单端口」，
      // 以前这里又额外 push 一次 buildSingleInstance()，同一个口被算成两个端口，
      // 于是「自己跟自己撞出口 IP」，日志出现 `ports=单端口,单端口`。
      final ports = <Instance>[];
      for (final inst in scaleInstances) {
        // 「原规则」口（订阅整包）出口由订阅策略组决定，我们换节点改不动它，
        // 但仍要算进「占用者」里：以前这里直接 continue 把它排除，结果
        // 全量 7897 与香港1 同为 18.163.176.48 时互斥完全不管（用户 2026-12-30
        // 07:24 红框）。它只能做「被提示方」——撞了给它自己挂红字，绝不踢
        // 旁边自建的口（真机 22:44 教训：让它当占用者会把香港1/香港2 连换三轮）。
        if (runtimeOf(inst.id).running) ports.add(inst);
      }
      bool isOriginal(Instance i) => i.usesOriginalRules && i.id != kSingleId;
      final byIp = <String, List<Instance>>{};
      for (final inst in ports) {
        final ip = runtimeOf(inst.id).metrics.exitIp.trim();
        if (ip.isEmpty) continue;
        byIp.putIfAbsent(ip, () => <Instance>[]).add(inst);
      }
      var touched = false;
      // 原规则口：只标红提示（换不动节点），每次 tick 都对齐，不刷日志
      for (final inst in ports) {
        if (!isOriginal(inst)) continue;
        final rt = runtimeOf(inst.id);
        final ip = rt.metrics.exitIp.trim();
        final others = ip.isEmpty
            ? <Instance>[]
            : (byIp[ip] ?? const <Instance>[])
                  .where((i) => i.id != inst.id)
                  .toList();
        if (others.isEmpty) {
          if (_isMutexError(rt.pool.error)) {
            rt.pool.error = '';
            touched = true;
          }
          continue;
        }
        final msg =
            '出口IP互斥：本口按订阅规则走、出口不固定，没法保证与「${others.first.name}」不同（都撞 $ip），请改成固定出口或关掉开关';
        if (rt.pool.error != msg) {
          rt.pool.error = msg;
          touched = true;
          _egressLog(
            'mutex 原规则口撞 IP：${inst.name} ip=$ip 占用=${others.first.name}',
          );
        }
      }
      // 真正参与「换节点裁决」的只有固定出口口
      final fixedByIp = <String, List<Instance>>{};
      for (final inst in ports) {
        if (isOriginal(inst)) continue;
        final ip = runtimeOf(inst.id).metrics.exitIp.trim();
        if (ip.isEmpty) continue;
        fixedByIp.putIfAbsent(ip, () => <Instance>[]).add(inst);
      }
      // 冲突已消失的固定口：清掉上次互斥留下的红字并重置重试计数，
      // 免得「已经分开了还挂着红字」，也免得下一次撞车被旧计数拖住。
      for (final inst in ports) {
        if (isOriginal(inst)) continue;
        final rt = runtimeOf(inst.id);
        final ip = rt.metrics.exitIp.trim();
        final group = ip.isEmpty ? null : fixedByIp[ip];
        if (group == null || group.length < 2) {
          _mutexSwitchCount.remove(inst.id);
          _mutexCooldown.remove(inst.id);
          if (_isMutexError(rt.pool.error)) {
            rt.pool.error = '';
            touched = true;
          }
        }
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final entry in fixedByIp.entries) {
        if (entry.value.length < 2) continue;
        final group = entry.value;
        final locked = group.where((i) => prefsOf(i.id).isManual).toList();
        if (locked.length >= 2) {
          // 两个都是手动锁定的：不擅自解锁，标红交给用户处理
          final msg =
              '出口IP互斥冲突：${entry.key} 同时被 ${group.map((i) => i.name).join('、')} 手动锁定使用，请手动改一个';
          var changed = false;
          for (final inst in group) {
            final rt = runtimeOf(inst.id);
            if (rt.pool.error != msg) {
              rt.pool.error = msg;
              changed = true;
            }
          }
          if (changed) {
            _egressLog(
              'mutex 双锁定冲突：ip=${entry.key} ports=${group.map((i) => i.name).join(',')}',
            );
            touched = true;
          }
          continue;
        }
        // 让步顺序（用户 2026-12-29 05:4x 定版）：全量（第一个端口 7897）优先级最低，
        // 自建端口越靠后越优先保住 —— 撞 IP 时先让全量换节点/停，别把后面自建的口踢掉。
        // 手动锁定的不参与让步。
        final free = group.where((i) => !prefsOf(i.id).isManual).toList()
          ..sort((a, b) => _mutexRank(a).compareTo(_mutexRank(b)));
        if (free.isEmpty) continue;
        final victim = free.first;
        final occupant = group
            .where((i) => i.id != victim.id)
            .reduce((a, b) => _mutexRank(a) >= _mutexRank(b) ? a : b);
        final rt = runtimeOf(victim.id);
        if (victim.usesOriginalRules || victim.id == kSingleId) {
          final msg =
              '出口IP互斥：本口按订阅规则走、出口不固定，没法保证与「${occupant.name}」不同（都撞 ${entry.key}），请改成固定出口或关掉开关';
          if (rt.pool.error != msg) {
            rt.pool.error = msg;
            _egressLog(
              'mutex 原规则口撞 IP：${victim.name} ip=${entry.key} 占用=${occupant.name}',
            );
            touched = true;
          }
          continue;
        }
        var tries = _mutexSwitchCount[victim.id] ?? 0;
        var cool = _mutexCooldown[victim.id] ?? 0;
        if (tries >= 3) {
          // 用户 2026-12-29 22:06：撞 IP 也不许直接把端口停掉——保持最后一个节点继续跑，
          // 标红说明冲突，等下一次测延迟/冷却到点再重新试换节点。
          final msg =
              '出口IP互斥：同地区池换过 $tries 个节点都跟「${occupant.name}」撞 IP，'
              '保持当前节点，等下次测延迟再试';
          if (rt.pool.error != msg) {
            rt.pool.error = msg;
            _egressLog(
              'mutex 放弃换节点（保持运行）：${victim.name} ip=${entry.key} 占用=${occupant.name} tries=$tries',
            );
            touched = true;
            _mutexCooldown[victim.id] = now + 300000;
            continue;
          }
          if (now < cool) continue;
          // 5 分钟冷却到点：重新给 3 次换节点机会，不再被旧冲突指纹卡死
          _mutexSwitchCount[victim.id] = 0;
          _mutexCooldown.remove(victim.id);
          tries = 0;
          cool = 0;
        }
        if (now < cool) {
          // 冷却期也不能把红字清掉：撞 IP 期间界面必须一直看得到冲突
          final msg = '出口IP互斥：正在换节点避开「${occupant.name}」的 ${entry.key}，稍后重试';
          if (rt.pool.error != msg) {
            rt.pool.error = msg;
            touched = true;
          }
          continue;
        }
        final current = rt.metrics.node.isNotEmpty
            ? rt.metrics.node
            : rt.pool.node;
        final occupiedNodes = _mutexOccupiedNodes(exceptId: victim.id);
        final occupiedIps = _mutexOccupiedIps(exceptId: victim.id);
        final collidingNodes = _mutexCollidingNodes(
          occupiedIps,
          exceptId: victim.id,
        );
        final cands = poolCandidates(victim)
            .where((node) => node.name != current)
            .where((node) => !occupiedNodes.contains(node.name))
            .where((node) => !collidingNodes.contains(node.name))
            .toList();
        if (cands.isEmpty) {
          // 同上：池里没别的节点可换时也保持运行，不擅自停口
          final msg =
              '出口IP互斥：同地区池里没有别的节点可避开「${occupant.name}」的 ${entry.key}，'
              '保持当前节点';
          if (rt.pool.error != msg) {
            rt.pool.error = msg;
            _egressLog(
              'mutex 无候选（保持运行）：${victim.name} region=${victim.pickValue} ip=${entry.key}',
            );
            touched = true;
          }
          continue;
        }
        final next = cands[tries % cands.length];
        _mutexSwitchCount[victim.id] = tries + 1;
        _mutexCooldown[victim.id] = now + 20000;
        rt.pool.error = '';
        _egressLog(
          'mutex 自动换出口（$reason）：${victim.name} 原 IP=${entry.key} 被「${occupant.name}」占用 → 换节点「${next.name}」',
        );
        touched = true;
        unawaited(() async {
          try {
            // 只换内核组里的当前节点，**不改端口的「选择方式」**：以前这里调
            // setInstancePick(victim.id, 'node', …) 把 pickKind 写死成单节点并落盘，
            // 用户明明选的是地区池，撞一次出口 IP 就被改成单节点、改回地区池下次又写回去
            // （2026-12-29 反馈，11 个口里 17892/17894 都是这么被写坏的）。
            // 互斥的语义是「同一个地区池里换下一个节点」，不是替用户改选择方式。
            await selectNode(victim.id, 'PROXY', next.name, lockManual: false);
            await checkIp(victim.id, silent: true, fast: true);
            final ip = runtimeOf(victim.id).metrics.exitIp;
            _egressLog(
              'mutex 换完实测：${victim.name} 新节点=${next.name} 新 IP=${ip.isEmpty ? '未测出' : ip}',
            );
          } catch (err) {
            _egressLog('mutex 换出口失败：${_errText(err)}');
          }
        }());
      }
      if (touched) notifyListeners();
    } finally {
      _mutexBusy.remove('global');
    }
  }
  // ------------------------------------------------------------ 批量重测端口

  /// 批量重测：逐口状态（用户 2026-12-28 追加需求）
  final Map<String, PortRetestState> portRetest = {};
  bool portRetestRunning = false;
  int portRetestDone = 0;
  int portRetestTotal = 0;
  bool _portRetestCancel = false;

  /// 取消进行中的批量重测：正在测的那一口测完就停，已测结果保留，
  /// 还没测的恢复原状态（不写假结果、不动节点）
  void cancelPortRetest() {
    if (!portRetestRunning) return;
    _portRetestCancel = true;
    _egressLog('批量重测：收到取消，正在测的这一口测完就停');
    notifyListeners();
  }

  /// 一键重测全部已启用端口（正在运行的）。
  /// 逐口经**本端口**实测出口 IP / 连通性 / 耗时，不用界面「运行中」冒充真出网；
  /// 限并发防打爆；手动锁定的口先测先占位，绝不被顶走；互斥开关开着时撞 IP 按
  /// 「换同池节点再测」处理，换不到就明确报错，绝不偷偷直连。
  Future<void> retestAllPorts({int concurrency = 3}) async {
    if (portRetestRunning) return;
    final all = scaleInstances;
    final targets = all.where((i) => runtimeOf(i.id).running).toList();
    portRetest.clear();
    for (final inst in all) {
      final running = runtimeOf(inst.id).running;
      portRetest[inst.id] = PortRetestState(
        status: running ? 'queued' : 'skipped',
        error: running ? '' : '未启动，不在批量重测范围',
      );
    }
    portRetestDone = 0;
    portRetestTotal = targets.length;
    if (targets.isEmpty) {
      notifyListeners();
      _egressLog('批量重测：没有正在运行的端口，什么都没测');
      return;
    }
    portRetestRunning = true;
    _portRetestCancel = false;
    notifyListeners();
    _egressLog(
      '批量重测开始：$portRetestTotal 个已启用端口，并发 $concurrency，'
      '互斥开关=${store.egressMutex ? '开' : '关'}',
    );
    // ip → 端口：手动锁定的口先测、先占位（它的出口不被别人顶走）
    final used = <String, Instance>{};
    final locked = targets.where((i) => prefsOf(i.id).isManual).toList();
    final free = targets.where((i) => !prefsOf(i.id).isManual).toList();
    for (final inst in locked) {
      if (_portRetestCancel) break;
      await _retestOnePort(inst, used);
    }
    if (!_portRetestCancel) {
      var next = 0;
      Future<void> worker() async {
        while (true) {
          if (_portRetestCancel) return;
          final i = next++;
          if (i >= free.length) return;
          await _retestOnePort(free[i], used);
        }
      }

      await Future.wait(
        List.generate(concurrency.clamp(1, 4).toInt(), (_) => worker()),
      );
    }
    if (_portRetestCancel) {
      for (final st in portRetest.values) {
        if (st.status == 'queued') {
          st
            ..status = 'idle'
            ..error = '已取消（未测，保持原状态）';
        }
      }
    }
    portRetestRunning = false;
    final ok = portRetest.values.where((s) => s.status == 'ok').length;
    final fail = portRetest.values.where((s) => s.status == 'fail').length;
    _egressLog(
      _portRetestCancel
          ? '批量重测已取消：已测 $portRetestDone/$portRetestTotal（通 $ok，失败 $fail），未测端口恢复原状态'
          : '批量重测完成：$portRetestDone/$portRetestTotal（通 $ok，失败 $fail）',
    );
    notifyListeners();
  }

  /// 单个端口：经本端口实测，撞 IP 时按互斥口径换节点重测，最多 3 次。
  Future<void> _retestOnePort(Instance inst, Map<String, Instance> used) async {
    final st = portRetest.putIfAbsent(
      inst.id,
      () => PortRetestState(status: 'queued'),
    );
    final rt = runtimeOf(inst.id);
    if (!rt.running) {
      st
        ..status = 'skipped'
        ..error = '未启动，不在批量重测范围';
      notifyListeners();
      return;
    }
    st
      ..status = 'probing'
      ..error = '';
    notifyListeners();
    final locked = prefsOf(inst.id).isManual;
    final tried = <String>{};
    for (var attempt = 0; attempt < 3; attempt++) {
      String ip;
      try {
        ip = await checkIp(inst.id, silent: true);
      } catch (err) {
        ip = '';
        _egressLog('批量重测：${inst.name} 出口检测异常：${_errText(err)}');
      }
      st
        ..node = rt.metrics.node.isNotEmpty ? rt.metrics.node : rt.pool.node
        ..ip = ip
        ..place =
            '${rt.metrics.exitCountry}${rt.metrics.exitCountryCode.isEmpty ? '' : ' ${rt.metrics.exitCountryCode}'}'
                .trim()
        ..ms = rt.metrics.latencyMs;
      if (ip.isEmpty) {
        st
          ..status = 'fail'
          ..error = rt.metrics.exitIpError.isEmpty
              ? '经本端口没取到出口 IP（实测不通），已拒绝直连'
              : '${rt.metrics.exitIpError}（实测不通，拒绝直连）';
        rt.pool.error = st.error;
        portRetestDone++;
        _egressLog('批量重测：${inst.name} 失败：${st.error}');
        notifyListeners();
        return;
      }
      final owner = used[ip];
      if (owner == null) {
        used[ip] = inst;
        rt.pool.error = '';
        st
          ..status = 'ok'
          ..error = '';
        portRetestDone++;
        _egressLog(
          '批量重测：${inst.name} 出口 $ip（${st.place.isEmpty ? '归属未知' : st.place}）'
          '${st.ms}ms 经本端口通 · 节点「${st.node.isEmpty ? '—' : st.node}」',
        );
        notifyListeners();
        return;
      }
      if (!store.egressMutex) {
        st
          ..status = 'ok'
          ..error = '与「${owner.name}」同出口 IP（互斥未开，照实记录）';
        portRetestDone++;
        _egressLog('批量重测：${inst.name} 出口 $ip 与「${owner.name}」重复（互斥未开，照实记录）');
        notifyListeners();
        return;
      }
      if (locked) {
        st
          ..status = 'fail'
          ..error = '出口IP互斥：与「${owner.name}」撞 $ip，本口手动锁定、不自动换节点，请手动改一个';
        rt.pool.error = st.error;
        portRetestDone++;
        _egressLog('批量重测：${inst.name} 撞 IP 且手动锁定，明确报错、不换节点');
        notifyListeners();
        return;
      }
      final cands = poolCandidates(inst)
          .where((n) => !tried.contains(n.name) && n.name != st.node)
          .toList();
      if (cands.isEmpty) {
        st
          ..status = 'fail'
          ..error = '出口IP互斥：与「${owner.name}」撞 $ip，同池没有可换的节点，明确报错（不直连）';
        rt.pool.error = st.error;
        portRetestDone++;
        _egressLog('批量重测：${inst.name} 撞 IP 且没有候选可换，明确报错');
        notifyListeners();
        return;
      }
      final pick = cands[attempt % cands.length];
      tried.add(pick.name);
      _egressLog(
        '批量重测：${inst.name} 出口 $ip 与「${owner.name}」撞了，按互斥口径换节点「${pick.name}」再测',
      );
      if (!await _retestSwitchNode(inst, pick.name)) {
        st
          ..status = 'fail'
          ..error = '出口IP互斥：撞 $ip 后换节点失败（拿不到可切换的组），明确报错';
        rt.pool.error = st.error;
        portRetestDone++;
        notifyListeners();
        return;
      }
    }
    st
      ..status = 'fail'
      ..error = '出口IP互斥：换过 ${tried.length} 个节点仍撞出口 IP（${st.ip}），明确报错（不直连）';
    rt.pool.error = st.error;
    portRetestDone++;
    _egressLog('批量重测：${inst.name} 换过 ${tried.length} 个节点仍撞 IP，明确报错');
    notifyListeners();
  }

  /// 批量重测里换节点：只写内核组，**不写手动锁**（不是用户手动选的，不能把口锁死）
  Future<bool> _retestSwitchNode(Instance inst, String node) async {
    final rt = runtimeOf(inst.id);
    String group;
    try {
      group = await primaryGroupOf(inst.id);
    } catch (err) {
      _egressLog('批量重测：${inst.name} 找不到可切换的组：${_errText(err)}');
      return false;
    }
    try {
      await KernelApi.request(
        inst,
        '/proxies/${Uri.encodeComponent(group)}',
        method: 'PUT',
        body: {'name': node},
        timeoutMs: 6000,
      );
    } catch (err) {
      _egressLog('批量重测：${inst.name} 换到「$node」失败：${_errText(err)}');
      return false;
    }
    rt.pool
      ..node = node
      ..region = regionOf(node)
      ..error = '';
    await _pollProxies(inst);
    _egressAt.remove(inst.id);
    return true;
  }

  Future<void> setInstancePick(String id, String kind, String value) async {
    final inst = store.find(id);
    if (inst == null) return;
    inst
      ..pickKind = kind
      ..pickValue = value
      ..updatedAt = DateTime.now().millisecondsSinceEpoch;
    await store.save();
    notifyListeners();
    if (runtimeOf(id).running) {
      await restartInstance(id);
    }
  }

  /// 订阅自动更新间隔：单条订阅自己的设置（0=关），以及全局默认
  Future<void> setProfileAutoUpdate(String id, int minutes) async {
    for (final profile in store.profiles) {
      if (profile.id == id) {
        profile.autoUpdateMin = minutes.clamp(0, 24 * 60);
      }
    }
    await store.save();
    notifyListeners();
  }

  Future<void> setSubUpdateInterval(int minutes) async {
    store.subUpdateMin = minutes.clamp(0, 24 * 60);
    await store.save();
    notifyListeners();
  }

  /// 出口 IP / 订阅来源打码（只影响界面显示，不改任何探测与数据）
  Future<void> setMaskExitIp(bool on) async {
    store.maskExitIp = on;
    gMaskExitIp = on;
    await store.save();
    notifyListeners();
  }

  /// 关窗口时最小化到托盘
  Future<void> setMinimizeToTray(bool on) async {
    store.minimizeToTray = on;
    await store.save();
    // 原生侧据此决定 WM_CLOSE 是隐藏还是退出
    await DesktopShell.setCloseToTray(on);
    notifyListeners();
  }

  /// 保存地区池的全局参数（健康检查间隔 / 延迟阈值 / 切换冷却 / 订阅优先级）
  ///
  /// [rebuild] 为 false 时只落盘、不重建池：设置页顶部的「保存设置」用它，
  /// 这样改完参数点整个页面的保存也能存住，不用非得再点一次「保存并重建池」。
  /// 池子内容本身没变，健康检查心跳每轮都读 `store.poolInterval`，下一轮就按新值走。
  Future<void> savePoolSettings({
    int? interval,
    int? threshold,
    int? cooldown,
    List<String>? order,
    bool rebuild = true,
  }) async {
    if (interval != null) store.poolInterval = interval.clamp(10, 3600);
    if (threshold != null) store.poolThreshold = threshold.clamp(100, 20000);
    if (cooldown != null) store.poolCooldown = cooldown.clamp(0, 3600);
    if (order != null) {
      // 先把新顺序抄一份再清空：调用方可能直接传 store.poolOrder 自己
      // （设置页「保存并重建池」就是这样），原地 clear 会把源列表一起清空，
      // 结果 poolOrder 变空、界面退回订阅自然顺序 = 用户看到的「排序又回原样」。
      final next = <String>[
        for (final id in order)
          if (id.trim().isNotEmpty) id.trim(),
      ];
      store.poolOrder
        ..clear()
        ..addAll(next);
    }
    await store.save();
    if (rebuild) await refreshPool();
    notifyListeners();
  }

  /// 软件规则（进程名 → 端口档案）。PAC 不生效，只做记录 + 复制端口指引
  Future<void> saveSoftwareRules(List<SoftwareRule> rules) async {
    final cleaned = <SoftwareRule>[];
    final seen = <String>{};
    for (final rule in rules) {
      final process = rule.process.trim();
      if (process.isEmpty) continue;
      if (!seen.add(process.toLowerCase())) continue;
      cleaned.add(
        SoftwareRule(
          process: process,
          instanceId: rule.instanceId,
          enabled: rule.enabled,
        ),
      );
    }
    store.softwareRules
      ..clear()
      ..addAll(cleaned);
    await store.save();
    notifyListeners();
  }

  void _checkSubscription(String value) {
    if (value.startsWith('http://') || value.startsWith('https://')) return;
    if (RegExp(r'^[a-zA-Z]+://').hasMatch(value)) {
      throw StateError('只支持 http/https 链接或本机文件路径');
    }
    if (!File(_resolveSubPath(value)).existsSync()) {
      throw StateError('找不到订阅文件：$value');
    }
  }

  String _resolveSubPath(String value) {
    if (p.isAbsolute(value)) return value;
    final primary = p.join(store.dataDir, value);
    if (File(primary).existsSync()) return primary;
    final fallback = p.join(Directory.current.path, value);
    if (File(fallback).existsSync()) return fallback;
    return primary;
  }

  /// 拖动排序 = 按新顺序重排端口号（用户 2026-12-29 定版）。
  ///
  /// 规则：
  /// - 第一个端口（兼容口 7897 那张卡）永远置顶、不可移动：传进来的顺序里
  ///   就算把它挪走，也会被拉回第一位——它删不得也挪不得，否则本机探测工具扫不到；
  /// - 第一位固定 [kCompatPort]（7897）；7897 被别的程序占着就保持它原来的口；
  /// - 其余从 [kMultiPortStart]（17890）起依次取口，跳过控制端口与外部占用；
  /// - 端口改了的实例：正在跑的会被停掉——换号必须重启才真正生效，
  ///   不许出现「界面写着新端口、内核还在旧端口」这种骗人的状态。
  /// 返回一句给用户看的结果说明。
  Future<String> reorderInstances(List<String> orderedIds) async {
    final byId = {for (final inst in store.instances) inst.id: inst};
    if (orderedIds.length != store.instances.length ||
        orderedIds.toSet().length != orderedIds.length ||
        orderedIds.any((id) => !byId.containsKey(id))) {
      throw StateError('排序列表和实例表对不上，这次没有改动');
    }
    // 第一位锁死：置顶那张卡不许被其它卡挤下去
    final pinnedId = store.orderedInstances.first.id;
    orderedIds = [
      pinnedId,
      for (final id in orderedIds)
        if (id != pinnedId) id,
    ];

    final ctrlPorts = {for (final inst in store.instances) inst.ctrlPort};
    final dataPorts = {for (final inst in store.instances) inst.port};

    Future<bool> freeExternally(int port) async {
      ServerSocket? probe;
      try {
        probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
        return true;
      } on SocketException {
        return false;
      } finally {
        try {
          await probe?.close();
        } catch (_) {}
      }
    }

    final targets = <String, int>{};
    final used = <int>{};
    var cursor = kMultiPortStart;
    for (var idx = 0; idx < orderedIds.length; idx++) {
      final inst = byId[orderedIds[idx]]!;
      if (idx == 0) {
        // 兼容口：本来就在 7897，或者 7897 现在空着 → 用 7897；否则保持原口
        final ok =
            inst.port == kCompatPort || await freeExternally(kCompatPort);
        targets[inst.id] = ok ? kCompatPort : inst.port;
        used.add(targets[inst.id]!);
        continue;
      }
      // 从 17890 往上找：跳过控制端口、本次已分配的口；
      // 数据端口被别的实例占着没关系（那台也会一起重排），外部真占用才跳过
      for (var i = 0; i < 400; i++) {
        final port = cursor;
        cursor += 1;
        if (port > 65535) break;
        if (ctrlPorts.contains(port) || used.contains(port)) continue;
        if (dataPorts.contains(port) || await freeExternally(port)) {
          targets[inst.id] = port;
          used.add(port);
          break;
        }
      }
      targets[inst.id] ??= inst.port;
      used.add(targets[inst.id]!);
    }

    final changed = [
      for (final inst in store.instances)
        if (targets[inst.id] != inst.port) inst,
    ];
    if (changed.isEmpty) return '顺序没变，端口号也没动';

    // 先停：正在跑的内核攥着旧端口，不停就换不了
    for (final inst in changed) {
      if (runtimeOf(inst.id).running) await stopInstance(inst.id);
    }
    for (final inst in changed) {
      _egressLog('端口重排：${inst.name} ${inst.port} → ${targets[inst.id]}');
      inst.port = targets[inst.id]!;
    }
    // 端口挪了，控制口要跟着挪（控制口 = 端口 + 1000），不然又是「对不上」。
    // 正在跑的不动：内核还认着旧控制口，等它停了下次启动再对齐。
    final reserved = <int>{for (final inst in store.instances) inst.port};
    for (final inst in store.instances) {
      if (runtimeOf(inst.id).running) reserved.add(inst.ctrlPort);
    }
    for (final inst in [
      ...store.instances,
    ]..sort((a, b) => a.port.compareTo(b.port))) {
      if (runtimeOf(inst.id).running) continue;
      var cand = inst.port + 1000;
      if (cand > 65535) cand = inst.port - 1000;
      for (var i = 0; i < 400 && reserved.contains(cand); i++) {
        cand += 1;
        if (cand > 65535) cand = inst.port - 1000 + i + 1;
      }
      reserved.add(cand);
      inst.ctrlPort = cand;
    }
    await store.save();
    notifyListeners();
    final list = [
      for (var i = 0; i < orderedIds.length; i++)
        '${byId[orderedIds[i]]!.name}=${targets[orderedIds[i]]}',
    ].join('、');
    return '端口号已按新顺序重排：$list（换过号的实例已停止，要重新启动）';
  }

  Future<void> removeInstance(String id) async {
    // 第一个端口是兼容口（7897），删了就没有能被本机代理探测工具扫到的口，
    // 这里做最后一道拦截：界面灰掉只是提示，真删还得过服务层。
    // 判定用显示顺序（按端口排序）的第一个，instances 本身是插入顺序。
    final first = store.orderedInstances.isNotEmpty
        ? store.orderedInstances.first
        : null;
    if (first != null && first.id == id) {
      throw StateError('第一个端口是兼容口 ${first.port}，不能删除');
    }
    await stopInstance(id);
    store.instances.removeWhere((item) => item.id == id);
    runtimes.remove(id);
    await store.save();
    try {
      Directory(p.join(store.instancesDir, id)).deleteSync(recursive: true);
    } catch (_) {}
    notifyListeners();
  }

  // ------------------------------------------------------------ 启停

  Future<bool> _isPortFree(int port) async {
    try {
      final socket = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        port,
      );
      await socket.close();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 「这个口被占了」的统一说法：谁被占 + 推荐一个真空闲的口。
  /// 用户 2026-12-27 明确要求：启动前就说清，不许只吐「启动失败」。
  Future<String> _occupiedHint(int port, {bool control = false}) async {
    final free = await store.suggestFreePort(from: port + 1);
    return control
        ? L.f('控制端口 {0} 已被其它程序占用（也可能是你自己上一轮留下的内核），建议改用 {1}', [port, free])
        : L.f('端口 {0} 已被其它程序占用（也可能是你自己上一轮留下的内核），建议改用 {1}', [port, free]);
  }

  /// 上一版被强杀（任务管理器结束进程、崩溃、或部署时 Stop-Process）时，它拉起来的内核
  /// 不会跟着退，下次启动就变成「实例显示已停止、端口却被自己上一轮的内核占着」，
  /// 用户点启动只会看到「端口已被其它程序占用」，而占用者其实是自己的残留。
  /// 这里在还没有任何内核时先清干净；只认命令行里带本工具 data\instances 子目录的 mihomo，
  /// 不按进程名乱杀（不会碰到 Clash Verge 的 verge-mihomo）。
  /// Windows PowerShell 的绝对路径。
  ///
  /// release 版进程的 PATH 里常常没有 System32\WindowsPowerShell，直接
  /// `Process.run('powershell')` 会抛「找不到命令」再被 catch 吞掉，孤儿内核就永远
  /// 清不掉（真机 2026-12-29：升级到 0.5.12 后 17890 一直被上一轮内核占着，
  /// 新端口只能从 17898 起排）。
  String get _psExePath {
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final abs = '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
    return File(abs).existsSync() ? abs : 'powershell';
  }

  Future<int> _reapOrphanKernels() async {
    if (!Platform.isWindows) return 0;
    const script = r'''
$killed = 0
Get-CimInstance Win32_Process -Filter "Name='mihomo.exe'" -ErrorAction SilentlyContinue | ForEach-Object {
  # 认本工具的两个数据目录名：新名 egress-nest，以及改名前的旧名（迁移期可能还有残留）
  if ($_.CommandLine -like '*egress-nest\data\instances\*' -or $_.CommandLine -like '*mihomo-port-hub\data\instances\*') {
    try { Stop-Process -Id $_.ProcessId -Force -ErrorAction Stop; $killed++ } catch {}
  }
}
$killed
''';
    try {
      final out = await Process.run(_psExePath, [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        script,
      ]).timeout(const Duration(seconds: 20));
      return int.tryParse('${out.stdout}'.trim()) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// 端口被占时判断占用者是不是「本实例上一轮留下的内核」：是就回收再启动，
  /// 不是（真被别的软件占着）就返回 false，让上层如实报占用，不硬抢。
  Future<bool> _reapOrphanOnPort(int port, String instId) async {
    if (!Platform.isWindows) return false;
    final script =
        '''
\$c = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not \$c) { 'FREE'; exit }
\$p = Get-CimInstance Win32_Process -Filter "ProcessId=\$(\$c.OwningProcess)" -ErrorAction SilentlyContinue
if (-not \$p) { 'OTHER'; exit }
if (\$p.CommandLine -like '*instances*$instId*') {
  try { Stop-Process -Id \$p.ProcessId -Force -ErrorAction Stop; 'KILLED' } catch { 'OTHER' }
} else { 'OTHER' }
''';
    try {
      final out = await Process.run(_psExePath, [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        script,
      ]).timeout(const Duration(seconds: 20));
      final tag = '${out.stdout}'.trim();
      if (tag != 'KILLED' && tag != 'FREE') return false;
      // 回收后等系统真正释放监听，再交给上层重查
      for (var i = 0; i < 12; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        if (await _isPortFree(port)) return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> startInstance(String id) async {
    final inst = _lookup(id);
    if (inst == null) throw StateError('实例不存在');
    await _startInstance(inst);
  }

  Future<void> _startInstance(Instance inst) async {
    final id = inst.id;
    final rt = runtimeOf(id);
    if (rt.running || rt.status == InstStatus.starting) return;

    // 每次启动重新计时：停口/重启/重开应用都从 0 开始
    store.runTotalMs[id] = 0;

    // 点下按钮立刻给界面反馈：先把状态切成 starting
    rt
      ..status = InstStatus.starting
      ..error = ''
      ..startedAt = DateTime.now().millisecondsSinceEpoch;
    notifyListeners();

    try {
      final kernel = resolveKernelPath(store.kernelPath);
      if (kernel == null) {
        throw StateError(
          '没找到 mihomo 内核，请把 mihomo.exe 放进程序目录的 bin\\ 下，或在设置里指定路径',
        );
      }
      if (!await _isPortFree(inst.port)) {
        // 先看占用者是不是本实例上一轮残留的内核，是就回收；回收不了才是真占用
        await _reapOrphanOnPort(inst.port, id);
      }
      if (!await _isPortFree(inst.port)) {
        throw StateError(await _occupiedHint(inst.port));
      }
      if (!await _isPortFree(inst.ctrlPort)) {
        await _reapOrphanOnPort(inst.ctrlPort, id);
      }
      if (!await _isPortFree(inst.ctrlPort)) {
        throw StateError(await _occupiedHint(inst.ctrlPort, control: true));
      }

      // 出站网卡：档案/全局指定的网卡此刻不在线就回落自动；
      // 内核绑一块不存在的网卡会一直拨不出去，用户看到的就是「端口自己停了」。
      var net = netOptionsFor(inst);
      final wantedIface = net.egressInterface.trim();
      if (wantedIface.isNotEmpty) {
        final up = await listConnectedInterfaces();
        if (up.isNotEmpty && !up.contains(wantedIface)) {
          net = NetOptions(
            tun: net.tun,
            ipv6Mode: net.ipv6Mode,
            dnsOverride: net.dnsOverride,
            dnsServers: net.dnsServers,
          );
          _egressLog('profile= 出站网卡「」不在线（当前在线：），本次回落自动');
        }
      }

      final dir = p.join(store.instancesDir, id);
      Directory(p.join(dir, 'providers')).createSync(recursive: true);

      final processRules = store.softwareRules
          .where((rule) => rule.enabled && rule.instanceId == id)
          .map((rule) => rule.process)
          .toList();

      String configText;
      String packageIssueText = '';
      // 单端口与「原规则」口都按订阅整包生成：节点 + 订阅策略组 + 订阅规则 + 规则集 + DNS。
      // 口径（用户 2026-12-27 18:42 定版）：整包原子切换、规则跟着订阅走、
      // 用户自定义规则做前置覆盖层、各组选过的节点按订阅记忆恢复。
      final wantsPackage = inst.id == kSingleId || inst.usesOriginalRules;
      if (wantsPackage) {
        SubProfile? profile;
        if (inst.id == kSingleId) {
          final singleSource = store.singleSubscription.trim().isEmpty
              ? effectiveSingleSubscription
              : store.singleSubscription.trim();
          for (final item in store.profiles) {
            if (item.source.trim() == singleSource) profile = item;
          }
          // 用户 2026-12-27 23:41：切成吹雪云后标签还写「Kitty 整包」。
          // 根因是这里找不到匹配就回退到 ruleProfileId（上一次的 Kitty）。
          // 单端口换了订阅，就必须按新订阅算；找不到 profile 就是「没有整包」，
          // 不许拿旧订阅顶替，也不许让标签滞后。
          if (profile == null &&
              singleSource.isEmpty &&
              inst.ruleProfileId.isNotEmpty) {
            for (final item in store.profiles) {
              if (item.id == inst.ruleProfileId) profile = item;
            }
          }
        } else if (inst.ruleProfileId.isNotEmpty) {
          for (final item in store.profiles) {
            if (item.id == inst.ruleProfileId) profile = item;
          }
        } else if (inst.poolIds.isNotEmpty) {
          for (final item in store.profiles) {
            if (item.id == inst.poolIds.first) profile = item;
          }
        }
        final pkg = packageOfProfile(profile);
        final canRunPackage = pkg.ok && pkg.hasRules;
        if (canRunPackage) {
          final res = buildPackageConfig(
            inst,
            pkg,
            overrideRules: profile == null
                ? const []
                : (store.profileRules[profile.id] ?? const <String>[]),
            groupPicks: profile == null
                ? const {}
                : (store.profilePicks[profile.id] ?? const <String, String>{}),
            processRules: processRules,
            net: net,
          );
          if (!res.ok) {
            // 没有可用节点才是「不能启动」（否则就是拒绝所有连接，等于没网）
            if (res.issues.any((line) => line.contains('没有可用节点'))) {
              throw StateError('订阅里没有可用节点，已拒绝启动（绝不直连）');
            }
            // 组名/节点名对不上：必须报出来（不静默丢规则），但用修正后的配置照常启动，
            // 否则一条带 emoji 组名的订阅会让整个端口永远起不来。
            packageIssueText =
                '订阅整包有话要说：${res.issues.take(3).join('；')}'
                '${res.issues.length > 3 ? '（共 ${res.issues.length} 条）' : ''}';
          }
          configText = res.text;
          if (inst.id == kSingleId) {
            singleRuleNote =
                '规则来源：订阅整包「${profile?.name ?? ''}」· '
                '${pkg.ruleCount} 条规则 / ${pkg.groupCount} 个组'
                '${pkg.providerCount > 0 ? ' / ${pkg.providerCount} 个规则集' : ''}'
                '${pkg.hasDns ? ' / 含订阅 DNS' : ''}'
                '${(profile != null && (store.profileRules[profile.id]?.isNotEmpty ?? false)) ? ' / 前置覆盖 ${store.profileRules[profile.id]!.length} 条' : ''}'
                '${packageIssueText.isEmpty ? '' : ' · $packageIssueText'}';
          }
        } else if (inst.id == kSingleId) {
          // 单端口：订阅没有规则或没有本地副本 → 明说并回退本应用全局规则
          ProviderSpec? provider;
          final fallbackSource = profile?.source ?? store.singleSubscription;
          final local = localYamlFor(fallbackSource);
          if (local != null) {
            File(local).copySync(p.join(dir, 'providers', 'source.yaml'));
            provider = ProviderSpec.file('./providers/source.yaml');
          } else if (fallbackSource.startsWith('http')) {
            provider = ProviderSpec.http(fallbackSource);
          }
          configText = buildConfig(inst, provider, net);
          singleRuleNote = pkg.error.isNotEmpty
              ? '规则来源：订阅没有可用本地副本（${pkg.error}），已回退本应用全局规则'
              : '规则来源：订阅「${profile?.name ?? ''}」里没有 rules / 策略组，已回退本应用全局规则';
        } else {
          throw StateError(
            '「原规则」模式需要订阅整包里的策略组和规则：${pkg.error.isNotEmpty ? pkg.error : '这条订阅里没有 rules / proxy-groups'}'
            '——请换一条带规则的订阅，或把这个端口改回「固定出口」',
          );
        }
      } else if (inst.usesPool) {
        // 共享节点池模式：节点直接内联进配置，不再按端口各导一份订阅
        await _ensurePoolFresh();
        final candidates = poolCandidates(inst);
        if (candidates.isEmpty) {
          final scope = inst.pickKind == 'node'
              ? '选中的节点「${inst.pickValue}」不在池子里'
              : (inst.pickKind == 'region'
                    ? '地区池「${regionLabel(inst.pickValue)}」里没有节点'
                    : '所选订阅里没解析出节点');
          throw StateError('$scope：先去订阅页更新订阅，或换一个节点/地区');
        }
        final previous = runtimeOf(id).pool.node;
        final current = inst.pickKind == 'node'
            ? inst.pickValue
            : (candidates.any((n) => n.name == previous) ? previous : '');
        configText = buildPoolConfig(
          inst,
          candidates,
          current: current,
          processRules: processRules,
          extraProxies: poolTransitFor(candidates),
          ruleSets: RuleSetOptions(
            // 「固定出口」不跑常用规则集（出口可预测）；「自定义规则集」才跑
            domesticDirect: inst.usesCustomRules && inst.ruleDomesticDirect,
            adBlock: inst.usesCustomRules && inst.ruleAdBlock,
            streamRegion: inst.usesCustomRules ? inst.streamRegion : '',
          ),
          net: net,
        );
      } else {
        ProviderSpec? provider;
        if (!inst.directOnly) {
          final local = localYamlFor(inst.subscription);
          if (local != null) {
            // 更新过的订阅用本地副本；复制进实例目录再引用，mihomo 只允许 provider 落在自己的工作目录里
            File(local).copySync(p.join(dir, 'providers', 'source.yaml'));
            provider = ProviderSpec.file('./providers/source.yaml');
          } else if (inst.subscription.startsWith('http://') ||
              inst.subscription.startsWith('https://')) {
            provider = ProviderSpec.http(inst.subscription);
          } else {
            final source = File(_resolveSubPath(inst.subscription));
            if (!source.existsSync())
              throw StateError('订阅文件不存在：${source.path}');
            source.copySync(p.join(dir, 'providers', 'source.yaml'));
            provider = ProviderSpec.file('./providers/source.yaml');
          }
        }
        configText = buildConfig(inst, provider, net);
      }

      final configPath = p.join(dir, 'config.yaml');
      File(configPath).writeAsStringSync(configText);

      // 起内核前先自检 + 地理数据自愈（用户 2026-12-29 真机：荣耀 MagicBook 单端口起不来）。
      // 整包配置里有 `geosite: [gfw]` / GEOSITE / GEOIP，而 bin 里不带地理数据时，
      // 内核会自己联网去下，下到半截（3.7MB 的 GeoSite.dat 没有 gfw 列表）就
      // `level=fatal: Parse config error ... list gfw not found`，0.2 秒退出；
      // 界面只等到一句「内核在 15 秒内没有就绪」。现在的口径：
      //   1. 缺数据/数据不对：先用随包副本补，再走镜像下；
      //   2. 补完仍自检不过：强制换一份再试；
      //   3. 还不过：把内核原话直接抛出来，不再让用户猜。
      if (configNeedsGeodata(configText)) {
        final seed = seedGeodataDir(kernel);
        final pre = await ensureGeodata(instanceDir: dir, seedDir: seed);
        if (!pre.ok) {
          throw StateError(
            '地理数据缺失：${pre.error}'
            '（配置里用到 geosite/geoip，缺了内核必然起不来）',
          );
        }
        if (pre.note.isNotEmpty) {
          _egressLog('$id 地理数据自愈：${pre.note}（${geodataSummary(dir)}）');
        }
        var test = await KernelApi.testConfig(
          exe: kernel,
          dir: dir,
          configPath: configPath,
        );
        if (!test.ok) {
          // 自检不过：先把「看着有、其实解不开」的地理数据整个换掉再试一次
          final heal = await ensureGeodata(
            instanceDir: dir,
            seedDir: seed,
            force: true,
          );
          if (heal.ok) {
            _egressLog('$id 配置自检没过（${test.message}），已强制替换地理数据：${heal.note}');
            test = await KernelApi.testConfig(
              exe: kernel,
              dir: dir,
              configPath: configPath,
            );
          }
        }
        if (!test.ok) {
          throw StateError(
            '配置自检没过：${test.message}'
            '（内核自检日志：instances\\$id\\core-test.log；'
            '要用到的 geosite 列表：${geositeListsIn(configText).join('/')}）',
          );
        }
      }

      final pid = await spawnKernelHidden(
        exe: kernel,
        args: ['-d', dir, '-f', configPath],
        workingDir: dir,
        logPath: p.join(dir, 'core.log'),
      );
      rt.pid = pid;
      await KernelApi.waitReady(inst);
      rt.status = InstStatus.running;
      // 记下这一轮内核实际用的 TUN 开关，设置页据此比对「已生效 / 待重启」
      rt.tunAtStart = net.tun;
      // 整包模式（单端口 / 原规则口）没有 AUTO/PROXY 这套自建组，不能按池模式记账
      if (inst.usesPool && !wantsPackage) {
        rt.pool.error = '';
        _appliedPoolSig[id] = _poolSignature(inst);
        if (inst.pickKind == 'node') {
          final node = _pool.byName(inst.pickValue);
          rt.pool
            ..node = inst.pickValue
            ..source = node?.profileName ?? ''
            ..region = node?.region ?? regionOf(inst.pickValue);
        }
      }
      notifyListeners();
      if (wantsPackage) {
        // 整包模式：出口由订阅策略组/地区节点决定，只做「真出网 + 真出口」自检
        rt.pool
          ..error = ''
          ..why =
              (inst.id == kSingleId
                  ? '单端口：按订阅整包策略走，出口由订阅规则决定'
                  : '原规则口 · 出口不固定') +
              (packageIssueText.isEmpty ? '' : ' · $packageIssueText');
        unawaited(checkIp(id, silent: true, fast: true));
      } else if (inst.usesPool && inst.pickKind == 'region') {
        unawaited(poolHealthCheck(id, force: true));
      } else {
        // 启动即做一次真实出口自检：节点是跳板/死的就自动换成可用的，
        // 换不了就把原因写进 rt.pool.error（界面明确提示，不假装通）
        unawaited(ensureEgress(id, force: true));
      }
    } catch (err) {
      var message = err is StateError ? err.message : err.toString();
      // 起不来时把内核自己的 fatal/error 行贴出来：只显示「没有就绪」等于让用户盲猜
      final coreHint = _coreFatalHint(id);
      if (coreHint.isNotEmpty && !message.contains(coreHint)) {
        message = '$message：$coreHint';
      }
      killPid(rt.pid);
      rt
        ..status = InstStatus.error
        ..error = message
        ..pid = 0;
      notifyListeners();
      throw StateError(message);
    }
  }

  Future<void> stopInstance(String id) async {
    _accrueRunTime();
    store.runTotalMs[id] = 0;
    final rt = runtimeOf(id);
    final pid = rt.pid;
    // 只按自己记下来的 PID 杀，绝不按进程名（用户硬规矩）
    if (pid > 0) killPid(pid);
    rt
      ..status = InstStatus.stopped
      ..pid = 0
      ..error = ''
      ..ctrlMiss = 0;
    rt.metrics
      ..up = 0
      ..down = 0
      ..conns = 0
      ..exitChecking = false
      ..exitIp = ''
      ..exitCountry = ''
      ..exitCountryCode = ''
      ..exitIpError = ''
      ..exitNode = '';
    rt.pool
      ..error = ''
      ..switchReason = '';
    _mutexSwitchCount.remove(id);
    _mutexCooldown.remove(id);
    // 九站结果是「这个端口跑着的时候」测的：停口之后不许再算成站点不通
    // （用户 2026-12-28 01:37 第 5 条：停单口后显示 3/9、六站「不通·98ms」是误导）
    if (siteResults.isNotEmpty) siteResultsStopped = true;
    // 立即通知一次：顶栏/状态条的 4/4 必须当场归零，不能等下一秒采样
    notifyListeners();
    tick.value++;
    unawaited(_saveRunTotals());
    // 再等端口真的松开（内核退出有个几十毫秒到一两秒的尾巴）：
    // 用户看到「已停止」的同一秒里端口还在听，下一轮又会被巡检当成在跑，
    // 表现就是「全部停止后顶栏还显示 4/4」。
    final inst = id == kSingleId ? buildSingleInstance() : store.find(id);
    if (inst != null && pid > 0) {
      final deadline = DateTime.now().add(const Duration(seconds: 3));
      while (DateTime.now().isBefore(deadline)) {
        if (await _isPortFree(inst.port) && await _isPortFree(inst.ctrlPort)) {
          break;
        }
        if (isPidAlive(pid)) killPid(pid); // 同一个已核对的 PID，反复要求退出
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    }
    // 停实例后接管状态立即同步：不能等到下一次轮询（会滞后一秒以上），
    // 更不能停在「全停了但还写着已生效」。
    await syncTakeoverWithTargets();
    notifyListeners();
  }

  Future<void> restartInstance(String id) async {
    await stopInstance(id);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await startInstance(id);
  }

  Future<void> startAll() async {
    // 单端口模式下「全部启动」就是启动那一个端口。
    // 以前这里只遍历 store.instances，单口模式按 Ctrl+Alt+S / 托盘「启动全部端口」
    // 会把多实例偷偷拉起来（和单口互斥），表现成「按了没反应 / 端口乱套」。
    if (singleMode) {
      if (!singleRunning && !singleStarting) {
        await startSingle();
      }
      return;
    }
    for (final inst in store.instances) {
      if (runtimeOf(inst.id).status == InstStatus.stopped) {
        try {
          await startInstance(inst.id);
        } catch (_) {
          // 单个失败不影响其它实例
        }
      }
    }
  }

  Future<void> stopAll() async {
    if (singleMode) {
      if (singleRunning) await stopSingle();
      return;
    }
    for (final inst in store.instances) {
      await stopInstance(inst.id);
    }
  }

  /// 当前进程是不是管理员。TUN 要建虚拟网卡、改路由表，没提权时内核只会报
  /// `Start TUN listening error: configure tun interface: Access is denied.`，
  /// 网卡根本建不起来，所以界面不许「开着还写已生效」（用户 2026-12-30 指出）。
  bool elevated = false;

  Future<void> refreshElevated() async {
    try {
      final out = await Process.run('net', ['session']);
      elevated = out.exitCode == 0;
    } catch (_) {
      elevated = false;
    }
    // 没管理员（例如刚重启应用）时 TUN 一律归零并落盘：用户 2026-12-30 要求
    // 「没有管理员的时候要默认关闭」，不能让上次的 true 一直挂着骗人
    if (!elevated && store.tunMode) {
      store.tunMode = false;
      await store.save();
    }
    notifyListeners();
  }

  /// TUN 开着但当前进程没提权：注定起不来，设置页标「未生效 · 需管理员」。
  bool get tunBlockedByAdmin => store.tunMode && !elevated;

  /// TUN 改了、但还有端口拿旧配置在跑 → 设置页挂「待重启」。
  bool get tunPendingRestart => store.instances.any((inst) {
    final rt = runtimeOf(inst.id);
    return rt.running &&
        rt.tunAtStart != null &&
        rt.tunAtStart != store.tunMode;
  });

  /// 全部停止再全部启动：TUN / DNS 覆写 / 出站网卡这些只在生成配置时读，
  /// 改完要重起内核才生效（用户 2026-12-30：别让人自己去点两遍）。
  Future<void> restartAll() async {
    await stopAll();
    await Future<void>.delayed(const Duration(milliseconds: 800));
    await startAll();
  }

  /// 「退出」前的收尾：停掉所有内核（只按自己的 PID）、把系统代理恢复成
  /// 开机前的原值、托盘立刻转灰。做完由 DesktopShell 调 quitNow 真关窗口。
  Future<void> shutdownForQuit() async {
    try {
      if (singleMode) {
        if (singleRunning || singleStarting) await stopSingle();
      } else {
        await stopAll();
      }
    } catch (_) {}
    try {
      // 接管开着就关掉：releaseSystem 会把 ProxyEnable/ProxyServer 写回接管前的原值
      if (store.systemTakeover) {
        await releaseSystem();
      }
    } catch (_) {}
    await DesktopShell.setTrayState('stopped');
    notifyListeners();
  }

  // ------------------------------------------------------------ 单端口模式

  static const String kSingleId = 'single';

  bool get singleMode => store.activeMode == 'single';

  bool get singleRunning => runtimeOf(kSingleId).running;

  /// 正在拉起单口内核（切换按钮据此禁用）
  bool get singleStarting => runtimeOf(kSingleId).status == InstStatus.starting;

  /// 单端口模式用的那个「普通客户端」实例：一个端口、一份订阅、一个节点
  Instance buildSingleInstance() {
    final secret = store.ensureSingleSecret();
    // 单端口按订阅整包跑（节点+组+规则+规则集+DNS），ruleSource 记成 original，
    // 与多端口的「原规则」同一条生成路径，避免两套逻辑各写一遍
    SubProfile? profile;
    final source = store.singleSubscription.trim().isEmpty
        ? effectiveSingleSubscription
        : store.singleSubscription.trim();
    for (final item in store.profiles) {
      if (item.source == source) profile = item;
    }
    return Instance(
      id: kSingleId,
      name: '单端口',
      port: store.singlePort,
      ctrlPort: store.singleCtrlPort,
      secret: secret,
      subscription: store.singleSubscription,
      mode: store.singleMode,
      note: '单订阅单节点',
      ruleSource: 'original',
      ruleProfileId: profile?.id ?? '',
    );
  }

  /// 单端口模式的订阅：没单独设置过就沿用第一个实例的订阅
  String get effectiveSingleSubscription {
    if (store.singleSubscription.trim().isNotEmpty)
      return store.singleSubscription.trim();
    for (final inst in store.instances) {
      if (inst.subscription.trim().isNotEmpty) return inst.subscription;
    }
    return '';
  }

  Instance? _lookup(String id) =>
      id == kSingleId ? buildSingleInstance() : store.find(id);

  /// 一键切到单端口模式：多实例全停，只留一个普通代理端口。
  ///
  /// 只切模式、**不自动启动**（用户 2026-12-27 实机反馈：点「单端口」就自己把
  /// 7890 拉起来，没有「先看一眼再决定」的机会）。要跑由用户按启动/F5。
  Future<void> enterSingleMode() async {
    await stopAll();
    await stopInstance(kSingleId);
    store.activeMode = 'single';
    if (store.singleSubscription.trim().isEmpty) {
      store.singleSubscription = effectiveSingleSubscription;
    }
    if (store.singleSubscription.isNotEmpty) {
      store.rememberSingleSubscription(store.singleSubscription);
    }
    await store.save();
    notifyListeners();
  }

  Future<void> startSingle() async {
    final inst = buildSingleInstance();
    // 单口启动前也做「实例表 + 真 bind」双重体检：被占就报清是谁的口并给推荐，
    // 不许等到内核起不来才吐一句「启动失败」。
    final portError = await store.checkPortConflict(
      inst.port,
      inst.ctrlPort,
      ignoreId: kSingleId,
    );
    if (portError != null) throw StateError(portError);
    await _startInstance(inst);
    await store.save();
    // 整包订阅里没有 PROXY 组：先解析真正出网的那个组；
    // 全局模式下 GLOBAL 默认可能是 DIRECT/REJECT（直连出口），必须把它指到节点组，
    // 否则界面写着「运行中」、实际直连，等于假代理。
    var group = 'PROXY';
    try {
      group = await primaryGroupOf(kSingleId);
    } catch (_) {}
    if (store.singleMode == 'global' && group != 'GLOBAL') {
      try {
        await KernelApi.request(
          inst,
          '/proxies/GLOBAL',
          method: 'PUT',
          body: {'name': group},
          timeoutMs: 6000,
        );
      } catch (_) {}
    }
    final want = store.singleNode;
    // AUTO 持久模式下不写手动锁：启动恢复不许把「自动」改成「手动」
    if (want.isNotEmpty) {
      try {
        await selectNode(kSingleId, group, want, lockManual: !store.singleAuto);
      } catch (_) {
        // 上次的节点可能已经从订阅里消失了，忽略
      }
    }
    // 真机 2026-12-27：单口起来后「出口 IP 一直 —」，内核日志是
    // `REALITY authentication failed` —— 订阅里不少节点是死的，界面却照样
    // 显示「运行中」。这里逐个经本端口实测（generate_204），选第一个真通的；
    // 一个都不通就明确报错，绝不直连。
    // 用户 2026-12-28 01:37 第 4 条：出口 IP 不许等自检（最多 6×8s）才出来，
    // 起来就先按当前节点测一次，之后再被自检结果覆盖。
    runtimeOf(kSingleId).metrics.exitChecking = true;
    notifyListeners();
    unawaited(checkIp(kSingleId, silent: true, fast: true));
    // 首轮敲门 + 出口 IP：启动即做，不等手动、不等下一个周期
    unawaited(_firstKnockSingle());
    if (store.singleAuto) {
      // 用户 2026-12-28：AUTO 是持久模式，重启后仍然是 AUTO，不许被启动自检写回固定节点
      runtimeOf(kSingleId).pool.node = 'AUTO';
      unawaited(autoSwitchSingle(reason: '启动（AUTO 持久模式）'));
    } else {
      unawaited(_pickWorkingSingleNode(group));
    }
  }

  /// 显式拒绝：一个都不通就明确报错，绝不直连。
  bool _isInfoNodeName(String name) {
    const markers = [
      '剩余流量',
      '套餐到期',
      '距离下次重置',
      '过期时间',
      '官网',
      '重置剩余',
      'Traffic',
      'Expire',
    ];
    return markers.any(name.contains);
  }

  /// 单端口启动后的「选一个真能出网的节点」：只在界面上写谁通谁不通，
  /// 不做静默直连。最多试 6 个（每个 8 秒），避免启动卡太久。
  Future<void> _pickWorkingSingleNode(String group) async {
    // AUTO 持久模式走 autoSwitchSingle，启动自检绝不许把模式写回固定节点
    if (store.singleAuto) return;
    final rt = runtimeOf(kSingleId);
    if (!rt.running) return;
    List<String> candidates;
    try {
      final groups = await proxies(kSingleId, includeGlobal: true);
      final g = groups.where((x) => x.name == group).firstOrNull;
      candidates = (g?.all ?? const <String>[])
          .where((n) => !_isInfoNodeName(n) && n != 'DIRECT' && n != 'REJECT')
          .toList();
    } catch (_) {
      return;
    }
    if (candidates.isEmpty) return;
    // 用户 2026-12-28 04:0x：以前按订阅顺序从第 1 个试，订阅前几个正好全是死节点，
    // 试满 6 个就放弃、出口 IP 一直横杠。改成**按敲门延迟从快到慢**试：
    // 敲门结果（/proxies/<名>/delay）已经有了就用，没有就现敲一轮。
    var delays = Map<String, int>.from(rt.pool.delays);
    final alive = candidates.where((n) => (delays[n] ?? -1) > 0).toList();
    if (alive.isEmpty) {
      try {
        delays = await knockAllNodes(kSingleId, nodes: candidates);
      } catch (_) {}
    }
    final fast = candidates.where((n) => (delays[n] ?? -1) > 0).toList()
      ..sort((a, b) => delays[a]!.compareTo(delays[b]!));
    final dead = candidates.where((n) => (delays[n] ?? -1) <= 0).toList();
    // 当前选中的先试（它敲得通才算，敲不通直接排到最后，别再浪费 8 秒）
    final current = store.singleNode;
    final order = <String>[
      if (current.isNotEmpty && fast.contains(current)) current,
      ...fast.where((n) => n != current),
      ...dead,
    ];
    var tried = 0;
    for (final name in order) {
      if (tried >= 8) break;
      if (!rt.running) return;
      tried++;
      try {
        await selectNode(kSingleId, group, name, lockManual: !store.singleAuto);
      } catch (_) {
        continue;
      }
      // 选节点用**单枪 204**（probeSite 要打三枪，一个死节点能耗 24 秒，
      // 试 6 个就等于两分钟不出结果 —— 用户看到的就是「出口 IP 一直在检测中」）。
      final probe = await KernelApi.probeSiteOnce(
        store.singlePort,
        const SiteProbe('204', kHealthUrl),
        timeoutMs: 6000,
      );
      if (probe.ok) {
        if (!store.singleAuto) {
          store.singleNode = name;
          await store.save();
        }
        rt.pool
          ..node = name
          ..error = ''
          ..why = '单端口自检：经 ${store.singlePort} 实测可用（${probe.ms} ms）';
        // 用户 2026-12-28 04:04 第 1 条：自动选优要写清切换原因，别只在界面上闪一下
        _egressLog(
          '单端口自动选优：切到「$name」（敲门 ${delays[name] ?? -1}ms · 204 实测 ${probe.ms}ms，'
          '是当前订阅里敲门最快且本端口真能出网的一个）',
        );
        notifyListeners();
        unawaited(checkIp(kSingleId, silent: true, fast: true));
        return;
      }
      _egressLog('单口自检 ${name} 不通：${probe.error}');
    }
    rt.error =
        '订阅里的节点经 ${store.singlePort} 实测都不通（试了 $tried 个），'
        '已拒绝连接：保持当前节点，${nextRetryMinutes(single: true)} 分钟后再测';
    _egressAt[kSingleId] = nextDelayProbeAt(single: true);
    notifyListeners();
  }

  Future<void> stopSingle() async {
    await stopInstance(kSingleId);
  }

  /// 站点连通性当前生效的站点：自定义优先，没有自定义就用默认九站
  List<SiteProbe> get sites {
    if (store.sites.isEmpty) return kSiteProbes;
    return [
      for (final m in store.sites) SiteProbe(m['name'] ?? '', m['url'] ?? ''),
    ].where((s) => s.name.isNotEmpty && s.url.isNotEmpty).toList();
  }

  /// 保存自定义站点（「恢复默认」传空列表）
  Future<void> saveSites(List<SiteProbe> list) async {
    store.sites
      ..clear()
      ..addAll([
        for (final s in list) {'name': s.name, 'url': s.url},
      ]);
    await store.save();
    // 站点换了，旧结果全部作废，免得张冠李戴
    siteResults.clear();
    siteResultsAt = 0;
    portSiteResults.clear();
    portSiteAt = 0;
    if (list.every((s) => s.name != portSiteName)) portSiteName = '';
    notifyListeners();
  }

  /// 交回 AUTO：真正的实现在文件后部 pickAutoSingle / autoSwitchSingle

  /// 停止态也要能列出节点：直接读订阅本地副本，不依赖内核
  Future<List<String>> singleNodeNamesOffline() async {
    try {
      final profile = store.findProfile(effectiveSingleSubscription);
      final rel = profile?.localFile ?? '';
      if (rel.isEmpty) return const [];
      final file = File(p.join(store.dataDir, rel));
      if (!await file.exists()) return const [];
      final text = await file.readAsString();
      // 只读 proxies: 这一段：整份配置里 proxy-groups / rules 也有 name:，
      // 一起抓就会把「自动选择」「故障转移」这类组名当成节点（列表与延迟口径全乱）。
      final block = _yamlBlock(text, 'proxies');
      // 注意 servername: / skip-name: 里也含 `name:`，必须做左侧边界判断，
      // 否则会把 SNI 域名（download-porter.hoyoverse.com）当成节点名读进来。
      final re = RegExp(r'(?<![-\w])name:\s*([^,\n}]+)');
      final out = <String>[];
      for (final m in re.allMatches(block)) {
        var name = (m.group(1) ?? '').trim();
        name = name.replaceAll(RegExp(r'''^["']+|["']+$'''), '').trim();
        if (name.isEmpty) continue;
        if (name == 'DIRECT' || name == 'REJECT') continue;
        // 机场塞进节点列表的信息条目（剩余流量/到期/官网/更新…）不是节点
        if (RegExp(
          r'流量|到期|距离|官网|订阅|更新|套餐|有效|过期|expire|traffic|update|website',
          caseSensitive: false,
        ).hasMatch(name)) {
          continue;
        }
        if (!out.contains(name)) out.add(name);
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// 取 YAML 里某个顶层段（例如 proxies:）的正文：
  /// 从该键之后到下一个顶层键之前，避免把组名/规则名混进节点列表。
  String _yamlBlock(String text, String key) {
    final head = RegExp('^$key:', multiLine: true).firstMatch(text);
    if (head == null) return '';
    final rest = text.substring(head.end);
    // 下一行是「顶层键」才算段落结束（形如 `proxy-groups:`）。
    // 注意订阅里的列表项是顶格写的 `- {name: ...}`，不能用「行首非空白」判断，
    // 否则刚进 proxies 就被截断，一个节点都读不出来（0.4.42 真机踩到）。
    final stop = RegExp(
      r'^[A-Za-z][A-Za-z0-9_-]*:',
      multiLine: true,
    ).firstMatch(rest);
    return stop == null ? rest : rest.substring(0, stop.start);
  }

  /// 逐节点敲门：对「每个节点」发 /proxies/{name}/delay，限并发 6，
  /// 结果写进 pool.delays。group 的整组延迟接口在 GLOBAL/自动组上只测当前选中项，
  /// 这就是以前「只有第一个节点/只有选中节点有延迟」的原因。
  Future<Map<String, int>> knockAllNodes(
    String id, {
    List<String>? nodes,
    int concurrency = 6,
    int timeoutMs = 3000,
  }) async {
    final inst = _lookup(id);
    if (inst == null) throw StateError('实例不存在');
    final list = nodes ?? await _singleGroupNodes();
    if (list.isEmpty) return const {};
    final rt = runtimeOf(id);
    final url = Uri.encodeComponent(kHealthUrl);
    var next = 0;
    Future<void> worker() async {
      while (true) {
        final i = next++;
        if (i >= list.length) return;
        final name = list[i];
        try {
          final data = await KernelApi.request(
            inst,
            '/proxies/${Uri.encodeComponent(name)}/delay'
            '?url=$url&timeout=$timeoutMs',
            timeoutMs: timeoutMs + 6000,
          );
          final delay = data?['delay'];
          rt.pool.delays[name] = delay is num ? delay.toInt() : -1;
        } catch (_) {
          rt.pool.delays[name] = -1;
        }
      }
    }

    await Future.wait([for (var k = 0; k < concurrency; k++) worker()]);
    notifyListeners();
    return Map<String, int>.from(rt.pool.delays);
  }

  /// 单端口当前订阅的节点名（运行态从内核主组取，停止态读订阅副本）
  Future<List<String>> _singleGroupNodes() async {
    if (!singleRunning) return singleNodeNamesOffline();
    try {
      final group = await primaryGroupOf(kSingleId);
      final groups = await proxies(kSingleId, includeGlobal: true);
      final primary = groups.where((g) => g.name == group).firstOrNull;
      if (primary == null) return const [];
      return primary.all
          .where((n) => n != 'DIRECT' && n != 'REJECT' && !_isInfoNodeName(n))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  /// 单端口「测延迟」：整份订阅逐节点敲门（界面把当前列表传进来，口径与界面一致）
  Future<Map<String, int>> testSingleAllDelays({List<String>? nodes}) =>
      knockAllNodes(kSingleId, nodes: nodes);

  /// 用户 2026-12-28 04:04 第 1 条：AUTO 必须真自动切换。
  /// 顺序：整订阅逐节点敲门 → 由快到慢 → 逐个真正切过去 → 经本端口 204 确认，
  /// 第一个确认成功的就地生效，并在 egress.log 写清切换原因。
  ///
  /// 用户 2026-12-28 05:5x 补 bug：AUTO 必须是**持久模式**，不是一次性点击。
  /// ③ 只有手动点具体节点才退出 AUTO（[exitAutoSingle] / [selectSingleNode]），点 AUTO 恢复；
  /// ② AUTO 期间由 [_poll] 里的周期复核 + 失效复核持续跑 [autoSwitchSingle]。
  Future<void> pickAutoSingle() async {
    final rt = runtimeOf(kSingleId);
    // 持久模式：勾选只认 store.singleAuto，切页 / 重启 / 测延迟都不退出
    store.singleAuto = true;
    store.singleNode = '';
    store.prefsFor(kSingleId).manualNode = '';
    await store.save();
    rt.pool
      ..node = 'AUTO'
      ..error = ''
      ..why = 'AUTO 选优中：敲门 + 204';
    _egressLog(
      'AUTO 已开启（持久模式）：勾选常驻，切页/重启不退出；'
      '启动、周期复核与当前节点失效都会自动切换',
    );
    notifyListeners();
    if (!rt.running) {
      _egressLog('AUTO 已记下：单端口还没启动，启动后立刻按 AUTO 选优');
      return;
    }
    await autoSwitchSingle(reason: '点 AUTO');
  }

  /// 退出 AUTO 持久模式（只有用户手动点具体节点才调）。
  /// 勾选状态由 store.singleAuto 决定，这里改的就是那个唯一来源。
  Future<void> exitAutoSingle({String reason = '手动选择'}) async {
    if (!store.singleAuto) return;
    store.singleAuto = false;
    await store.save();
    _egressLog('AUTO 已退出：$reason（改成手动锁定节点，勾选收掉）');
    notifyListeners();
  }

  /// 单端口 AUTO 周期复核的间隔改为「用户设定的节点测延迟定时任务」
  /// （store.nodeProbeIntervalMin，分钟；0 = 不周期测）。
  /// 用户 2026-12-28：自动测延迟不许默认一直跑，只按用户设的定时任务跑；
  /// 启动、刷新订阅时各测一次，手动切节点时按需测那一个。
  /// 敲门/测延迟沿用 knockAllNodes 的限频口径（并发 6、单节点 3 秒超时）。
  int _autoReviewAt = DateTime.now().millisecondsSinceEpoch;
  bool _autoSwitchBusy = false;

  /// 心跳里判到期：AUTO 模式 + 单端口在跑 + 没在切换中。
  /// 当前节点失效（为空 / 还是 AUTO 占位 / 池子报错）就立刻复核，不等定时任务——
  /// 那是「失效兜底」，不是周期测延迟。
  void _autoReviewTick() {
    if (!store.singleAuto) return;
    final rt = runtimeOf(kSingleId);
    if (!rt.running || _autoSwitchBusy) return;
    final node = rt.pool.node;
    final invalid = node.isEmpty || node == 'AUTO' || rt.pool.error.isNotEmpty;
    final now = DateTime.now().millisecondsSinceEpoch;
    final min = store.nodeProbeIntervalMin;
    if (invalid) {
      // 复核本身也会失败（订阅全挂）：给冷却别把内核一秒一压。
      // 节点有名字（只是被拒绝）时，等用户设的测延迟间隔，不 20 秒反复重试
      // （用户 2026-12-29 22:06：到时间再重新测延迟）。
      final waitMs = (node.isEmpty || node == 'AUTO' || min <= 0)
          ? 20000
          : min * 60000;
      if (now - _autoReviewAt < waitMs) return;
      unawaited(
        autoSwitchSingle(reason: '当前节点失效（${node.isEmpty ? '空' : node}）'),
      );
      return;
    }
    if (min <= 0) return; // 定时任务关着：不周期测延迟
    if (now - _autoReviewAt >= min * 60000) {
      unawaited(autoSwitchSingle(reason: '节点测延迟定时任务（每 $min 分钟，用户设定）'));
    }
  }

  Future<void> autoSwitchSingle({String reason = 'AUTO'}) async {
    if (!store.singleAuto) return; // 已经不是 AUTO 模式，绝不再动节点
    if (_autoSwitchBusy) return;
    final inst = _lookup(kSingleId);
    if (inst == null) throw StateError('实例不存在');
    final rt = runtimeOf(kSingleId);
    if (!rt.running) return;
    _autoSwitchBusy = true;
    try {
      await _autoSwitchSingleInner(inst, rt, reason);
    } finally {
      _autoSwitchBusy = false;
      _autoReviewAt = DateTime.now().millisecondsSinceEpoch;
    }
  }

  Future<void> _autoSwitchSingleInner(
    Instance inst,
    InstRuntime rt,
    String reason,
  ) async {
    final nodes = await _singleGroupNodes();
    if (nodes.isEmpty) {
      rt.pool.error = '订阅没有节点';
      notifyListeners();
      return;
    }
    final delays = await knockAllNodes(kSingleId, nodes: nodes);
    final ordered = nodes.where((n) => (delays[n] ?? -1) > 0).toList()
      ..sort((a, b) => delays[a]!.compareTo(delays[b]!));
    if (ordered.isEmpty) {
      rt.pool
        ..error = '全部节点敲门不通，已拒绝连接'
        ..switchReason = 'AUTO：全部敲门失败';
      _egressLog('AUTO（$reason）：整订阅 ${nodes.length} 个节点全部敲门不通');
      notifyListeners();
      return;
    }
    final group = await primaryGroupOf(kSingleId);
    final prev = rt.pool.node;
    String? confirmed;
    for (final name in ordered.take(8)) {
      try {
        await KernelApi.request(
          inst,
          '/proxies/${Uri.encodeComponent(group)}',
          method: 'PUT',
          body: {'name': name},
          timeoutMs: 6000,
        );
      } catch (err) {
        _egressLog('AUTO 切到「$name」失败：$err');
        continue;
      }
      if (!await _probe204(inst, timeoutMs: 6000)) {
        rt.pool.delays[name] = -1;
        _egressLog(
          'AUTO 候选「$name」敲门 ${delays[name]}ms 但经 ${inst.port} 204 不通，换下一个',
        );
        continue;
      }
      confirmed = name;
      break;
    }
    if (confirmed == null) {
      rt.pool
        ..error = 'AUTO：候选都敲门通但 204 不通（代理环节不可用），已拒绝连接'
        ..switchReason = 'AUTO：候选 204 全失败';
      _egressLog('AUTO（$reason）：候选 ${ordered.length} 个都 204 不通，已拒绝连接');
      notifyListeners();
      return;
    }
    // 已经是最快且 204 通的节点：不做无效切换，日志只留一句「保持不动」
    if (prev == confirmed) {
      rt.pool
        ..node = confirmed
        ..region = regionOf(confirmed)
        ..error = ''
        ..switchReason = 'AUTO：敲门 ${delays[confirmed]}ms 最快且 204 已确认（保持）'
        ..why = 'AUTO（$reason）：当前节点「$confirmed」仍是最快且 204 通，保持不动';
      _egressLog(
        'AUTO（$reason）：当前节点「$confirmed」敲门 ${delays[confirmed]}ms 仍是最快且 204 通，保持不动'
        '（共敲 ${nodes.length} 个节点）',
      );
      notifyListeners();
      return;
    }
    rt.pool
      ..node = confirmed
      ..region = regionOf(confirmed)
      ..error = ''
      ..switchReason = 'AUTO：敲门 ${delays[confirmed]}ms 最快且 204 已确认'
      ..why =
          'AUTO（$reason）：从「${prev.isEmpty ? '—' : prev}」切到敲门 ${delays[confirmed]}ms 最快的节点';
    rt.metrics
      ..node = confirmed
      ..nodeType = 'auto'
      ..exitIp = ''
      ..exitCountry = ''
      ..exitCountryCode = ''
      ..exitIpError = ''
      ..exitNode = ''
      ..exitChecking = true;
    _egressLog(
      'AUTO 自动切换 → 「$confirmed」（来源：$reason；上一跳「${prev.isEmpty ? '—' : prev}」，'
      '敲门 ${delays[confirmed]}ms，经 ${inst.port} 204 已确认；'
      '共敲 ${nodes.length} 个节点，候选顺序前 ${ordered.length > 8 ? 8 : ordered.length} 个里第一个确认成功）',
    );
    notifyListeners();
    unawaited(_ensureSingleExitIp());
  }

  /// 出口 IP：失败就重试几轮，避免切完节点后横杠长期挂着
  Future<void> _ensureSingleExitIp() async {
    for (var i = 0; i < 3; i++) {
      try {
        await checkIp(kSingleId, silent: true, fast: true);
      } catch (_) {}
      final m = runtimeOf(kSingleId).metrics;
      if (m.exitIp.isNotEmpty) return;
      await Future<void>.delayed(const Duration(milliseconds: 1200));
    }
  }

  /// 用户 2026-12-28 03:31 第 1 条 / 04:04 第 2 条：
  /// 启动后立刻把整份订阅的节点逐个敲门，然后取出口 IP。
  ///
  /// 用户 2026-12-28 04:29：以前只敲到 45 个（内核刚起来时读到的节点表还没加载全），
  /// 这里改成「敲完再核对一遍名单」，名单变长了就把漏掉的补敲，最多三轮。
  Future<void> _firstKnockSingle() async {
    final rt = runtimeOf(kSingleId);
    if (!rt.running) return;
    final knocked = <String>{};
    var lastCount = 0;
    for (var round = 0; round < 3; round++) {
      final nodes = await _singleGroupNodes();
      if (nodes.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        continue;
      }
      lastCount = nodes.length;
      final todo = nodes.where((n) => !knocked.contains(n)).toList();
      if (todo.isNotEmpty) {
        try {
          await knockAllNodes(kSingleId, nodes: todo);
          knocked.addAll(todo);
        } catch (_) {}
      }
      // 名单可能还在加载中（启动 1 秒时的节点表是半截的）：等一会儿再核对
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      final again = await _singleGroupNodes();
      if (again.length <= nodes.length) break;
    }
    _egressLog('启动首轮敲门：整订阅逐个敲门完成（名单 $lastCount 个节点，本轮共敲 ${knocked.length} 个）');
    try {
      await _ensureSingleExitIp();
    } catch (_) {}
  }

  /// 一键切回多实例模式
  Future<void> leaveSingleMode() async {
    await stopInstance(kSingleId);
    store.activeMode = 'multi';
    await store.save();
    notifyListeners();
  }

  /// 改单口设置。运行中改订阅/模式会自动重启内核（端口要停才能改）。
  Future<void> saveSingleSettings({
    int? port,
    String? subscription,
    String? mode,
  }) async {
    final running = singleRunning;
    if (port != null && port != store.singlePort) {
      if (running) throw StateError('换端口要先停止单端口模式');
      if (port < 1024 || port > 65535) throw StateError('端口需在 1024–65535 之间');
      // 保存/改端口时就地体检（用户要求：不许等启动失败才报错）
      final error = await store.checkPortConflict(
        port,
        store.ctrlPortFor(port),
        ignoreId: kSingleId,
      );
      if (error != null) throw StateError(error);
      store.singlePort = port;
    }
    var reload = false;
    if (subscription != null) {
      final value = subscription.trim();
      if (value != store.singleSubscription) {
        _checkSubscription(value);
        store.singleSubscription = value;
        if (value.isNotEmpty) {
          store.rememberSingleSubscription(value);
          store.adoptSource(value);
        }
        // 换了订阅，旧节点名大概率不存在了
        store.singleNode = '';
        // 标签也立刻作废：换订阅的当下就不许再显示上一条订阅的规则条数
        singleRuleNote = '';
        // 九站结果是「上一条订阅 + 上一个节点」测出来的，换订阅后一律作废，
        // 不许拿旧结果冒充新测（用户 2026-12-27 23:41）
        siteResults.clear();
        siteResultsAt = 0;
        reload = value.isNotEmpty;
      }
    }
    if (mode != null) {
      final next = mode == 'global' ? 'global' : 'rule';
      if (next != store.singleMode) {
        store.singleMode = next;
        reload = true;
      }
    }
    await store.save();
    notifyListeners();
    if (running && reload) {
      await stopInstance(kSingleId);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await startSingle();
    }
  }

  /// 一键换订阅：停止态只保存，运行中直接换并重启内核
  Future<void> switchSingleSubscription(String value) async {
    await saveSingleSettings(subscription: value);
  }

  // ------------------------------------------------------------ 订阅库

  /// 订阅库：单端口与实例都从这里挑订阅
  List<SubProfile> get profiles => store.profiles;

  Future<SubProfile> addProfile(String name, String source) async {
    final profile = store.addProfile(name, source);
    await store.save();
    await refreshPool();
    notifyListeners();
    return profile;
  }

  Future<void> removeProfile(String id) async {
    store.removeProfile(id);
    await store.save();
    await refreshPool();
    notifyListeners();
  }

  /// 编辑订阅：只改名字 / 换地址，id 不变，端口绑定与「各组选过节点」的记忆都保留。
  ///
  /// 换地址时的连带处理（不许静默把端口绑坏）：
  /// - 端口档案里按地址字符串记的旧模式 `subscription` 一起换成新地址
  /// - 单端口当前订阅、单端口历史列表里的旧地址一起换掉
  /// - 当场按新地址重下一次；失败只在卡片标红并保留旧节点，不删配置
  Future<void> updateProfile(
    String id, {
    required String name,
    required String source,
  }) async {
    SubProfile? profile;
    for (final item in store.profiles) {
      if (item.id == id) profile = item;
    }
    if (profile == null) throw StateError('订阅不存在');
    final newName = name.trim();
    final newSource = source.trim();
    if (newName.isEmpty) throw StateError('订阅名不能为空');
    if (newSource.isEmpty) throw StateError('订阅地址不能为空');
    final remote =
        newSource.startsWith('http://') || newSource.startsWith('https://');
    if (!remote &&
        localYamlFor(newSource) == null &&
        !File(_resolveSubPath(newSource)).existsSync()) {
      throw StateError('本地文件不存在：$newSource');
    }
    final sourceChanged = newSource != profile.source;
    if (sourceChanged) {
      final dup = store.profiles
          .where((item) => item.id != id && item.source == newSource)
          .toList();
      if (dup.isNotEmpty) {
        throw StateError('「${dup.first.name}」已经在库里用这个地址了');
      }
    }
    final oldSource = profile.source;
    profile
      ..name = newName
      ..source = newSource;
    if (sourceChanged) _retargetProfileSource(oldSource, newSource);
    await store.save();
    await refreshPool();
    notifyListeners();
    if (sourceChanged) {
      try {
        await refreshProfile(id);
      } catch (_) {
        // 失败原因已写进 lastError（卡片标红、旧节点保留），这里不再往上抛
      }
    }
  }

  /// 订阅地址换了：把各处按「地址字符串」记的引用一起换掉
  void _retargetProfileSource(String oldSource, String newSource) {
    if (oldSource == newSource) return;
    for (final inst in store.instances) {
      if (inst.subscription.trim() == oldSource) inst.subscription = newSource;
    }
    if (store.singleSubscription.trim() == oldSource) {
      store.singleSubscription = newSource;
    }
    for (var i = 0; i < store.singleSubscriptions.length; i++) {
      if (store.singleSubscriptions[i] == oldSource) {
        store.singleSubscriptions[i] = newSource;
      }
    }
    // 新地址以前被删过：撤掉墓碑，别让下次启动又把「改过来的订阅」当成陌生来源
    store.deletedSubs.remove(newSource);
  }

  // ------------------------------------------------------------ 配置导出 / 导入 / 回滚

  String get exportDir => p.join(store.dataDir, 'export');
  String get backupFile => p.join(store.dataDir, 'app.backup.json');

  /// 导出当前配置。脱敏版把订阅链接、provider 地址、实例密钥全部抹掉，
  /// 可以放心发给别人看；完整版含订阅链接，只留给自己迁移用。
  Future<String> exportConfig({bool redact = false}) async {
    final dir = Directory(exportDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final raw = await File(store.stateFile).readAsString();
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic>) throw StateError('配置文件损坏，无法导出');
    if (redact) {
      const mask = '（已脱敏）';
      final profiles = data['profiles'];
      if (profiles is List) {
        for (final item in profiles.whereType<Map<String, dynamic>>()) {
          item['source'] = mask;
          item['localFile'] = '';
        }
      }
      final instances = data['instances'];
      if (instances is List) {
        for (final item in instances.whereType<Map<String, dynamic>>()) {
          item['subscription'] = mask;
          item['secret'] = mask;
          item['lanPass'] = '';
        }
      }
      final single = data['single'];
      if (single is Map<String, dynamic>) {
        single['subscription'] = mask;
        single['subs'] = <String>[];
        single['secret'] = mask;
      }
    }
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '')
        .replaceAll('.', '')
        .substring(0, 15);
    final name = redact ? 'config-$stamp-redacted.json' : 'config-$stamp.json';
    final target = File(p.join(dir.path, name));
    await target.writeAsString(
      const JsonEncoder.withIndent('  ').convert(data),
    );
    return target.path;
  }

  /// export 目录里现成的备份文件（新的在前），界面上直接给用户挑
  List<String> listExports() {
    final dir = Directory(exportDir);
    if (!dir.existsSync()) return const [];
    final files =
        dir
            .listSync()
            .whereType<File>()
            .where((file) => file.path.toLowerCase().endsWith('.json'))
            .toList()
          ..sort(
            (a, b) => b.statSync().modified.compareTo(a.statSync().modified),
          );
    return files.map((file) => file.path).toList();
  }

  bool get hasBackup => File(backupFile).existsSync();

  /// 导入配置：先把现在的 app.json 备份成 app.backup.json，再用新配置覆盖。
  /// 导入不改动 subs/ 与 instances/ 里的订阅内容与内核缓存，只换应用层的配置。
  Future<String> importConfig(String path) async {
    final file = File(path.trim());
    if (!file.existsSync()) throw StateError('文件不存在：$path');
    final raw = await file.readAsString();
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic>) throw StateError('不是有效的配置文件');
    if (data['instances'] is! List) throw StateError('配置文件里没有实例列表，拒绝导入');
    final current = File(store.stateFile);
    if (current.existsSync()) {
      await current.copy(backupFile);
    }
    await file.copy(store.stateFile);
    return '已导入并备份上一版。重启应用后生效（设置页有一键重启）';
  }

  /// 回滚到导入前的上一版配置
  Future<String> rollbackConfig() async {
    final backup = File(backupFile);
    if (!backup.existsSync()) throw StateError('没有可回滚的备份');
    await backup.copy(store.stateFile);
    return '已回滚到上一版配置，重启应用后生效（设置页有一键重启）';
  }

  /// 重启自己：先把自己拉起来再退出，用户不用去任务管理器
  Future<void> restartApp() async {
    final exe = Platform.resolvedExecutable;
    await Process.start(exe, const [], mode: ProcessStartMode.detached);
    exit(0);
  }

  /// 订阅的本地副本（更新过的才有），返回绝对路径
  ///
  /// 修复（用户 2026-12-27 23:41）：**本地 yml 订阅本身就是整包**，以前这里只认
  /// 「远程订阅下载下来的副本」，于是本地文件订阅（吹雪/纯净家宽/云家宽）被当成
  /// 「没有可用本地副本」，整包读不到 → 只剩 DIRECT 一个节点、甚至直连冒充出网。
  /// 现在本地路径直接当整包用。
  String? localYamlFor(String source) {
    final trimmed = source.trim();
    if (trimmed.isEmpty) return null;
    final isRemote =
        trimmed.startsWith('http://') || trimmed.startsWith('https://');
    if (!isRemote) {
      final resolved = File(_resolveSubPath(trimmed));
      if (resolved.existsSync()) return resolved.path;
      final direct = File(trimmed);
      if (direct.existsSync()) return direct.path;
      return null;
    }
    final profile = store.findProfile(trimmed);
    if (profile == null || profile.localFile.isEmpty) return null;
    final file = File(p.join(store.dataDir, profile.localFile));
    return file.existsSync() ? file.path : null;
  }

  /// 某条订阅的整包（节点 + 策略组 + 规则 + 规则集 + DNS）。
  /// 每次都读本地副本：文件就是整包本体，读不到就返回带原因的 empty 包。
  SubPackage packageOfProfile(SubProfile? profile) {
    if (profile == null) return SubPackage.empty;
    final path = localYamlFor(profile.source);
    if (path == null) return SubPackage.empty;
    final pkg = loadSubPackageFile(path);
    // 顺手把整包体检结果落到 profile 上，界面不用每次重算
    if (profile.ruleCount != pkg.ruleCount ||
        profile.groupCount != pkg.groupCount ||
        profile.providerCount != pkg.providerCount ||
        profile.hasDns != pkg.hasDns ||
        profile.pkgError != pkg.error) {
      profile
        ..ruleCount = pkg.ruleCount
        ..groupCount = pkg.groupCount
        ..providerCount = pkg.providerCount
        ..hasDns = pkg.hasDns
        ..pkgError = pkg.error;
    }
    return pkg;
  }

  /// 单端口当前订阅的整包
  SubPackage get singlePackage =>
      packageOfProfile(store.findProfile(store.singleSubscription));

  /// 单端口「规则来源」这句人话：订阅整包 / 订阅没规则回退 / 没本地副本
  String singleRuleNote = '';

  /// 九站连通性结果挂在 AppState 上：切页回来还在，只有过期才标「旧」
  /// （用户 2026-12-27 21:16：切页后不许重置成「未测」）
  final Map<String, SiteProbeResult> siteResults = {};
  int siteResultsAt = 0;

  /// 这份九站结果是哪个端口测的（用户 2026-12-28 01:37 第 5 条：
  /// 结果要按端口隔离，别的端口/上次运行的结果不许冒充当前结果）
  int siteResultsPort = 0;

  /// 端口已经停了：九站结果只作「停止前」的证据，不许把停口造成的失败算成站点不通
  bool siteResultsStopped = false;

  /// 「站点连通性」自动检测周期（分钟；0 = 不自动）。
  /// 值存在 store 里（落盘），挂在 AppState 上只是为了跨页面保留到期时间
  /// （用户 2026-12-28：从别的页切回总览，计时被重置并立刻重测一遍；
  /// 同一天又补一条：设成别的间隔，重开客户端又变回 1 分钟）。
  int get sitesIntervalMin => store.sitesIntervalMin;

  /// 本应用进程的 CPU 占用（%）与内存（字节，工作集，任务管理器「内存」同口径）。
  /// null = 还没采到（非 Windows 或 FFI 失败），界面显示「—」，不猜。
  double? selfCpuPercent;
  int? selfMemoryBytes;

  void _sampleSelfStats() {
    final s = SelfStats.sample();
    final changed = s.cpu != null || s.memory != null;
    if (!changed) return;
    if (s.cpu != null) selfCpuPercent = s.cpu;
    if (s.memory != null) selfMemoryBytes = s.memory;
    notifyListeners();
  }

  /// 下次到期时间（毫秒时间戳；0 = 未排程）
  int sitesNextAt = 0;

  /// 正在测：手动点「检测」与到期排程共用它防重入，别两条路同时打同一个端口
  bool sitesProbing = false;

  /// 测试注入：替掉「挑哪个端口测」与「怎么测」，真机仍走 KernelApi.probeSite
  @visibleForTesting
  ({int port, String node, String label})? siteProbeTargetOverride;

  /// 测试注入：假探测（不真打端口）
  @visibleForTesting
  Future<SiteProbeResult> Function(int port, SiteProbe site)? siteProbeHook;

  /// 当前要测的端口与节点：单端口模式测单口，多实例测第一个在跑的实例
  ({int port, String node, String label})? get siteProbeTarget {
    final o = siteProbeTargetOverride;
    if (o != null) return o;
    if (singleMode) {
      if (!singleRunning) return null;
      return (
        port: store.singlePort,
        node: runtimeOf(kSingleId).pool.node,
        label: L.s('单端口'),
      );
    }
    // 多实例：默认用第一个端口（兼容口 7897）的出口去测；
    // 用户自己选过别的口（store.sitesPortId）就按选的走，选的口没在跑再退回默认。
    ({int port, String node, String label})? targetOf(Instance inst) {
      final rt = runtimeOf(inst.id);
      if (!rt.running) return null;
      return (port: inst.port, node: rt.pool.node, label: inst.name);
    }

    final wanted = store.sitesPortId.isNotEmpty
        ? store.sitesPortId
        : (store.orderedInstances.isEmpty
              ? ''
              : store.orderedInstances.first.id);
    for (final inst in store.instances) {
      if (inst.id != wanted) continue;
      final picked = targetOf(inst);
      if (picked != null) return picked;
    }
    // 指定的口没在跑：优先挑「节点池没报错」的那个端口来测。
    // 以前直接取第一个在跑的，如果它正好是「无可用节点」的实例，九站会全红——
    // 那是死端口的结果，不是站点不通，等于把用户带到错误结论上。
    ({int port, String node, String label})? fallback;
    for (final inst in store.instances) {
      final rt = runtimeOf(inst.id);
      if (!rt.running) continue;
      final target = (port: inst.port, node: rt.pool.node, label: inst.name);
      if (rt.pool.error.isEmpty) return target;
      fallback ??= target;
    }
    return fallback;
  }

  /// 站点连通性改走哪个端口（实例 id；空 = 默认第一个端口）。
  /// 用户 2026-12-29：默认吃第一个端口的出口，也要能自己挑别的口。
  Future<void> setSitesPortId(String id) async {
    store.sitesPortId = id;
    sitesNextAt = 0;
    await store.save();
    notifyListeners();
  }

  /// 手动「检测」与到期自动检测都走这里：结果、测的端口、下次到期时间统一记账。
  Future<void> probeSites() async {
    if (sitesProbing) return;
    final target = siteProbeTarget;
    if (target == null) {
      siteResults.clear();
      siteResultsAt = 0;
      sitesNextAt = 0;
      notifyListeners();
      return;
    }
    sitesProbing = true;
    // 结果按端口归属：这轮测的是哪个口、测的时候口是活的，都要记下来
    siteResultsPort = target.port;
    siteResultsStopped = false;
    siteResults.clear();
    notifyListeners();
    try {
      // 曾经一次性把 9 个站点全并发出去（Future.wait 9 条），结果是假红：
      // 真机 2026-12-26 13:47 经 17891（德国出口）9 个站点全部「不通 · 6000ms」，
      // 而同一端口用 curl 串行测 2-3 秒全部 200。
      // 原因是同一个免费节点一次扛不住 9 条 TLS 隧道，全部卡在握手超时。
      // 所以改成 3 条一批：既能出真实结果，又不会把自己测成"全不通"。
      // 2026-12-26 21:32 又抓到一次假红（findProxy 那条路没真正落端口），
      // KernelApi.probeSite 已改成走系统 curl 实测；单站超时给到 12 秒，
      // 因为真机 YouTube 经免费节点要 8.8 秒才回 200。
      const batchSize = 3;
      final list = sites;
      final probe =
          siteProbeHook ??
          (int port, SiteProbe site) =>
              KernelApi.probeSite(port, site, timeoutMs: 12000);
      for (var i = 0; i < list.length; i += batchSize) {
        final group = list.skip(i).take(batchSize).toList();
        final results = await Future.wait([
          for (final site in group) probe(target.port, site),
        ]);
        for (final r in results) {
          siteResults[r.site.name] = r;
        }
        siteResultsAt = DateTime.now().millisecondsSinceEpoch;
        notifyListeners();
      }
    } finally {
      sitesProbing = false;
      // 站点列表为空时一轮什么都没测：也要记一个时间戳，
      // 否则每秒心跳都会把它当「从没测过」反复重跑
      if (siteResultsAt == 0) {
        siteResultsAt = DateTime.now().millisecondsSinceEpoch;
      }
      sitesNextAt = sitesIntervalMin > 0
          ? DateTime.now().millisecondsSinceEpoch + sitesIntervalMin * 60000
          : 0;
      notifyListeners();
    }
  }

  /// 测速页「单站点 × 全部端口」：选中的站点名、各端口结果、正在测、时间戳。
  /// 挂在 AppState 上，切页回来结果还在（页面 State 会随切页销毁）。
  String portSiteName = '';
  bool portSiteProbing = false;
  int portSiteAt = 0;
  final Map<int, SiteProbeResult> portSiteResults = {};

  /// 测试注入：假探测（不真打端口）
  @visibleForTesting
  Future<SiteProbeResult> Function(int port, SiteProbe site)? portSiteProbeHook;

  /// 选一个站点，经每个正在运行的端口各测一次连通性。
  /// 全部端口同时开测、不排队分批：每个口各走各的出口，一次只打一个站，
  /// 不存在「同一节点并发多条 TLS」的假红问题；用户 2026-12-30：结果一批一批出太慢。
  Future<void> probeSiteOnAllPorts(String siteName) async {
    if (portSiteProbing) return;
    final site = sites.where((s) => s.name == siteName).firstOrNull;
    if (site == null) return;
    portSiteName = siteName;
    portSiteProbing = true;
    portSiteAt = 0;
    portSiteResults.clear();
    notifyListeners();
    try {
      final running = <int>[
        for (final inst in scaleInstances)
          if (runtimeOf(inst.id).running) inst.port,
      ];
      final probe =
          portSiteProbeHook ??
          (int port, SiteProbe s) =>
              KernelApi.probeSite(port, s, timeoutMs: 12000);
      await Future.wait([
        for (final port in running)
          () async {
            try {
              portSiteResults[port] = await probe(port, site);
            } catch (err) {
              portSiteResults[port] = SiteProbeResult(
                site: site,
                ok: false,
                ms: 0,
                status: 0,
                error: _errText(err),
              );
            }
            notifyListeners();
          }(),
      ]);
    } finally {
      portSiteProbing = false;
      portSiteAt = DateTime.now().millisecondsSinceEpoch;
      notifyListeners();
    }
  }

  /// 改自动周期：不立即重测，只把下一跳按「上次结果 + 新周期」重算；并落盘，
  /// 重开客户端仍是用户设的间隔（用户 2026-12-28：以前重开变回 1 分钟）
  /// 改「节点测延迟」的定时任务（分钟；0 = 关）
  Future<void> setNodeProbeIntervalMin(int minutes) async {
    store.nodeProbeIntervalMin = minutes <= 0 ? 0 : minutes.clamp(1, 24 * 60);
    _autoReviewAt = DateTime.now().millisecondsSinceEpoch;
    await store.save();
    notifyListeners();
  }

  void setSitesInterval(int minutes) {
    store.sitesIntervalMin = minutes <= 0 ? 0 : minutes;
    sitesNextAt = 0;
    unawaited(store.save());
    notifyListeners();
  }

  /// 每秒心跳里调用一次：到期才测（测试里也可直接调）。
  /// 切页/切模式不经过这里，所以「切回总览」既不会重排计时也不会立刻重测。
  void tickSites() {
    final target = siteProbeTarget;
    if (target == null) {
      sitesNextAt = 0;
      return;
    }
    if (sitesIntervalMin <= 0) {
      sitesNextAt = 0;
      return;
    }
    if (sitesProbing) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    // 端口换了、或者这个口从没测过 → 第一枪立刻测（这不是切页，是换了对象）
    if (siteResultsPort != target.port || siteResultsAt == 0) {
      sitesNextAt = now;
    } else if (sitesNextAt == 0) {
      sitesNextAt = siteResultsAt + sitesIntervalMin * 60000;
    }
    if (now >= sitesNextAt) unawaited(probeSites());
  }

  /// 托盘六态（用户 2026-12-27 19:43 定版）：
  /// stopped 灰 / single 蓝 / multi 绿 / takeover 紫 / starting 黄 / error 红。
  /// 只看真实状态：接管紫必须「开关开 + 注册表真指向本应用 + 有端口在跑」。
  String get trayState {
    final starting =
        singleStarting ||
        scaleInstances.any(
          (i) => runtimeOf(i.id).status == InstStatus.starting,
        );
    if (starting) return 'starting';
    // 接管开着但系统设置被抢走 / 全停 → 异常（红），不能装紫
    if (store.systemTakeover &&
        (!systemPointsToUs ||
            (alivePorts.isEmpty &&
                runtimeOf(kSingleId).status == InstStatus.stopped))) {
      return 'error';
    }
    final anyError =
        runtimeOf(kSingleId).error.isNotEmpty ||
        scaleInstances.any(
          (i) =>
              runtimeOf(i.id).running &&
              runtimeOf(i.id).pool.error.isNotEmpty &&
              // 出口 IP 互斥（含「出口IP互斥冲突」）是配置冲突提示，不是端口挂了，
              // 不能把托盘刷成红色：以前带空格的判定漏掉冲突文案，图标红绿闪烁。
              !runtimeOf(i.id).pool.error.contains('互斥'),
        );
    if (anyError) return 'error';
    if (store.systemTakeover && systemPointsToUs && alivePorts.isNotEmpty) {
      return 'takeover';
    }
    if (alivePorts.isEmpty) return 'stopped';
    return singleMode ? 'single' : 'multi';
  }

  /// 托盘 tooltip：模式、运行端口数、接管状态都写清楚（不只靠颜色区分）
  String get trayTooltip {
    final ports = singleMode
        ? (singleRunning ? '1/1' : '0/1')
        : '${alivePorts.length}/${scaleInstances.length}';
    if (L.isJa) {
      final mode = singleMode ? 'シングルポート' : 'マルチポート';
      final takeover = store.systemTakeover
          ? (systemPointsToUs && alivePorts.isNotEmpty ? '引き継ぎ有効' : '引き継ぎ無効')
          : '未引き継ぎ';
      return 'EgressNest · $mode · 実行 $ports · $takeover';
    }
    final mode = singleMode ? '单端口' : '多端口';
    final takeover = store.systemTakeover
        ? (systemPointsToUs && alivePorts.isNotEmpty ? '接管已生效' : '接管未生效')
        : '未接管';
    return 'EgressNest · $mode · 运行 $ports · $takeover';
  }

  /// 更新一条订阅：远程下载 / 本地复制到 data/subs，并记下时间与大小。
  ///
  /// 硬约束（2026-12-27 实机）：**更新失败或新内容一个节点都解析不出来时，
  /// 绝不能覆盖旧本地副本**——旧节点必须留着，卡片上写清原因。
  Future<SubProfile> refreshProfile(String id) async {
    SubProfile? profile;
    for (final item in store.profiles) {
      if (item.id == id) profile = item;
    }
    if (profile == null) throw StateError('订阅不存在');
    final dir = Directory(p.join(store.dataDir, 'subs'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final target = File(p.join(dir.path, '${profile.id}.yaml'));
    // 先写到 .tmp，体检通过才替换正式文件
    final staging = File('${target.path}.tmp');

    Future<void> fail(String message) async {
      profile!
        ..lastError = '$message（已保留上次的节点）'
        ..lastTryAt = DateTime.now().millisecondsSinceEpoch;
      try {
        if (staging.existsSync()) staging.deleteSync();
      } catch (_) {}
      await store.save();
      notifyListeners();
      throw StateError(profile!.lastError);
    }

    if (profile.isRemote) {
      try {
        final result = await _downloadSub(profile.source);
        final bytes = result.$1;
        if (bytes.isEmpty) throw StateError('订阅内容为空');
        await staging.writeAsBytes(bytes, flush: true);
        final text = utf8.decode(bytes, allowMalformed: true);
        final check = inspectSubYaml(text);
        if (!check.ok) {
          await fail('更新失败：${check.reason}');
        }
        await staging.rename(target.path);
        _applySubInfo(profile, result.$2['subscription-userinfo'] ?? '');
      } catch (err) {
        if (err is StateError && (err.message).contains('已保留上次的节点')) {
          rethrow; // fail() 已经记好了原因
        }
        await fail('更新失败：${_errText(err)}');
      }
    } else {
      try {
        final src = File(_resolveSubPath(profile.source));
        if (!src.existsSync()) {
          await fail('更新失败：找不到订阅文件（${profile.source}）');
        }
        final text = await src.readAsString();
        final check = inspectSubYaml(text);
        if (!check.ok) {
          await fail('更新失败：${check.reason}');
        }
        await src.copy(staging.path);
        await staging.rename(target.path);
      } catch (err) {
        if (err is StateError && (err.message).contains('已保留上次的节点')) {
          rethrow;
        }
        await fail('更新失败：${_errText(err)}');
      }
    }
    profile
      ..localFile = p.join('subs', '${profile.id}.yaml')
      ..updatedAt = DateTime.now().millisecondsSinceEpoch
      ..lastTryAt = DateTime.now().millisecondsSinceEpoch
      ..lastError = ''
      ..size = target.lengthSync();
    // 整包一起更新：节点和规则是同一个文件、同一次替换；这里把整包体检结果记下来
    // （组数/规则条数/规则集数/DNS 有无），更新失败时早就 return 了，旧整包还在
    final updatedPkg = parseSubPackage(target.readAsStringSync());
    profile
      ..ruleCount = updatedPkg.ruleCount
      ..groupCount = updatedPkg.groupCount
      ..providerCount = updatedPkg.providerCount
      ..hasDns = updatedPkg.hasDns
      ..pkgError = updatedPkg.error;
    await store.save();
    // 订阅更新后节点池重组：正在跑的池模式端口戴上新节点集（地区选择不丢）
    await refreshPool();
    await reapplyPoolToRunning();
    // 用户 2026-12-28 本轮第 3 条：刷新订阅后就测一次（不依赖周期定时任务）
    if (singleRunning) {
      unawaited(_probeAfterSubRefresh());
    }
    notifyListeners();
    return profile;
  }

  /// 刷新订阅后的一次性测延迟：单端口 AUTO 就直接重跑一次选优（敲一轮 + 204），
  /// 手动模式则只把整份节点敲一轮，让列表里的延迟立刻是新的。
  Future<void> _probeAfterSubRefresh() async {
    try {
      if (store.singleAuto) {
        await autoSwitchSingle(reason: '刷新订阅后测一次');
      } else {
        final nodes = await _singleGroupNodes();
        if (nodes.isEmpty) return;
        await knockAllNodes(kSingleId, nodes: nodes);
        _egressLog('刷新订阅后测一次：整订阅 ${nodes.length} 个节点敲门完成（一次性，非周期）');
      }
    } catch (_) {}
  }

  /// 每个端口档案上次生效的候选节点集合（用来判断要不要按新订阅重启）
  final Map<String, String> _appliedPoolSig = {};

  String _poolSignature(Instance inst) {
    final names = poolCandidates(inst).map((node) => node.name).toList()
      ..sort();
    return names.join('\u0001');
  }

  /// 订阅变化后：节点集合变了的、正在运行的池模式端口重启一次，应用新节点
  Future<void> reapplyPoolToRunning() async {
    for (final inst in store.instances) {
      if (!inst.usesPool) continue;
      if (!runtimeOf(inst.id).running) continue;
      final signature = _poolSignature(inst);
      if (_appliedPoolSig[inst.id] == signature) continue;
      try {
        await restartInstance(inst.id);
        _appliedPoolSig[inst.id] = signature;
      } catch (_) {
        // 单个端口失败不影响其它端口
      }
    }
  }

  /// 订阅下载：直连，不依赖节点是否可用。返回 (内容, 响应头)。
  /// 响应头里有 `subscription-userinfo`（已用/总量/到期），订阅健康就是从这里读的。
  Future<(List<int>, Map<String, String>)> _downloadSub(String url) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('User-Agent', 'clash.meta/1.19.36');
      final res = await req.close().timeout(const Duration(seconds: 25));
      if (res.statusCode >= 400) throw StateError('HTTP ${res.statusCode}');
      final headers = <String, String>{};
      res.headers.forEach((name, values) {
        if (values.isNotEmpty) headers[name.toLowerCase()] = values.join(',');
      });
      final chunks = <int>[];
      await for (final chunk in res) {
        chunks.addAll(chunk);
      }
      return (chunks, headers);
    } on TimeoutException {
      throw StateError('下载超时（订阅站可能要求代理）');
    } finally {
      client.close(force: true);
    }
  }

  /// 解析 `subscription-userinfo: upload=..; download=..; total=..; expire=..`
  void _applySubInfo(SubProfile profile, String raw) {
    if (raw.trim().isEmpty) return;
    int pick(String key) {
      final match = RegExp('$key=([0-9]+)').firstMatch(raw);
      return match == null ? 0 : int.tryParse(match.group(1) ?? '') ?? 0;
    }

    final upload = pick('upload');
    final download = pick('download');
    final total = pick('total');
    final expire = pick('expire');
    if (total > 0) {
      profile.totalBytes = total;
      profile.usedBytes = upload + download;
    }
    if (expire > 0) {
      // 有的机场给秒，有的给毫秒
      profile.expireAt = expire > 1000000000000 ? expire : expire * 1000;
    }
  }

  final Set<String> _subBusy = {};

  /// 到点自动更新订阅：间隔取每条订阅自己的设置，没设就用全局。
  /// 失败只标红（[SubProfile.lastError]），旧 YAML 与旧节点全部保留，绝不清空。
  Future<void> autoRefreshProfiles() async {
    final now = DateTime.now();
    for (final profile in store.profiles.toList()) {
      if (!profile.isRemote) continue;
      final mins = profile.autoUpdateMin > 0
          ? profile.autoUpdateMin
          : store.subUpdateMin;
      if (mins <= 0) continue;
      final last = profile.updatedAt > 0
          ? profile.updatedAt
          : profile.lastTryAt;
      if (now.millisecondsSinceEpoch - last < mins * 60000) continue;
      if (_subBusy.contains(profile.id)) continue;
      _subBusy.add(profile.id);
      try {
        await refreshProfile(profile.id);
      } catch (_) {
        // refreshProfile 已把原因写进 lastError 并保留旧节点
      } finally {
        _subBusy.remove(profile.id);
      }
    }
  }

  /// 维护「用过的订阅」列表（删掉其中一条）
  Future<void> setSingleSubscriptions(List<String> values) async {
    store.singleSubscriptions
      ..clear()
      ..addAll(
        values
            .map((item) => item.trim())
            .where((item) => item.isNotEmpty)
            .toSet(),
      );
    await store.save();
    notifyListeners();
  }

  Future<void> selectSingleNode(String node, {String? group}) async {
    final target = group ?? await primaryGroupOf(kSingleId);
    await selectNode(kSingleId, target, node);
    store.singleNode = node;
    // 用户 2026-12-28：只有手动点具体节点才退出 AUTO，并且要说清楚
    final wasAuto = store.singleAuto;
    store.singleAuto = false;
    await store.save();
    if (wasAuto) {
      _egressLog('手动选择「$node」，AUTO 已退出（改成手动锁定；点 AUTO 可恢复自动选优）');
      runtimeOf(kSingleId).pool
        ..why = '手动选择「$node」，AUTO 已退出（点 AUTO 恢复）'
        ..switchReason = '手动选择「$node」，AUTO 已退出';
      notifyListeners();
    }
    // 用户 2026-12-28 04:04 第 3 条：切完节点出口 IP 必须自己回来，不许横杠长期挂着
    unawaited(_ensureSingleExitIp());
    // 用户 2026-12-28 本轮第 3 条：手动切节点时按需测这一个节点的延迟
    // （不再有默认的周期全量测延迟）
    unawaited(_probeSingleNodeOnce(node));
  }

  /// 手动切完节点立刻测这一个（只测一个，限频口径同 knockAllNodes）
  Future<void> _probeSingleNodeOnce(String node) async {
    if (!singleRunning || node.isEmpty) return;
    try {
      await knockAllNodes(kSingleId, nodes: [node]);
      _egressLog(
        '手动切到「$node」：按需测延迟 ${runtimeOf(kSingleId).pool.delays[node]}ms',
      );
    } catch (_) {}
  }

  /// 停止态的预选：一样要退出 AUTO（手动点具体节点＝退出 AUTO），
  /// 只是节点等启动后才真正生效。
  Future<void> preselectSingleNode(String node) async {
    final wasAuto = store.singleAuto;
    store.singleAuto = false;
    store.singleNode = node;
    store.prefsFor(kSingleId).manualNode = node;
    await store.save();
    runtimeOf(kSingleId).pool.node = node;
    _egressLog(
      wasAuto
          ? '手动选择「$node」，AUTO 已退出（停止态已预选，启动后直接用这个节点）'
          : '停止态预选「$node」：启动后直接用这个节点',
    );
    notifyListeners();
  }

  // ------------------------------------------------------------ 节点

  Future<List<ProxyGroup>> proxies(
    String id, {
    bool includeGlobal = false,
  }) async {
    final inst = _lookup(id);
    if (inst == null) throw StateError('实例不存在');
    final data = await KernelApi.request(inst, '/proxies', timeoutMs: 4000);
    final proxies = data?['proxies'];
    final groups = <ProxyGroup>[];
    if (proxies is Map) {
      proxies.forEach((key, value) {
        if (value is! Map) return;
        // GLOBAL 是内核总出口，各页面按组列表展示时不需要它；
        // 单端口「整包」模式没有 PROXY 组时才用它兜底，所以要能单独取。
        if (key == 'GLOBAL' && !includeGlobal) return;
        final all = value['all'];
        if (all is! List) return;
        groups.add(
          ProxyGroup(
            name: key as String,
            type: (value['type'] ?? '') as String,
            now: (value['now'] ?? '') as String,
            all: all.whereType<String>().toList(),
          ),
        );
      });
    }
    return groups;
  }

  /// 单端口「整包」模式的组名来自订阅，没有本应用生成的 PROXY 组。
  /// 单口页要能列节点、切节点、测延迟，就得先找到真正用来出网的那个组：
  /// 先 PROXY（本应用生成的配置），再 GLOBAL（全局模式直接指向节点），
  /// 再订阅里第一个手动选择型组。自动组（url-test/fallback 等）不能当主组。
  ///
  /// 真机 bug（2026-12-27）：切到整包后单口页一直停在「正在读取节点…」，
  /// 因为原代码写死找名字叫 PROXY 的组，订阅里根本没有这个名字。
  Future<String> primaryGroupOf(String id) async {
    final groups = await proxies(id, includeGlobal: true);
    final names = groups.map((g) => g.name).toSet();
    if (names.contains('PROXY')) return 'PROXY';
    // 订阅里第一个「手动选择、且里面有真节点」的组，通常就是机场的主节点组
    for (final g in groups) {
      if (g.name == 'GLOBAL' || isAutoGroupType(g.type)) continue;
      if (!g.all.any((n) => n != 'DIRECT' && n != 'REJECT')) continue;
      return g.name;
    }
    if (names.contains('GLOBAL')) return 'GLOBAL';
    throw StateError('这个订阅里没有可以手动切换的节点组');
  }

  /// 手动选节点：写内核 PROXY 组、**读回内核确认**，然后锁住手动选择。
  ///
  /// 真机 bug（2026-12-26 用户复测）：点了别的节点，出口 IP 不变。原因有四层：
  /// 1) 节点列表里也列出了 AUTO（url-test）组，而对自动组 PUT 选节点时内核是
  ///    **静默接受**的：只会改 AUTO.now，真正生效的 PROXY 一动不动 → 界面显示
  ///    选中了、出口没变。加上组类型大小写没规范化（内核给的是 `URLTest`），
  ///    早先的 `type == 'url-test'` 一次都没拦住；
  /// 2) 健康检查/测延迟当时是「切到节点→测→再切回」，那一串 PUT 会把用户刚选的节点
  ///    又顶回去，而界面记录的 node 是内存里的值，和内核实际出口对不上；
  /// 3) 没有「手动」状态，自动逻辑可以随时改 PROXY；
  /// 4) 出口检测没跟节点变更挂钩，卡片上还挂着旧出口。
  /// 现在：自动组一律改投 PROXY、写完把「组 now」和「生效的 PROXY now」都读回校对、
  /// 记 manualNode 锁住自动逻辑、旧出口立刻作废重测。
  /// [lockManual] = true 时才写 manualNode（手动锁）。
  /// 自动选优/池子轮换自己切节点时必须传 false：用户 2026-12-28 报
  /// 「端口选了自动，系统联不通自己切到手动、把自动关掉，自动就失效了」——
  /// 根因就是池子自动换节点也走了这条「手动选节点」的写入路径。
  Future<void> selectNode(
    String id,
    String group,
    String node, {
    bool lockManual = true,
  }) async {
    final inst = _lookup(id);
    if (inst == null) throw StateError('实例不存在');
    if (node.isEmpty) throw StateError('节点名为空');
    // 多实例的原规则口：搬订阅整包跑，出口由订阅规则/策略组决定，
    // 手动 PUT PROXY 既改不了出口，还常因节点不在组里被内核回 400。
    if (inst.usesOriginalRules && id != kSingleId && lockManual) {
      throw StateError('原规则口出口由订阅决定，不能手动切节点');
    }
    final rt = runtimeOf(id);
    // 1) 看这个组是什么类型：自动组不接受手动选节点
    final before = await KernelApi.request(inst, '/proxies', timeoutMs: 4000);
    final proxies = before?['proxies'];
    var target = group;
    var proxyAll = const <String>[];
    if (proxies is Map) {
      final proxy = proxies['PROXY'];
      if (proxy is Map) {
        proxyAll = ((proxy['all'] as List?) ?? const [])
            .whereType<String>()
            .toList();
      }
      final hit = proxies[group];
      final type = hit is Map ? '${hit['type'] ?? ''}' : '';
      if (isAutoGroupType(type)) {
        if (!proxyAll.contains(node)) {
          throw StateError(
            '「$group」是自动选择组（$type），对它选节点不会生效；这个节点也不在 PROXY 组里，没法手动指定。点「自动」交给内核挑，或换一个节点',
          );
        }
        // 自动组不能动，改投真正用来分流的 PROXY 组
        target = 'PROXY';
      }
    }
    // 2) 写组
    await KernelApi.request(
      inst,
      '/proxies/${Uri.encodeComponent(target)}',
      method: 'PUT',
      body: {'name': node},
      timeoutMs: 6000,
    );
    // 3) 读回内核：组的 now 和真正生效的 PROXY.now 都要对上（内存里的值不算数）
    var actual = node;
    var effective = node;
    try {
      final after = await KernelApi.request(inst, '/proxies', timeoutMs: 3000);
      final map = after?['proxies'];
      if (map is Map && map[target] is Map) {
        actual = '${(map[target] as Map)['now'] ?? node}';
      }
      if (map is Map && map['PROXY'] is Map) {
        effective = '${(map['PROXY'] as Map)['now'] ?? node}';
      }
    } catch (_) {}
    // 只有节点真在 PROXY 组里，PROXY.now 才是「生效出口」，才需要一起校验
    final mustMatchProxy = proxyAll.contains(node);
    if (actual.isNotEmpty && actual != node ||
        mustMatchProxy && effective.isNotEmpty && effective != node) {
      rt.metrics.node = effective.isEmpty ? actual : effective;
      notifyListeners();
      throw StateError(
        '切到「$node」没生效，内核实际生效的是「${effective.isEmpty ? actual : effective}」（节点不在该组里，或自动组把它挑了回来）',
      );
    }
    // 4) 锁手动：只有用户自己点节点才锁；自动选优/池子换节点不许写手动锁
    //    （否则「自动」被改写成「手动」，AUTO 直接失效）
    if (lockManual) {
      final prefs = store.prefsFor(id);
      prefs.manualNode = node;
      await store.save();
    }
    await _pollProxies(inst);
    rt.metrics
      ..node = node
      ..nodeType = 'select';
    // 5) 旧出口立刻作废并重测：界面不会出现「选香港、出口还是日本」
    rt.pool
      ..node = node
      ..region = regionOf(node)
      ..error = ''
      ..why = lockManual ? '手动选择：点「自动」恢复选优' : '自动切到「$node」（自动模式未退出）';
    rt.metrics
      ..exitIp = ''
      ..exitCountry = ''
      ..exitCountryCode = ''
      ..exitIpError = ''
      ..exitNode = ''
      ..exitChecking = true;
    // 换过节点：把出口巡检/健康检查的节流全部清零，下一个 tick 立刻按新节点重测
    _egressAt.remove(id);
    _healthAt.remove(id);
    notifyListeners();
    unawaited(checkIp(id, silent: true, fast: true));
  }

  /// 点回「自动」：PROXY 组交给 AUTO(url-test)，解除手动锁
  Future<void> setAutoMode(String id) async {
    final inst = _lookup(id);
    if (inst == null) throw StateError('实例不存在');
    // 多实例里跑「原规则」的口，配置里是订阅自己的策略组，没有 AUTO 这个成员，
    // PUT /proxies/PROXY {"name":"AUTO"} 会被内核回 400 proxy not exist（真机 22:46）。
    // 出口本来就由订阅规则决定，这里直接挡掉，别让界面点了报 400。
    if (inst.usesOriginalRules && id != kSingleId) {
      throw StateError('原规则口没有 AUTO，出口由订阅规则决定');
    }
    final rt = runtimeOf(id);
    await KernelApi.request(
      inst,
      '/proxies/PROXY',
      method: 'PUT',
      body: {'name': 'AUTO'},
      timeoutMs: 6000,
    );
    final prefs = store.prefsFor(id);
    prefs.manualNode = '';
    await store.save();
    await _pollProxies(inst);
    final current = rt.metrics.node;
    rt.pool
      ..error = ''
      ..why = '自动选择（AUTO · url-test，按延迟挑）';
    // 池子状态立刻跟上内核当前占位，界面不再出现「自动 香港HKBN / 当前 香港家宽专线」两行打架
    if (current.isNotEmpty &&
        current != 'AUTO' &&
        current != 'PROXY' &&
        current != 'DIRECT' &&
        current != 'REJECT') {
      rt.pool
        ..node = current
        ..region = regionOf(current);
    }
    rt.metrics
      ..exitIp = ''
      ..exitCountry = ''
      ..exitCountryCode = ''
      ..exitIpError = ''
      ..exitNode = ''
      ..exitChecking = true;
    // 换过节点：把出口巡检/健康检查的节流全部清零，下一个 tick 立刻按新节点重测
    _egressAt.remove(id);
    _healthAt.remove(id);
    notifyListeners();
    unawaited(checkIp(id, silent: true, fast: true));
  }

  // ------------------------------------------------------------ 节点偏好（钉住/优先/星标/拉黑）

  InstPrefs prefsOf(String id) => store.prefsFor(id);

  /// 钉住/取消钉住某个节点：钉住后自动切换不会再动它
  Future<void> pinNode(String id, String node) async {
    final prefs = store.prefsFor(id);
    prefs.pinnedNode = prefs.pinnedNode == node ? '' : node;
    if (prefs.pinnedNode.isNotEmpty) {
      prefs.blocked.remove(node);
      prefs.preferred.remove(node);
      prefs.preferred.insert(0, node);
    }
    await store.save();
    final rt = runtimeOf(id);
    rt.pool.why = prefs.pinnedNode.isEmpty
        ? ''
        : '手动钉住「${prefs.pinnedNode}」，自动切换不会动它';
    notifyListeners();
    if (prefs.pinnedNode.isNotEmpty) {
      await selectNode(id, 'PROXY', prefs.pinnedNode);
    }
  }

  Future<void> toggleStar(String id, String node) async {
    final prefs = store.prefsFor(id);
    if (!prefs.starred.remove(node)) prefs.starred.add(node);
    await store.save();
    notifyListeners();
  }

  /// 拉黑：从优先列表移除、取消钉住，并且永久排除出自动选择
  Future<void> toggleBlock(String id, String node) async {
    final prefs = store.prefsFor(id);
    if (!prefs.blocked.remove(node)) {
      prefs.blocked.add(node);
      prefs.preferred.remove(node);
      if (prefs.pinnedNode == node) prefs.pinnedNode = '';
    }
    await store.save();
    notifyListeners();
  }

  /// 设置优先节点列表（顺序即优先级），界面拖拽后调用
  Future<void> setPreferred(String id, List<String> order) async {
    final prefs = store.prefsFor(id);
    prefs.preferred
      ..clear()
      ..addAll(order.where((n) => n.trim().isNotEmpty && !prefs.isBlocked(n)));
    await store.save();
    notifyListeners();
  }

  /// 把某个节点在优先列表里上移/下移
  Future<void> movePreferred(String id, String node, int delta) async {
    final prefs = store.prefsFor(id);
    if (!prefs.preferred.contains(node)) {
      prefs.preferred.add(node);
    }
    final index = prefs.preferred.indexOf(node);
    final target = (index + delta).clamp(0, prefs.preferred.length - 1);
    if (index != target) {
      prefs.preferred.removeAt(index);
      prefs.preferred.insert(target, node);
    }
    await store.save();
    notifyListeners();
  }

  /// 高优先节点恢复后是否切回（带冷却防抖）
  Future<void> setSwitchBack(String id, bool on, {int? cooldownSec}) async {
    final prefs = store.prefsFor(id);
    prefs.switchBack = on;
    if (cooldownSec != null) {
      prefs.switchBackCooldown = cooldownSec.clamp(30, 3600);
    }
    await store.save();
    notifyListeners();
  }

  /// 高优先节点恢复就切回去（只在开关打开、且冷却已过时动手）
  Future<void> maybeSwitchBack(String id) async {
    final inst = _lookup(id);
    if (inst == null || !runtimeOf(id).running) return;
    final prefs = store.prefsFor(id);
    if (prefs.pinnedNode.isNotEmpty || !prefs.switchBack) return;
    // 手动选的节点就更不许被「切回高优先节点」顶掉
    if (prefs.isManual) return;
    final order = prefs.preferred.where((n) => !prefs.isBlocked(n)).toList();
    if (order.isEmpty) return;
    final rt = runtimeOf(id);
    // 互斥开启时，高优先节点若正被其它运行端口占用（或已知出口撞 IP），不切回它
    String top = order.first;
    if (store.egressMutex) {
      final occNodes = _mutexOccupiedNodes(exceptId: id);
      final colNodes = _mutexCollidingNodes(
        _mutexOccupiedIps(exceptId: id),
        exceptId: id,
      );
      final pick = order
          .where((n) => !occNodes.contains(n) && !colNodes.contains(n))
          .toList();
      if (pick.isEmpty) return;
      top = pick.first;
    }
    if (rt.metrics.node == top) return;
    if (prefs.rankOf(rt.metrics.node) == 0) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now < rt.pool.cooldownUntil) return;
    final ms = await _measureViaPort(inst, rt, top, timeoutMs: 2500);
    if (ms == -2) return; // 探针受限，本轮不判也不切
    if (ms <= 0) {
      rt.pool.cooldownUntil = now + prefs.switchBackCooldown * 1000;
      await selectNode(
        id,
        'PROXY',
        rt.metrics.node.isEmpty ? 'AUTO' : rt.metrics.node,
        lockManual: false,
      );
      return;
    }
    await checkIp(id, silent: true, fast: true);
    rt.pool
      ..node = top
      ..region = regionOf(top)
      ..why = '高优先节点「$top」已恢复，按设置切回'
      ..switchedAt = now
      ..switchReason = '高优先节点「$top」恢复，已切回'
      ..cooldownUntil = now + prefs.switchBackCooldown * 1000;
    notifyListeners();
  }

  // ------------------------------------------------------------ 请求监控 / 测速

  /// 断开一条连接；不传 connId 就是全部断开
  Future<void> disconnect(String id, [String? connId]) async {
    final inst = _lookup(id);
    if (inst == null) return;
    if (connId == null || connId.isEmpty) {
      await KernelApi.request(inst, '/connections', method: 'DELETE');
      runtimeOf(id).connRows.clear();
    } else {
      await KernelApi.request(
        inst,
        '/connections/${Uri.encodeComponent(connId)}',
        method: 'DELETE',
      );
      runtimeOf(id).connRows.removeWhere((row) => row.id == connId);
    }
    notifyListeners();
  }

  /// 逐个节点测延迟（毫秒），失败记 -1。
  ///
  /// 为什么不再用 `/proxies/<name>/delay`：mihomo 的路由把节点名当路径参数，
  /// 名字里带 `/`（例如 `TW_1|2.7MB/s`）会被当成两段路径直接 404，
  /// 真机上一整片节点测速全失败就是它。这里改成「切到该节点 → 经该实例端口
  /// 真实请求一次 204 → 计时」，测出来的既是延迟也是真实可用性。
  /// 单节点延迟：直接问内核 `/proxies/<name>/delay`，**不切 PROXY 组**。
  ///
  /// 为什么必须这样（真机根因）：老实现是「切到节点 → 测 → 切回」，一次整池测速会对
  /// PROXY 组做十几到二十次 PUT，用户刚手动选的节点就在这串 PUT 里被顶回去了，
  /// 表现出来就是「选了香港、出口还是日本」。改成延迟接口后是只读的，切节点只发生
  /// 在用户真的切节点的时候。实测（真机 2026-12-26）：名字里带 `/`、`|`、空格、emoji
  /// 都能正常路由（死节点返回 503 而不是 404），所以不需要再靠切组来测。
  Future<int> probeNodeDelay(
    String id,
    String node, {
    int timeoutMs = 3000,
  }) async {
    final inst = _lookup(id);
    if (inst == null) throw StateError('实例不存在');
    final rt = runtimeOf(id);
    if (!rt.running || node.isEmpty || isNotAnExit(node)) return -1;
    try {
      final path =
          '/proxies/${Uri.encodeComponent(node)}/delay'
          '?url=${Uri.encodeComponent(kHealthUrl)}&timeout=$timeoutMs';
      final data = await KernelApi.request(
        inst,
        path,
        timeoutMs: timeoutMs + 4000,
      );
      final ms = (data?['delay'] as num?)?.toInt() ?? -1;
      if (ms > 0) {
        rt.pool.delays[node] = ms;
        rt.pool.lastGood = node;
        rt.pool.dead.remove(node);
        rt.pool.record(node, true);
      } else {
        rt.pool.delays[node] = -1;
        rt.pool.dead.add(node);
        rt.pool.record(node, false);
      }
      return ms;
    } catch (_) {
      // 关键：provider 型订阅（proxy-providers）里，节点不在 /proxies 顶层表里，
      // 对它请求 /proxies/<名>/delay 一律 404（真机 2026-12-26 实测：只有 9 个内置
      // 条目，没有订阅节点）。这种节点只能走「组测速」——/group/AUTO/delay 一次拿回
      // 全组每个节点的毫秒数，同样是只读，不改当前出口。
      final viaGroup = await _nodeDelayViaGroup(id, node, timeoutMs: timeoutMs);
      if (viaGroup != null) return viaGroup > 0 ? viaGroup : -1;
      // 兜底：这个节点就是当前出口、经端口能出网 → 记 -2「通（延迟未知）」，不报假红
      if (rt.metrics.node == node && await _probe204(inst, timeoutMs: 2000)) {
        rt.pool.delays[node] = -2;
        rt.pool.lastGood = node;
        rt.pool.dead.remove(node);
        rt.pool.record(node, true);
        return -2;
      }
      final delaysMs = rt.pool.delays[node];
      if (delaysMs == null || delaysMs <= 0) rt.pool.delays[node] = -1;
      rt.pool.record(node, false);
      return -1;
    }
  }

  /// 组测速缓存时间戳（key=实例|组），避免每点一个节点就整组打一遍
  final Map<String, int> _groupDelayAt = {};

  /// 经 /group/<组>/delay 一次测完整组，结果写回 [rt.pool]。带 4 秒缓存。
  /// [force] 为 true 时忽略缓存（整组测速用）。
  Future<Map<String, int>?> _groupDelays(
    String id,
    String group, {
    int timeoutMs = 3000,
    bool force = false,
  }) async {
    final inst = _lookup(id);
    final rt = runtimeForLookup(id);
    if (inst == null || rt == null || !rt.running) return null;
    final key = '$id|$group';
    final stamp = _groupDelayAt[key] ?? 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (!force && nowMs - stamp < 4000) return null; // 刚测过，直接用已有的 delays
    _groupDelayAt[key] = nowMs;
    try {
      final data = await KernelApi.request(
        inst,
        '/group/${Uri.encodeComponent(group)}/delay'
        '?url=${Uri.encodeComponent(kHealthUrl)}&timeout=$timeoutMs',
        timeoutMs: timeoutMs + 20000,
      );
      if (data == null) return null;
      final map = Map<dynamic, dynamic>.from(data);
      final out = <String, int>{};
      for (final entry in map.entries) {
        final name = '${entry.key}';
        final v = entry.value;
        final ms = (v as num?)?.toInt() ?? 0;
        out[name] = ms;
        rt.pool.delays[name] = ms > 0 ? ms : -1;
        if (ms > 0) {
          rt.pool.lastGood = name;
          rt.pool.dead.remove(name);
          rt.pool.record(name, true);
        } else {
          rt.pool.dead.add(name);
          rt.pool.record(name, false);
        }
      }
      rt.pool.delaysAt = DateTime.now().millisecondsSinceEpoch;
      return out;
    } catch (_) {
      return null;
    }
  }

  /// 单个节点走组测速；返回 null 表示这招也不可用（让调用方走兜底）
  Future<int?> _nodeDelayViaGroup(
    String id,
    String node, {
    int timeoutMs = 3000,
  }) async {
    final rt = runtimeForLookup(id);
    if (rt == null) return null;
    for (final group in const ['AUTO', 'PROXY']) {
      final map = await _groupDelays(id, group, timeoutMs: timeoutMs);
      if (map == null) continue;
      final ms = map[node];
      if (ms != null) {
        if (ms > 0) notifyListeners();
        return ms;
      }
    }
    return null;
  }

  /// 逐个节点测延迟（毫秒），失败记 -1。只读、不改变当前出口。
  Future<Map<String, int>> testNodeDelays(
    String id,
    List<String> names, {
    int timeoutMs = 2500,
    int batch = 1,
  }) async {
    final inst = _lookup(id);
    if (inst == null) throw StateError('实例不存在');
    final result = <String, int>{};

    // 用户 2026-12-28 00:13 定版：节点列表里的「延迟」= **到节点服务器的 TCP 敲门**，
    // 不打任何站点（所以不会被站点限频，数值与路由器后台可比）。
    // 只有池子里查不到 server 的节点（远程 provider 型订阅拿不到 server）
    // 才退回内核组测速，并在日志里标出来。
    final knockTargets = <String>[];
    for (final name in names) {
      if (isNotAnExit(name)) {
        result[name] = -1;
        continue;
      }
      final node = _pool.byName(name);
      if (node != null && node.server.isNotEmpty && node.port > 0) {
        knockTargets.add(name);
      }
    }
    const width = 8;
    for (var i = 0; i < knockTargets.length; i += width) {
      final chunk = knockTargets.sublist(
        i,
        min(i + width, knockTargets.length),
      );
      final got = await Future.wait(
        chunk.map((name) async {
          final node = _pool.byName(name);
          if (node == null) return MapEntry(name, -1);
          final ms = await tcpKnock(
            node.server,
            node.port,
            timeoutMs: timeoutMs,
          );
          node.delay = ms;
          return MapEntry(name, ms);
        }),
      );
      for (final entry in got) {
        result[entry.key] = entry.value;
        // TCP 敲门恢复说明节点服务器是活的：把之前 204 误标进 dead 的记录清掉，
        // 不能因为进过一次 dead 名单就永远不让它重新参与候选排序。
        if (entry.value > 0) runtimeOf(id).pool.dead.remove(entry.key);
      }
      if (!runtimeOf(id).running) break;
    }

    final rest = names
        .where((name) => !result.containsKey(name) && !isNotAnExit(name))
        .toList(growable: false);
    if (rest.isNotEmpty) {
      // provider 型订阅：内核手里有节点但订阅里没有 server 字段，只能让内核测
      final bulk =
          await _groupDelays(id, 'AUTO', timeoutMs: timeoutMs, force: true) ??
          await _groupDelays(id, 'PROXY', timeoutMs: timeoutMs, force: true);
      if (bulk != null) {
        bulk.forEach((name, ms) => result[name] = ms > 0 ? ms : -1);
      }
      for (final name in rest) {
        if (result.containsKey(name)) continue;
        result[name] = -1;
      }
    }

    notifyListeners();
    runtimeOf(id).pool.delaysAt = DateTime.now().millisecondsSinceEpoch;
    return result;
  }

  /// 切到某个节点、经本实例端口真实请求一次健康地址，返回毫秒（失败 -1）
  Future<int> _measureViaPort(
    Instance inst,
    InstRuntime rt,
    String node, {
    int timeoutMs = 3500,
  }) async {
    try {
      await KernelApi.request(
        inst,
        '/proxies/PROXY',
        method: 'PUT',
        body: {'name': node},
        timeoutMs: 6000,
      );
    } catch (_) {
      rt.pool.delays[node] = -1;
      rt.pool.record(node, false);
      return -1;
    }
    await Future<void>.delayed(const Duration(milliseconds: 160));
    final sw = Stopwatch()..start();
    var probeLimited = false;
    for (var attempt = 0; attempt < 2; attempt++) {
      final probe = await _probe204Ex(inst, timeoutMs: timeoutMs);
      if (probe.ok) {
        final ms = sw.elapsedMilliseconds;
        rt.pool.delays[node] = ms;
        rt.pool.lastGood = node;
        rt.pool.dead.remove(node);
        rt.pool.record(node, true);
        rt.metrics.node = node;
        return ms;
      }
      if (probe.limited) {
        // 探针地址全被限频：不是节点不通，不写 dead、不记失败
        probeLimited = true;
        break;
      }
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 220));
      }
    }
    if (probeLimited) return -2;
    rt.pool.delays[node] = -1;
    rt.pool.dead.add(node);
    rt.pool.record(node, false);
    return -1;
  }

  final Set<String> _egressBusy = {};

  /// 「这个节点真从本机出去过」的全局记忆（节点名 → 时间戳，跨实例共用）。
  ///
  /// 真机 2026-12-27：香港2 跑在香港•家宽专线上真出网，香港1 却在池里逐个数死节点、
  /// 试到额度用完也没轮到那条已验证可用的线 —— 同一个节点池里「别人试通过的」是最
  /// 强的线索，自检排序时应该先试它，而不是每个端口各自从零踩雷。
  final Map<String, int> _goodNodeAt = {};

  void _markGood(String node) {
    if (node.isEmpty || node == 'AUTO') return;
    _goodNodeAt[node] = DateTime.now().millisecondsSinceEpoch;
  }

  /// 上一轮自检开始时间（毫秒），用来判断是不是卡死了
  final Map<String, int> _egressBusySince = {};

  /// 出口自检的过程日志，落在 `<数据目录>/logs/egress.log`。
  /// 真机复测要「逐口取证」，界面只有一行结论，所以过程写盘：谁被判死、
  /// 出口地区与节点地区怎么对不上、最后切到哪个。只记实例 ID 与节点名，
  /// 不写订阅地址（用户明确要求：任何地方都不许出现订阅链接）。
  void _egressLog(String line) {
    try {
      final dir = Directory(p.join(store.dataDir, 'logs'));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final file = File(p.join(dir.path, 'egress.log'));
      if (file.existsSync() && file.lengthSync() > 256 * 1024) {
        final tail = file.readAsLinesSync();
        file.writeAsStringSync(
          '${tail.skip(tail.length > 400 ? tail.length - 400 : 0).join('\n')}\n',
        );
      }
      file.writeAsStringSync(
        // 台湾映射同样作用于日志：日志里带出节点原名时也必须写「台湾」
        '${DateTime.now().toIso8601String()} ${taiwanSafe(line)}\n',
        mode: FileMode.append,
      );
    } catch (_) {
      // 日志写不了不能影响自检本身
    }
  }

  /// 快速探一次「这个端口现在能不能出网」：按 [kHealthFallbacks] 依次回退，
  /// 命中任意一个就通。单一地址（如 cloudflare）在某些节点上 502，
  /// 拿它当唯一判据会把能上网的端口误判成不通。
  Future<bool> _probe204(Instance inst, {int timeoutMs = 2500}) async =>
      (await _probe204Ex(inst, timeoutMs: timeoutMs)).ok;

  Future<ProbeOutcome> _probe204Ex(
    Instance inst, {
    int timeoutMs = 2500,
  }) async {
    // 小预算：每个探针 1500ms、最多试 3 个地址；大预算：每个探针给满 timeoutMs。
    // 无论大小预算，遇到 403/429 停用该地址后都要立刻换一个未停用的回退地址，
    // 不能因为第一个地址在停用期就 0 次尝试直接返回「端口不通」。
    final long = timeoutMs > 4000;
    final per = timeoutMs <= 2500 ? 1500 : (long ? timeoutMs : 3000);
    final tried = <String>{};
    var sawForbidden = false;
    var onlyLimited = true;
    while (true) {
      final url = nextProbeUrl(
        kHealthFallbacks,
        tried,
        ProbeGovernor.I.blocked,
      );
      if (url == null) break;
      tried.add(url);
      final host = Uri.tryParse(url)?.host ?? url;
      await ProbeGovernor.I.waitTurn(host);
      try {
        await KernelApi.fetchViaProxy(inst.port, url, timeoutMs: per);
        ProbeGovernor.I.noteOk(host);
        return const ProbeOutcome(ok: true);
      } catch (err) {
        final text = '$err';
        final forbidden = text.contains('403') || text.contains('429');
        if (forbidden) {
          ProbeGovernor.I.noteForbidden(host);
          sawForbidden = true;
          _egressLog('探针地址 $host 返回限频状态，已停用 10 分钟并换回退地址');
        } else {
          ProbeGovernor.I.noteFail(host);
          onlyLimited = false;
        }
        if (long) {
          // 大预算只在「探针地址被限频/停用」时继续换回退地址；
          // 其他失败（超时/连不上）说明这个端口确实不通，直接判失败。
          if (!forbidden) break;
        } else if (tried.length >= 3) {
          break;
        }
      }
    }
    return ProbeOutcome(ok: false, limited: sawForbidden && onlyLimited);
  }

  /// 启动后 / 巡检时的可用性自检：当前节点是跳板或死节点就换成可用的，
  /// 换不了就把原因写进 rt.error（界面明确显示，不许静默显示「运行中」）
  Future<void> ensureEgress(String id, {bool force = false}) async {
    final inst = _lookup(id);
    if (inst == null || !runtimeOf(id).running) {
      _egressLog(
        '$id 跳过自检: inst=${inst != null} running=${runtimeOf(id).running}',
      );
      return;
    }
    if (inst.usesOriginalRules) {
      // 「原规则」口：出口由订阅自己的策略组决定，这里只测出口 IP，
      // 绝不把 PROXY 组改成地区节点（那会把订阅策略整个顶掉）
      await checkIp(id, silent: true, fast: true);
      return;
    }
    if (!_egressBusy.add(id)) {
      // 自检卡死保护：真机出现过某个端口的自检永远不返回（内部某个 await 挂住），
      // 之后这个实例就再也不自检了，界面一直停在「正在逐个试节点…」。
      // 超过 120 秒就把上一轮当僵尸丢掉、强制重开一轮。
      final since = _egressBusySince[id] ?? 0;
      if (DateTime.now().millisecondsSinceEpoch - since < 120000) {
        _egressLog('$id 跳过自检: 上一轮还没跑完');
        return;
      }
      _egressLog('$id 上一轮自检超过 120 秒没结束，强制重开');
    }
    _egressBusySince[id] = DateTime.now().millisecondsSinceEpoch;
    try {
      final rt = runtimeOf(id);
      // 有出口 IP 还不够：那个 IP 必须是「现在这个节点」测出来的。
      // 只看 exitIp 非空会让停在死节点上的端口永远不复查（真机 17890 卡了十几分钟）。
      if (!force &&
          rt.pool.error.isEmpty &&
          rt.metrics.exitIp.isNotEmpty &&
          rt.metrics.exitNode == rt.metrics.node) {
        return;
      }
      _egressLog('$id 自检开始 force=$force');
      final data = await KernelApi.request(
        inst,
        '/proxies',
        timeoutMs: 3000,
      ).timeout(const Duration(seconds: 6), onTimeout: () => null);
      final proxies = data?['proxies'];
      if (proxies is! Map) {
        _egressLog('$id 自检中止: /proxies 没返回 proxies');
        return;
      }
      final primary = proxies['PROXY'] ?? proxies['GLOBAL'];
      if (primary is! Map) {
        _egressLog('$id 自检中止: 没有 PROXY 组');
        return;
      }
      final now0 = '${primary['now'] ?? ''}';
      var now = now0;
      final all =
          (primary['all'] as List?)?.whereType<String>().toList() ??
          const <String>[];
      final auto = proxies['AUTO'];
      final autoNow = auto is Map ? '${auto['now'] ?? ''}' : '';
      rt.metrics.node = now;

      final prefs = store.prefsFor(id);
      final pinned = prefs.pinnedNode;

      // 0) 手动选节点：用户点了哪个就是哪个，自动逻辑一律不动 PROXY。
      //    这里只做两件事：①内核若被重启带回 AUTO，就把手动选择重新写回去；
      //    ②校验它现在是否可用——不可用只报错，不偷偷换（新版要求）。
      if (prefs.isManual) {
        final want = prefs.manualNode;
        if (!all.contains(want)) {
          // 节点已经不在这个组里了（换了订阅/节点被删）：解除手动锁，回自动
          prefs.manualNode = '';
          await store.save();
          rt.pool.why = '原手动节点不在列表，已回选优';
        } else {
          if (now != want && !prefs.isBlocked(want)) {
            try {
              await KernelApi.request(
                inst,
                '/proxies/PROXY',
                method: 'PUT',
                body: {'name': want},
                timeoutMs: 5000,
              );
              rt.metrics.node = want;
              now = want;
            } catch (_) {}
          }
          // 可用性只看「经这个端口真能不能出网」——延迟接口只是个参考值：
          // 真机上 `/proxies/<name>/delay` 对个别能用的节点会回超时（2026-12-26 实测
          // 日本•移联01：出口能拿到 JP，但 delay 接口超时），拿它当唯一判据会把
          // 能用的节点误标成「不可用」。
          final ms = await probeNodeDelay(id, want, timeoutMs: 3000);
          // 手动钉住的慢节点（实测 ~6s）不能因为探测太急就挂红字：先按默认
          // 预算试一次，不行再用 8s 的大预算复核一次。
          var manualProbe = await _probe204Ex(inst);
          if (!manualProbe.ok && !manualProbe.limited) {
            manualProbe = await _probe204Ex(inst, timeoutMs: 8000);
          }
          if (manualProbe.limited) {
            rt.pool
              ..node = want
              ..error = '检测受限：探针地址被限频，暂时无法复核手动节点「$want」（保持当前节点，稍后重试）';
            _egressAt[id] = DateTime.now().millisecondsSinceEpoch + 30000;
            notifyListeners();
            return;
          }
          if (manualProbe.ok) {
            if (rt.metrics.exitIp.isEmpty || rt.metrics.exitNode != want) {
              await checkIp(id, silent: true, fast: true);
            }
            rt.pool
              ..error = ''
              ..lockMiss = 0
              ..node = want
              ..region = regionOf(want)
              ..why =
                  '手动选择「$want」'
                  '${ms > 0 ? '· 延迟 ${ms}ms' : ''}（AUTO 不会擅自切回）';
            notifyListeners();
            return;
          }
          _egressLog('$id 手动节点「$want」经本端口不通（delay=${ms}ms）');
          final miss = rt.pool.lockMiss + 1;
          rt.pool.lockMiss = miss;
          if (miss >= kLockFailLimit && !prefs.isBlocked(want)) {
            // 用户 2026-12-27 定版：连续 kLockFailLimit 次经本端口不通就自动解锁，
            // 不许死钉着让端口不出网。解锁后不 return，直接往下走同地区自动选优。
            prefs.manualNode = '';
            await store.save();
            rt.pool
              ..autoUnlockFrom = want
              ..autoUnlockMiss = miss
              ..autoUnlockAt = DateTime.now().millisecondsSinceEpoch
              ..autoUnlockTo = ''
              ..lockMiss = 0
              ..error = ''
              ..why = '';
            _egressLog('$id 手动节点「$want」连续 $miss 次不通 → 已自动解锁，回同地区自动选优');
            notifyListeners();
          } else {
            rt.pool
              ..node = want
              ..error =
                  '手动选择的节点「$want」经该端口不通'
                  '（连续 $miss/$kLockFailLimit 次）。再连续失败 '
                  '${kLockFailLimit - miss} 次会自动解锁并切到同地区可用节点'
              ..why = '手动选择「$want」（当前不可用）';
            // 20 秒重试：要在可接受的时间内数够次数，又别把内核压死
            _egressAt[id] = DateTime.now().millisecondsSinceEpoch + 20000;
            notifyListeners();
            return;
          }
        }
      }

      // 0) 手动钉住：钉住的节点永远排第一，即使它慢。活着就一直守着；
      //    连续 kLockFailLimit 次经本端口不通就自动解锁（用户 2026-12-27 定版），
      //    解锁后不 return，直接回同地区自动选优。
      if (pinned.isNotEmpty &&
          all.contains(pinned) &&
          !prefs.isBlocked(pinned)) {
        final pinnedMs = await _measureViaPort(
          inst,
          rt,
          pinned,
          timeoutMs: 2500,
        );
        var pinnedProbe = pinnedMs == -2
            ? const ProbeOutcome(ok: false, limited: true)
            : await _probe204Ex(inst);
        if (!pinnedProbe.ok && !pinnedProbe.limited) {
          pinnedProbe = await _probe204Ex(inst, timeoutMs: 8000);
        }
        if (pinnedProbe.limited) {
          rt.pool
            ..node = pinned
            ..error = '检测受限：探针地址被限频，暂时无法复核钉住节点「$pinned」（保持当前节点，稍后重试）';
          _egressAt[id] = DateTime.now().millisecondsSinceEpoch + 30000;
          notifyListeners();
          return;
        }
        if (pinnedMs > 0 && pinnedProbe.ok) {
          await checkIp(id, silent: true, fast: true);
          rt.pool
            ..error = ''
            ..lockMiss = 0
            ..node = pinned
            ..region = regionOf(pinned)
            ..why = '手动钉住「$pinned」，自动切换不会动它';
          notifyListeners();
          return;
        }
        final miss = rt.pool.lockMiss + 1;
        rt.pool.lockMiss = miss;
        if (miss >= kLockFailLimit) {
          prefs.pinnedNode = '';
          await store.save();
          rt.pool
            ..autoUnlockFrom = pinned
            ..autoUnlockMiss = miss
            ..autoUnlockAt = DateTime.now().millisecondsSinceEpoch
            ..autoUnlockTo = ''
            ..lockMiss = 0
            ..error = ''
            ..why = '';
          _egressLog('$id 钉住节点「$pinned」连续 $miss 次不通 → 已自动解锁，回同地区自动选优');
          notifyListeners();
        } else {
          rt.pool
            ..node = pinned
            ..error =
                '钉住的节点「$pinned」连续 $miss/$kLockFailLimit 次不通。'
                '再连续失败 ${kLockFailLimit - miss} 次会自动解锁并切到同地区可用节点'
            ..why = '手动钉住「$pinned」（当前不可用）';
          _egressAt[id] = DateTime.now().millisecondsSinceEpoch + 30000;
          notifyListeners();
          return;
        }
      }

      /// 候选评分：延迟 + 近期失败率 + 订阅剩余流量惩罚；星标减分（更容易被选中）。
      /// 分越低越优先。这是「地区池自动选优」和兜底排序共用的唯一口径。
      int scoreOf(String name) {
        final ms = rt.pool.delays[name] ?? 0;
        final base = ms <= 0 ? 9999 : ms;
        final fail = (rt.pool.failRate(name) * 2500).round();
        final star = prefs.isStarred(name) ? 300 : 0;
        var quota = 0;
        final node = _pool.byName(name);
        if (node != null) {
          final profile = store.profiles
              .where((item) => item.id == node.profileId)
              .toList();
          if (profile.isNotEmpty &&
              profile.first.totalBytes > 0 &&
              profile.first.leftBytes < 1024 * 1024 * 1024) {
            quota = 800; // 订阅快用完：别把流量烧在它上面
          }
        }
        return base + fail + quota - star;
      }

      /// 优先级排序：钉住 > 优先列表（按顺序）> 订阅顺序；拉黑的一律剔除
      List<String> orderByPrefs(List<String> names) {
        final result = <String>[];
        void push(String name) {
          if (names.contains(name) &&
              !prefs.isBlocked(name) &&
              !result.contains(name)) {
            result.add(name);
          }
        }

        if (pinned.isNotEmpty) push(pinned);
        for (final name in prefs.preferred) {
          push(name);
        }
        for (final name in names) {
          push(name);
        }
        return result;
      }

      /// 选这个节点的理由，直接显示在卡片上
      String whyFor(String name) {
        if (name == pinned) return '手动钉住';
        final rank = prefs.rankOf(name);
        if (rank >= 0) return '优先第 ${rank + 1} 位';
        final ms = rt.pool.delays[name] ?? 0;
        final star = prefs.isStarred(name) ? '，星标加权' : '';
        return '池内最优${ms > 0 ? ' ${ms}ms' : ''}$star';
      }

      /// 出口地区与所选节点地区是否一致。relay（FRONT 这类中转入口）与识别不出地区的
      /// 节点不参与这条判定——它们的落地地区本来就由对端决定，标红等于误报。
      bool exitMatches(InstRuntime r, String node) {
        if (r.metrics.exitNode.isEmpty || r.metrics.exitNode != node) {
          return false;
        }
        final code = r.metrics.exitCountryCode.toUpperCase();
        if (code.isEmpty) return false;
        final want = regionOf(node);
        if (want == kRegionOther || isRelayNode(node)) return true;
        return code == want;
      }

      // 自动解锁后真正用上的节点：界面要写「当前节点」，不能只写解锁了
      void noteUnlockTarget(String name) {
        if (name.isEmpty || rt.pool.autoUnlockFrom.isEmpty) return;
        rt.pool.autoUnlockTo = name;
      }

      // 1) 现在就是可用出口：快速探一次，通了就只补一次出口 IP
      //    注意：健康地址通、但出口 IP 拿不到（内核 502/节点半死）不算可用，
      //    否则卡片会显示「运行中」而用户经这个端口就是不通（真机 17892 就是这样）。
      //    出口地区与节点标称不符时**不再自动换节点**（2026-12-26 真机：一遇地区不符就切，
      //    五口互相抖动、HTTP 502 与 204 交替），只标红并重测出口——换节点由「真的不通」触发。
      if (!isNotAnExit(now) && await _probe204(inst)) {
        if (rt.metrics.exitIp.isEmpty || rt.metrics.exitNode != now) {
          await checkIp(id, silent: true, fast: true);
        }
        if (rt.metrics.exitIp.isNotEmpty) {
          final code = rt.metrics.exitCountryCode.toUpperCase();
          final want = regionOf(now).toUpperCase();
          // 用户 2026-12-30 01:27：之前这里用 exitMatches()，它额外要求
          // metrics.exitNode == now（出口 IP 必须由这个节点名测出来）。
          // 自动换节点时名字早变了、出口 IP 还是上一节点测的，于是出现
          // 「标称 HK，实际 HK：地区不一致」这种自相矛盾的红字。
          // 地区是否一致只比两边地区码；节点身份不符交给「出口待复核」那套处理。
          // 出口国家码还没查到时（ip-api 未回/限频）不能算不一致：
          // 真机 01:36 香港2 就是 code 为空被标红成「标称 HK，实际 ：地区不一致」。
          final sameRegion =
              want == kRegionOther.toUpperCase() ||
              isRelayNode(now) ||
              code.isEmpty ||
              code == want;
          final mismatch = !sameRegion;
          final prevPoolError = rt.pool.error;
          rt.pool
            ..error = mismatch
                ? '「$now」标称 $want，实际 $code：地区不一致，端口可用但地区不受控'
                : (_isMutexError(prevPoolError) ? prevPoolError : '')
            ..record(now, true);
          if (rt.pool.why.isEmpty || rt.pool.why.contains('正在逐个试')) {
            rt.pool.why = whyFor(now);
          }
          noteUnlockTarget(now);
          _egressLog(
            '$id 现状可用 node=$now exit=$code/${rt.metrics.exitIp}'
            '${mismatch ? '（地区不符，已标红）' : ''}',
          );
          notifyListeners();
          return;
        }
        _egressLog('$id 健康地址通但出口 IP 拿不到 node=$now，进入换节点');
      }

      // 2) 先让内核把 AUTO 组整组测一遍：url-test 组内部并发测全部节点，
      //    比我们一个个切过去快得多，也能一次拿到「哪些节点真的能出网」。
      //    这一阶段可能持续十几秒，卡片上要写清楚在干什么（不许留空让人以为卡死）
      rt.pool.why = '正在逐个试节点找可用出口…';
      notifyListeners();
      final alive = <MapEntry<String, int>>[];
      final relayAlive = <MapEntry<String, int>>[];
      try {
        final path =
            '/group/AUTO/delay'
            '?url=${Uri.encodeComponent(kHealthUrl)}&timeout=2500';
        // 真机 17890 实测：整组测在节点半死时能拖到 40 秒以上，巡检就被自己饿死了。
        // 15 秒拿不到就先按已知顺序逐个试，不能让界面一直停在「正在逐个试」。
        final data = await KernelApi.request(inst, path, timeoutMs: 15000);
        data?.forEach((key, value) {
          final ms = value is num ? value.toInt() : 0;
          if (ms <= 0 || isNotAnExit(key) || isFakeRow(key)) return;
          (isRelayNode(key) ? relayAlive : alive).add(MapEntry(key, ms));
        });
      } catch (_) {
        // 整组测超时/全不通：继续用逐个试的兜底
      }
      _egressLog(
        '$id 组测: 直出 ${alive.length} 个可用 / relay ${relayAlive.length} 个'
        '，当前 now=$now',
      );
      // 排序口径：优先列表里的节点按列表顺序排前面，其余按评分（延迟+失败率+配额-星标）
      int prefRank(String name) {
        final rank = prefs.rankOf(name);
        return rank < 0 ? 9999 : rank;
      }

      alive.sort((a, b) {
        final ra = prefRank(a.key);
        final rb = prefRank(b.key);
        if (ra != rb) return ra.compareTo(rb);
        return scoreOf(a.key).compareTo(scoreOf(b.key));
      });

      /// 能出网、但标称地区与出口不符的节点：兜底阶段优先用它们，避免重复切换
      final mismatchOk = <String>[];

      /// 切过去以后要三件事同时成立才算「这个端口通了」：
      /// ①健康地址通 ②出口 IP 拿到 ③出口地区与节点地区一致（relay 除外）。
      /// 地区不一致的节点记进 mismatchOk（不吃 dead）：它其实是能出网的，
      /// 只是标称地区与落地不符，留给「可用性优先兜底」用，免得白试一遍。
      Future<bool> adopt(String node) async {
        // 互斥开启时，其它运行端口正在用的节点（或已知落到同一出口 IP 的节点）直接跳过
        if (store.egressMutex) {
          final occNodes = _mutexOccupiedNodes(exceptId: id);
          final colNodes = _mutexCollidingNodes(
            _mutexOccupiedIps(exceptId: id),
            exceptId: id,
          );
          if (occNodes.contains(node) || colNodes.contains(node)) {
            _egressLog('$id 跳过「$node」：节点/出口已被其它端口占用（互斥）');
            return false;
          }
        }
        // _measureViaPort 内部已经按 204 确认过一次「经本端口真能出网」，
        // 这里不再重复 probe（每个节点多花 1-3 秒，14 个节点就是几十秒的额外中断）。
        if (await _measureViaPort(inst, rt, node, timeoutMs: 2500) <= 0) {
          _egressLog('$id 试「$node」: 健康地址不通');
          return false;
        }
        await checkIp(id, silent: true, fast: true);
        if (_mutexExitCollides(id, rt.metrics.exitIp)) {
          _egressLog('$id 试「$node」: 出口 ${rt.metrics.exitIp} 已被其它端口占用（互斥），换下一个');
          return false;
        }
        if (!exitMatches(rt, node)) {
          if (rt.metrics.exitIp.isNotEmpty) {
            mismatchOk.add(node);
          } else {
            rt.pool.dead.add(node);
          }
          _egressLog(
            '$id 试「$node」: 出口=${rt.metrics.exitCountryCode}'
            ' 与节点地区 ${regionOf(node)} 不一致，换下一个',
          );
          return false;
        }
        rt.pool
          ..error = ''
          ..node = rt.metrics.node
          ..region = regionOf(rt.metrics.node)
          ..switchedAt = DateTime.now().millisecondsSinceEpoch
          // FRONT 这类链式跳板是本机实测里唯一能出网的路，所以不禁止选它，
          // 但必须在「为什么是这个节点」里写明：出口地区由对端决定、不受地区控制。
          // 用户点名过「默认选中落在 FRONT 这类跳板上」不许静默。
          ..why =
              '${isRelayNode(rt.metrics.node) ? '兜底·跳板（出口地区不受控）· ' : ''}'
              '${whyFor(rt.metrics.node)}'
              '${rt.metrics.exitCountryCode.isEmpty ? '' : '· 出口 ${rt.metrics.exitCountryCode}'}'
          ..switchReason = '原节点「$now」不可用，已自动切到「${rt.metrics.node}」';
        noteUnlockTarget(rt.metrics.node);
        _egressLog(
          '$id 自动切到「${rt.metrics.node}」出口=${rt.metrics.exitCountryCode}'
          '/${rt.metrics.exitIp}${isRelayNode(rt.metrics.node) ? '（兜底跳板，地区不受控）' : ''}',
        );
        notifyListeners();
        return true;
      }

      var tried = 0;
      // 自检开始时的节点。探测过程必须真的切 PROXY 才能确认「经本端口能不能出网」，
      // 所以探测本身会把端口切来切去。全部试完还不行时必须切回它——
      // 否则端口会停在最后一个死节点上，下一轮重试也从死节点起步，永远救不回来。
      final origNode = now;
      // 2a) 先试组测里「直出」节点：{优先列表顺序 → 评分} 取前 4 个。
      //     真机 169 个节点、同地区十几条时，取太少会把唯一活着的节点挡在门外。
      for (final entry in alive.take(4)) {
        if (tried >= 6) break;
        tried++;
        if (await adopt(entry.key)) return;
      }
      // 2b) 直出节点全不行才用 relay（FRONT 这类中转入口）。真机上它们常常能出网，
      //     但出口地区由落地决定，所以永远排在最后，不跟用户选的地区抢。
      for (final entry in relayAlive.take(1)) {
        if (tried >= 7) break;
        tried++;
        if (await adopt(entry.key)) return;
      }

      // 3) 逐个试。**只在组测之后仍没切成功才走到这里**，且不能因为 alive 非空就跳过：
      //    真机 17891 组测出的前 3 个都死了，兜底里的 FRONT 其实能出网，却被挡在门外。
      {
        final known =
            orderByPrefs(all.where((n) => !isFakeRow(n) && n != now).toList())
              ..sort((a, b) {
                // 0) 优先列表里的节点先试（用户的明确排序）
                final ra0 = a == pinned ? 0 : prefRank(a);
                final rb0 = b == pinned ? 0 : prefRank(b);
                if (ra0 != rb0) return ra0.compareTo(rb0);
                // 1) 本次实测连不通的节点排最后，别再往死节点上撞
                final da0 = rt.pool.dead.contains(a) ? 1 : 0;
                final db0 = rt.pool.dead.contains(b) ? 1 : 0;
                if (da0 != db0) return da0.compareTo(db0);
                // 1.5) 别的端口已经从这个节点真出过网（跨实例共享）：优先试它。
                //      这是同地区多端口场景里命中率最高的一条线索，比按延迟猜准得多。
                final ha0 = _goodNodeAt.containsKey(a) ? 0 : 1;
                final hb0 = _goodNodeAt.containsKey(b) ? 0 : 1;
                if (ha0 != hb0) return ha0.compareTo(hb0);
                // 2) 上次真实出网成功的节点先试（命中率最高）
                final ga = a == rt.pool.lastGood ? 0 : 1;
                final gb = b == rt.pool.lastGood ? 0 : 1;
                if (ga != gb) return ga.compareTo(gb);
                // 3) relay/跳板放最后：出口地区不受控，只当救命兜底
                final fa = isRelayNode(a) ? 1 : 0;
                final fb = isRelayNode(b) ? 1 : 0;
                if (fa != fb) return fa.compareTo(fb);
                return scoreOf(a).compareTo(scoreOf(b));
              });
        final candidates = <String>[
          ...known.take(8),
          if (all.contains('AUTO')) 'AUTO',
          if (!isFakeRow(autoNow) && autoNow != now) autoNow,
        ];
        for (final name in candidates) {
          if (tried >= 14) break;
          tried++;
          if (name == 'AUTO') {
            if (!await _tryGroupAuto(inst, rt)) continue;
            if (!await _probe204(inst)) continue;
            await checkIp(id, silent: true, fast: true);
            if (_mutexExitCollides(id, rt.metrics.exitIp)) {
              _egressLog(
                '$id AUTO 选中「${rt.metrics.node}」出口 ${rt.metrics.exitIp} 已被其它端口占用（互斥），继续换',
              );
              continue;
            }
            // AUTO 选出来的节点同样要过「出口地区一致」这一关：
            // 真机 2026-12-26 13:55 出现 AUTO 选中「🇺🇸 免费US-07」而出口是泰国，
            // 之前这条路没有校验，卡片就会把错地区当成成功写出去（用户投诉的原样）。
            if (!exitMatches(rt, rt.metrics.node)) {
              rt.pool.dead.add(rt.metrics.node);
              _egressLog(
                '$id AUTO 选中「${rt.metrics.node}」出口='
                '${rt.metrics.exitCountryCode} 不一致，继续换',
              );
              continue;
            }
            rt.pool
              ..error = ''
              ..node = rt.metrics.node
              ..region = regionOf(rt.metrics.node)
              ..switchedAt = DateTime.now().millisecondsSinceEpoch
              ..why = whyFor(rt.metrics.node)
              ..switchReason = '原节点「$now」不可用，已交给 AUTO 组选优';
            noteUnlockTarget(rt.metrics.node);
            _egressLog(
              '$id 交给 AUTO -> ${rt.metrics.node} 出口=${rt.metrics.exitCountryCode}',
            );
            notifyListeners();
            return;
          }
          if (await adopt(name)) return;
        }
      }

      // 3.5) 兜底·可用性优先：到这一步说明「没有地区对得上的节点」，但端口不能就这么死着。
      //      用户的验收是「端口能用 + 界面不许骗人」——所以这里放宽地区校验，
      //      挑一个真能出网的节点，同时把「节点标称地区 ≠ 实际出口」写进卡片红字与 why，
      //      既不静默也不算假装成功（免费池大量节点是中转，标 US 出口 JP 是常态）。
      {
        final loose = <String>[
          ...mismatchOk,
          ...alive.map((e) => e.key),
          ...all.where((n) => !isFakeRow(n)),
        ].where((n) => !rt.pool.dead.contains(n) && n != 'AUTO').toList();
        final seen = <String>{};
        final uniq = <String>[];
        for (final n in loose) {
          if (seen.add(n)) uniq.add(n);
        }
        uniq.sort((a, b) => scoreOf(a).compareTo(scoreOf(b)));
        for (final node in uniq.take(10)) {
          if (tried >= 22) break;
          tried++;
          final fallbackMs = await _measureViaPort(
            inst,
            rt,
            node,
            timeoutMs: 2500,
          );
          if (fallbackMs == -2) {
            _egressLog('$id 兜底试「$node」: 探针地址受限，跳过判定');
            continue;
          }
          if (fallbackMs <= 0) {
            rt.pool.dead.add(node);
            _egressLog('$id 兜底试「$node」: 健康地址不通');
            continue;
          }
          await checkIp(id, silent: true, fast: true);
          if (rt.metrics.exitIp.isEmpty) {
            rt.pool.dead.add(node);
            _egressLog('$id 兜底试「$node」: 出口 IP 拿不到');
            continue;
          }
          if (_mutexExitCollides(id, rt.metrics.exitIp)) {
            _egressLog(
              '$id 兜底试「$node」: 出口 ${rt.metrics.exitIp} 已被其它端口占用（互斥），换下一个',
            );
            continue;
          }
          final tag = regionOf(node);
          final code = rt.metrics.exitCountryCode;
          final mismatch =
              tag != kRegionOther &&
              !isRelayNode(node) &&
              code.isNotEmpty &&
              code != tag;
          rt.pool
            ..node = rt.metrics.node.isEmpty ? node : rt.metrics.node
            ..region = regionOf(rt.pool.node)
            ..lastGood = rt.pool.node
            ..switchedAt = DateTime.now().millisecondsSinceEpoch
            ..switchReason = '没有地区一致的节点，已按可用性切到「${rt.pool.node}」'
            ..why = mismatch
                ? '可用性优先：「${rt.pool.node}」· 实际出口 $code'
                      '（节点标称 $tag，不一致已标红）'
                : '可用性优先：「${rt.pool.node}」· 出口 ${code.isEmpty ? '未知' : code}'
            ..error = mismatch
                ? '节点「${rt.pool.node}」标称 $tag，实际出口是 $code —— 订阅里这个节点的地区标注与落地不符，'
                      '端口现在能用但地区不可控；想要固定地区请手动选一个地区一致的节点'
                : '';
          rt.pool.record(rt.pool.node, true);
          noteUnlockTarget(rt.pool.node);
          _egressLog(
            '$id 兜底切到「${rt.pool.node}」出口=$code/${rt.metrics.exitIp}'
            '${mismatch ? '（地区不符，已标红）' : ''}',
          );
          notifyListeners();
          return;
        }
      }

      // 4) 全都不行：不留在这轮瞎切到的死节点上——把 PROXY 切回自检前的节点，
      //    然后明确报错，60 秒后自动再试。
      //    注意 why 必须一起改掉：否则卡片会同时显示「正在逐个试…」和「没有可用节点」两句矛盾话。
      if (origNode.isNotEmpty &&
          origNode != now0 &&
          all.contains(origNode) &&
          !isRelayNode(origNode)) {
        try {
          await KernelApi.request(
            inst,
            '/proxies/PROXY',
            method: 'PUT',
            body: {'name': origNode},
            timeoutMs: 5000,
          );
          rt.metrics.node = origNode;
          _egressLog('$id 全部不通，已切回自检前的「$origNode」');
        } catch (_) {}
      }
      // 全都不行：报错要能定位到「哪个地区池、试了几个」，不能只说一句「不可用」；
      // 但**不许停端口**（用户 2026-12-29 22:06）：保持最后一个节点继续跑，
      // 到用户设的「节点测延迟定时」到点再重新测，测通了自动换过去。
      final poolLabel = inst.pickKind == 'region'
          ? '${regionLabel(inst.pickValue)}池'
          : '这个端口';
      final poolCount = poolCandidates(inst).length;
      final due = nextDelayProbeAt();
      final mins = nextRetryMinutes();
      rt.pool
        ..error =
            '$poolLabel里试过 $tried 个节点都不通（候选 $poolCount 个），'
            '已拒绝连接：保持当前节点，$mins 分钟后再测延迟'
        ..why = '已试 $tried 个节点都不通，$mins 分钟后再测延迟';
      _egressLog('$id 无可用节点，试过 $tried 个（保持运行，到点再测）');
      _egressAt[id] = due;
      notifyListeners();
    } catch (err) {
      runtimeOf(id).pool.error = '检测失败：$err';
      _egressLog('$id 自检异常: $err');
      notifyListeners();
    } finally {
      _egressBusy.remove(id);
      _egressBusySince.remove(id);
    }
  }

  /// 把选择组切到 AUTO（url-test），让内核挑一个健康节点
  Future<bool> _tryGroupAuto(Instance inst, InstRuntime rt) async {
    try {
      await KernelApi.request(
        inst,
        '/proxies/PROXY',
        method: 'PUT',
        body: {'name': 'AUTO'},
        timeoutMs: 6000,
      );
      // 切到组之后组内已经选好的那个节点就是实际出口
      final data = await KernelApi.request(inst, '/proxies', timeoutMs: 3000);
      final proxies = data?['proxies'];
      if (proxies is Map) {
        final auto = proxies['AUTO'];
        if (auto is Map) {
          final picked = '${auto['now'] ?? ''}';
          if (picked.isNotEmpty) rt.metrics.node = picked;
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 让代理组里所有节点各测一次延迟（毫秒），内核把失败节点标成 timeout 值
  Future<Map<String, int>> testGroupDelay(
    String id, {
    String group = 'PROXY',
    int timeoutMs = 3000,
  }) async {
    final inst = _lookup(id);
    if (inst == null) throw StateError('实例不存在');
    final path =
        '/group/${Uri.encodeComponent(group)}/delay'
        '?url=${Uri.encodeComponent(kHealthUrl)}&timeout=$timeoutMs';
    final data = await KernelApi.request(
      inst,
      path,
      timeoutMs: timeoutMs + 8000,
    );
    final result = <String, int>{};
    data?.forEach((key, value) {
      result[key] = value is num ? value.toInt() : 0;
    });
    return result;
  }

  /// 走该实例自己的端口做一次下载测速。
  /// url 传了就只测这一个地址；不传则按设置里的测速目标依次试用，
  /// 哪个地址先拿到足够多的数据就用哪个（小响应视为被拦/被重定向，继续试下一个）。
  Future<SpeedResult> speedTest(
    String id, {
    String? url,
    int seconds = 8,
    void Function(int bytes, int millis)? onProgress,
  }) async {
    final inst = _lookup(id);
    if (inst == null) throw StateError('实例不存在');
    if (!runtimeOf(id).running) throw StateError('实例没在运行，先启动再测速');

    final custom = (url ?? '').trim();
    final targets = custom.isNotEmpty
        ? [custom]
        : store.speedTargets.where((item) => item.trim().isNotEmpty).toList();
    if (targets.isEmpty) throw StateError('没有可用的测速地址，先在测速页填一个');

    SpeedResult? best;
    var lastError = '';
    for (final target in targets) {
      // 单地址时给足时间；多地址时先各试探一小会儿，挑能出数的再继续
      final probe = targets.length == 1 || best != null;
      final budget = probe ? (seconds * 1000) : 4000;
      final got = await downloadViaPort(
        port: inst.port,
        target: target,
        budgetMs: budget,
        onProgress: onProgress,
      );
      final result = SpeedResult()
        ..bytes = got.bytes
        ..ms = got.ms
        ..mbps = got.mbps
        ..target = target;
      if (got.bytes >= 65536) {
        // 真正下到量了，就按这个地址的实测速度收工
        return result;
      }
      if (got.bytes > 0) {
        if (best == null || result.bytes > best.bytes) best = result;
        lastError = '该地址只回了 ${got.bytes} 字节（可能被拦或只是重定向）';
      } else if (got.error.isNotEmpty) {
        lastError = got.error;
      }
    }
    if (best != null) return best;
    return SpeedResult()
      ..error = lastError.isEmpty ? '没收到数据（节点可能限速或该地址被拦）' : lastError;
  }

  Future<void> setSpeedTargets(List<String> targets) async {
    final cleaned = targets
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
    store.speedTargets
      ..clear()
      ..addAll(cleaned.isEmpty ? kDefaultSpeedTargets : cleaned);
    await store.save();
    notifyListeners();
  }

  // ------------------------------------------------------------ 日志

  String readLogs(String id, {int maxLines = 200}) {
    final dir = p.join(store.instancesDir, id);
    final buffer = <String>[];
    // 内核 stdout/stderr 由启动时重定向进 core.log；core.err.log 兼容早期版本
    for (final name in ['core.log', 'core.err.log']) {
      final file = File(p.join(dir, name));
      if (!file.existsSync()) continue;
      try {
        final lines = file.readAsLinesSync();
        buffer.addAll(lines.where((line) => line.trim().isNotEmpty));
      } catch (_) {}
    }
    if (buffer.length <= maxLines) return buffer.join('\n');
    return buffer.sublist(buffer.length - maxLines).join('\n');
  }

  /// 从内核日志（core-test.log / core.log / core.err.log）取最后一条 fatal/error 行，
  /// 用于「内核起不来」时给用户看真实原因，而不是只有一句「没有就绪」。
  String _coreFatalHint(String id) {
    final dir = p.join(store.instancesDir, id);
    final text = readKernelLogText(dir);
    if (text.trim().isEmpty) return '';
    return kernelFatalLine(text);
  }

  /// 外观模式：dark / light / system
  String get themeModeName => store.themeMode;
  Future<void> setThemeMode(String mode) async {
    if (store.themeMode == mode) return;
    store.themeMode = mode;
    await store.save();
    notifyListeners();
  }

  /// 动态取色开关（跟随系统强调色）
  bool get dynamicColorEnabled => store.dynamicColor;

  Future<void> setDynamicColor(bool enabled) async {
    if (store.dynamicColor == enabled) return;
    store.dynamicColor = enabled;
    await store.save();
    notifyListeners();
  }

  Future<void> saveSettings({
    required String kernelPath,
    required int pacPort,
  }) async {
    store.kernelPath = kernelPath.trim();
    final server = _pac;
    if (server != null && server.port != pacPort) {
      await server.stop();
      final next = PacServer(server.pacLookup);
      await next.start(pacPort);
      _pac = next;
    }
    store.pacPort = _pac?.port ?? pacPort;
    await store.save();
    await refreshKernel();
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _accrueRunTime();
    unawaited(_saveRunTotals());
    clock.dispose();
    tick.dispose();
    for (final rt in runtimes.values) {
      if (rt.pid > 0) killPid(rt.pid);
    }
    _pac?.stop();
    super.dispose();
  }
}

/// 名字一看就不该当出口的东西：内置策略、策略组、链式跳板、订阅信息行。
///
/// 真机踩过的坑：订阅第一条是 `☁️ FRONT`（链式代理的入口跳板），
/// 内核默认选中它 → 端口全部返回 502，界面却显示「运行中」。
const Set<String> _kNonExitNames = {
  'DIRECT',
  'REJECT',
  'REJECT-DROP',
  'COMPATIBLE',
  'PASS',
  'PASS-RULE',
  'GLOBAL',
  'PROXY',
  'AUTO',
};

const List<String> _kInfoWords = [
  '剩余流量',
  '到期',
  '套餐',
  '官网',
  '网址',
  '重置',
  '订阅',
  '过期',
  '客服',
  '群组',
  '购买',
];

/// 这个节点名是否不能作为出口（跳板/内置/信息行）
bool isNotAnExit(String name) {
  final n = name.trim();
  if (n.isEmpty) return true;
  if (_kNonExitNames.contains(n.toUpperCase())) return true;
  // FRONT 一类链式跳板**不算非出口**：本机实测 17891/17893 唯一能出网的路就是它。
  // 以前在这里一刀切排除，结果是「AUTO 明明能出网，自检却判死并报没有可用节点」。
  for (final word in _kInfoWords) {
    if (n.contains(word)) return true;
  }
  return false;
}

/// 只挡「不是节点」的行（信息行/内置策略），不挡跳板。
/// 自动兜底时要用它：本机实测有些订阅的可用出口恰恰是 FRONT 这条链式跳板
/// （17893 就是 AUTO 落到 FRONT 才通的），把跳板一律排除会漏掉唯一可用的路。
bool isFakeRow(String name) {
  final n = name.trim();
  if (n.isEmpty) return true;
  if (_kNonExitNames.contains(n.toUpperCase())) return true;
  for (final word in _kInfoWords) {
    if (n.contains(word)) return true;
  }
  return false;
}

/// relay / 中转入口：能出网，但**落地地区由对端决定**，名字里没有地区语义。
/// 真机踩过：17891/17893 的 PROXY 停在「☁️ FRONT」，卡片选中的是它、
/// 出口却是别的地区，用户判定「选中节点和出口对不上」。
/// 处理口径：不当成死节点排除（它们常常是唯一出路），但排序永远最后，
/// 且不参与「出口地区 == 节点地区」这条一致性判定。
bool isRelayNode(String name) {
  final n = name.toUpperCase();
  if (n.contains('FRONT') || n.contains('RELAY')) return true;
  for (final word in const ['中转', '前置', '入口', '落地', '跳板']) {
    if (name.contains(word)) return true;
  }
  return false;
}

/// 批量重测的单口状态（用户 2026-12-28 追加需求）。
/// status：queued 排队 / probing 正在经本端口实测 / ok 实测通 / fail 实测失败
/// / skipped 未启动不在范围 / idle 被取消未测（保持原状态）。
class PortRetestState {
  PortRetestState({this.status = 'queued', this.error = ''});

  String status;
  String ip = '';
  String place = '';
  int ms = 0;
  String node = '';
  String error = '';

  bool get running => status == 'queued' || status == 'probing';
  bool get failed => status == 'fail';
}
