/// 内核相关的底层操作：找内核、起进程、调 REST、走端口查出口 IP。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import 'models.dart';
import 'geodata.dart';

/// 找内核：设置里的自定义路径 > 程序目录 bin/ > 程序目录 > PATH
String? resolveKernelPath(String custom) {
  final trimmed = custom.trim();
  if (trimmed.isNotEmpty) {
    return File(trimmed).existsSync() ? trimmed : null;
  }
  final exeDir = File(Platform.resolvedExecutable).parent.path;
  for (final candidate in [
    p.join(exeDir, 'bin', 'mihomo.exe'),
    p.join(exeDir, 'mihomo.exe'),
    p.join(Directory.current.path, 'bin', 'mihomo.exe'),
  ]) {
    if (File(candidate).existsSync()) return candidate;
  }
  final pathEnv = Platform.environment['PATH'] ?? '';
  for (final dir in pathEnv.split(';')) {
    if (dir.trim().isEmpty) continue;
    final candidate = p.join(dir.trim(), 'mihomo.exe');
    if (File(candidate).existsSync()) return candidate;
  }
  return null;
}

// ---------------------------------------------------------------- kill

final DynamicLibrary _kernel32 = DynamicLibrary.open('kernel32.dll');
final int Function(int, int, int) _openProcess = _kernel32
    .lookupFunction<
      IntPtr Function(Uint32, Int32, Uint32),
      int Function(int, int, int)
    >('OpenProcess');
final int Function(int, int) _terminateProcess = _kernel32
    .lookupFunction<Int32 Function(IntPtr, Uint32), int Function(int, int)>(
      'TerminateProcess',
    );
final int Function(int) _closeHandle = _kernel32
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
final int Function(int, int) _waitForSingleObject = _kernel32
    .lookupFunction<Uint32 Function(IntPtr, Uint32), int Function(int, int)>(
      'WaitForSingleObject',
    );

/// 直接 TerminateProcess，不走 taskkill —— 后者会闪一个控制台窗口。
///
/// 硬规矩（血泪教训）：**只许杀本应用自己 spawn 出来、PID 记在自己账上的进程**。
/// 绝不允许按进程名匹配（`mihomo`）去杀：本机同时跑着 Clash Verge 的
/// `verge-mihomo`，按名字匹配会把它一起杀掉，导致用户网络整体断掉。
/// 所有调用点必须传 [_child] 记录的 pid，而不是从进程列表里搜名字。
void killPid(int pid) {
  if (pid <= 0) return;
  const processTerminate = 0x0001;
  final handle = _openProcess(processTerminate, 0, pid);
  if (handle == 0) return;
  try {
    _terminateProcess(handle, 1);
  } finally {
    _closeHandle(handle);
  }
}

/// 这个 PID 还活着吗（只查自己记下的 PID，不按名字猜进程）。
/// 界面状态要和真实进程对齐：内核自己崩了不能还显示「运行中 4/4」。
bool isPidAlive(int pid) {
  if (pid <= 0) return false;
  const synchronize = 0x00100000;
  const waitTimeout = 0x00000102;
  final handle = _openProcess(synchronize, 0, pid);
  if (handle == 0) return false;
  try {
    final code = _waitForSingleObject(handle, 0);
    if (code == waitTimeout) return true;
    return false; // 已退出（0 = 有信号）
  } finally {
    _closeHandle(handle);
  }
}

// ---------------------------------------------------------------- spawn

final class _STARTUPINFOW extends Struct {
  @Uint32()
  external int cb;
  external Pointer<Utf16> lpReserved;
  external Pointer<Utf16> lpDesktop;
  external Pointer<Utf16> lpTitle;
  @Uint32()
  external int dwX;
  @Uint32()
  external int dwY;
  @Uint32()
  external int dwXSize;
  @Uint32()
  external int dwYSize;
  @Uint32()
  external int dwXCountChars;
  @Uint32()
  external int dwYCountChars;
  @Uint32()
  external int dwFillAttribute;
  @Uint32()
  external int dwFlags;
  @Uint16()
  external int wShowWindow;
  @Uint16()
  external int cbReserved2;
  external Pointer<Uint8> lpReserved2;
  external Pointer<Void> hStdInput;
  external Pointer<Void> hStdOutput;
  external Pointer<Void> hStdError;
}

final class _PROCESSINFORMATION extends Struct {
  external Pointer<Void> hProcess;
  external Pointer<Void> hThread;
  @Uint32()
  external int dwProcessId;
  @Uint32()
  external int dwThreadId;
}

final int Function(
  Pointer<Utf16>,
  Pointer<Utf16>,
  Pointer<Void>,
  Pointer<Void>,
  int,
  int,
  Pointer<Void>,
  Pointer<Utf16>,
  Pointer<_STARTUPINFOW>,
  Pointer<_PROCESSINFORMATION>,
)
_createProcessW = _kernel32
    .lookupFunction<
      Int32 Function(
        Pointer<Utf16>,
        Pointer<Utf16>,
        Pointer<Void>,
        Pointer<Void>,
        Int32,
        Uint32,
        Pointer<Void>,
        Pointer<Utf16>,
        Pointer<_STARTUPINFOW>,
        Pointer<_PROCESSINFORMATION>,
      ),
      int Function(
        Pointer<Utf16>,
        Pointer<Utf16>,
        Pointer<Void>,
        Pointer<Void>,
        int,
        int,
        Pointer<Void>,
        Pointer<Utf16>,
        Pointer<_STARTUPINFOW>,
        Pointer<_PROCESSINFORMATION>,
      )
    >('CreateProcessW');

final int Function() _getLastError = _kernel32
    .lookupFunction<Uint32 Function(), int Function()>('GetLastError');

/// 打开一个可被子进程继承的日志文件句柄
final int Function(
  Pointer<Utf16>,
  int,
  int,
  Pointer<_SECURITYATTRIBUTES>,
  int,
  int,
  int,
)
_createFileW = _kernel32
    .lookupFunction<
      IntPtr Function(
        Pointer<Utf16>,
        Uint32,
        Uint32,
        Pointer<_SECURITYATTRIBUTES>,
        Uint32,
        Uint32,
        IntPtr,
      ),
      int Function(
        Pointer<Utf16>,
        int,
        int,
        Pointer<_SECURITYATTRIBUTES>,
        int,
        int,
        int,
      )
    >('CreateFileW');

final class _SECURITYATTRIBUTES extends Struct {
  @Uint32()
  external int nLength;
  external Pointer<Void> lpSecurityDescriptor;
  @Int32()
  external int bInheritHandle;
}

const int _createNoWindow = 0x08000000;
const int _startfUseShowWindow = 0x00000001;
const int _startfUseStdHandles = 0x00000100;
const int _swHide = 0;
const int _genericWrite = 0x40000000;
const int _fileShareReadWrite = 0x00000003;
const int _createAlways = 2;
const int _fileAttributeNormal = 0x80;

String _quote(String value) => '"$value"';

/// 用 CreateProcessW + CREATE_NO_WINDOW 拉起内核：不弹黑框、能拿到真实 PID。
/// 传了 [logPath] 就把内核的 stdout/stderr 重定向进这个文件（继承句柄），
/// 这样内核日志一定落盘，也不会因为标准句柄无效而卡住。
Future<int> spawnKernelHidden({
  required String exe,
  required List<String> args,
  required String workingDir,
  String? logPath,
}) async {
  final exePtr = exe.toNativeUtf16();
  // 参数之间必须有空格：join() 默认分隔符是空串，拼出来的命令行会变成
  // "mihomo.exe""-d""dir"…，Windows 解析时整串吃掉，内核收不到 -f，
  // 于是去读 %USERPROFILE%\.config\mihomo\config.yaml（用户自己那份），
  // 表现就是：进程起来了，但 all 实例都监听 7890、控制口也连不上。
  final cmdPtr = ([_quote(exe), ...args.map(_quote)].join(' ')).toNativeUtf16();
  final dirPtr = workingDir.toNativeUtf16();
  final startup = calloc<_STARTUPINFOW>();
  final info = calloc<_PROCESSINFORMATION>();
  final sa = calloc<_SECURITYATTRIBUTES>();
  Pointer<Utf16> logPtr = nullptr;
  var logHandle = 0;
  try {
    startup.ref.cb = sizeOf<_STARTUPINFOW>();
    startup.ref.wShowWindow = _swHide;
    var flags = _startfUseShowWindow;
    if (logPath != null && logPath.trim().isNotEmpty) {
      sa.ref
        ..nLength = sizeOf<_SECURITYATTRIBUTES>()
        ..lpSecurityDescriptor = nullptr
        ..bInheritHandle = 1;
      logPtr = logPath.toNativeUtf16();
      logHandle = _createFileW(
        logPtr,
        _genericWrite,
        _fileShareReadWrite,
        sa,
        _createAlways,
        _fileAttributeNormal,
        0,
      );
      if (logHandle == -1) {
        throw StateError('内核日志文件打不开（错误码 ${_getLastError()}）');
      }
      flags |= _startfUseStdHandles;
      startup.ref
        ..hStdOutput = Pointer<Void>.fromAddress(logHandle)
        ..hStdError = Pointer<Void>.fromAddress(logHandle);
    }
    startup.ref.dwFlags = flags;
    final ok = _createProcessW(
      exePtr,
      cmdPtr,
      nullptr,
      nullptr,
      logHandle != 0 ? 1 : 0,
      _createNoWindow,
      nullptr,
      dirPtr,
      startup,
      info,
    );
    if (ok == 0) {
      throw StateError('内核启动失败（CreateProcess 错误码 ${_getLastError()}）');
    }
    final pid = info.ref.dwProcessId;
    _closeHandle(info.ref.hProcess.address);
    _closeHandle(info.ref.hThread.address);
    if (pid <= 0) throw StateError('内核启动失败（没有拿到进程 ID）');
    return pid;
  } finally {
    if (logHandle != 0) _closeHandle(logHandle);
    if (logPtr != nullptr) calloc.free(logPtr);
    calloc.free(exePtr);
    calloc.free(cmdPtr);
    calloc.free(dirPtr);
    calloc.free(startup);
    calloc.free(info);
    calloc.free(sa);
  }
}

// ---------------------------------------------------------------- REST

/// 配置自检结果：ok 为 true 时 message 是空串，false 时是内核的原话
class KernelConfigTest {
  const KernelConfigTest({required this.ok, required this.message});

  final bool ok;
  final String message;
}

class KernelApi {
  /// 调内核的 external-controller（只走直连，不受任何代理影响）
  static Future<Map<String, dynamic>?> request(
    Instance inst,
    String path, {
    String method = 'GET',
    Map<String, dynamic>? body,
    int timeoutMs = 3000,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = Duration(milliseconds: timeoutMs);
    // 控制口必须**强制直连**：dart 的 HttpClient 默认吃系统代理（Windows WinINet），
    // 本机同时开着 Clash Verge / PAC 时，连 127.0.0.1 的控制口请求会被塞进别人的代理，
    // 表现就是「偶发 /proxies 超时 → 连判 3 次 → 界面全变已停止，内核其实好好在跑」。
    client.findProxy = (uri) => 'DIRECT';
    try {
      // 每一步都夹死超时：真机 17890 出现过「内核接了 TCP 却一直不回响应」，
      // 调用方的 openUrl 永远等下去，整个自检任务被这一个 await 卡死。
      final req = await client
          .openUrl(method, Uri.parse('http://127.0.0.1:${inst.ctrlPort}$path'))
          .timeout(Duration(milliseconds: timeoutMs + 1000));
      req.headers.set('Authorization', 'Bearer ${inst.secret}');
      if (body != null) {
        final payload = utf8.encode(jsonEncode(body));
        req.headers.contentType = ContentType.json;
        req.headers.contentLength = payload.length;
        req.add(payload);
      }
      final res = await req.close().timeout(Duration(milliseconds: timeoutMs));
      // 读正文也必须带超时：真机上出现过内核把 /proxies 的响应写到一半就断流，
      // join() 永久挂住，调用方的自检任务（_egressBusy）被这一个 await 卡死，
      // 之后该实例再也不会自检——界面就一直停在「正在逐个试节点…」。
      final text = await res
          .transform(utf8.decoder)
          .join()
          .timeout(Duration(milliseconds: timeoutMs + 2000));
      if (res.statusCode >= 400) {
        throw StateError(
          '内核返回 ${res.statusCode}: ${text.length > 120 ? text.substring(0, 120) : text}',
        );
      }
      if (text.isEmpty) return null;
      final decoded = jsonDecode(text);
      return decoded is Map<String, dynamic> ? decoded : null;
    } finally {
      client.close(force: true);
    }
  }

  /// 配置自检（`mihomo -t`）：起内核之前先把「配置根本加载不了」这件事抓出来。
  ///
  /// 真机 2026-12-29：GeoSite.dat 是半截文件，内核启动 0.2 秒就 fatal 退出，
  /// 界面只能等满 15 秒说一句「内核在 15 秒内没有就绪」。现在先自检，
  /// 把内核自己的原话（例如 `list gfw not found in GeoSite.dat`）直接抛给用户。
  static Future<KernelConfigTest> testConfig({
    required String exe,
    required String dir,
    required String configPath,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final logPath = p.join(dir, 'core-test.log');
    try {
      final old = File(logPath);
      if (old.existsSync()) old.deleteSync();
    } catch (_) {}
    int pid;
    try {
      pid = await spawnKernelHidden(
        exe: exe,
        args: ['-d', dir, '-f', configPath, '-t'],
        workingDir: dir,
        logPath: logPath,
      );
    } catch (err) {
      return KernelConfigTest(ok: false, message: '配置自检起不来：$err');
    }
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline) && isPidAlive(pid)) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    if (isPidAlive(pid)) {
      // 只杀自己刚 spawn 的这个 PID
      killPid(pid);
      return KernelConfigTest(
        ok: false,
        message: '配置自检 ${timeout.inSeconds} 秒没结束（内核可能卡在读规则集/下载数据）',
      );
    }
    var text = '';
    try {
      text = utf8.decode(File(logPath).readAsBytesSync(), allowMalformed: true);
    } catch (_) {}
    if (text.contains('test is successful')) {
      return const KernelConfigTest(ok: true, message: '');
    }
    final line = kernelFatalLine(text);
    return KernelConfigTest(
      ok: false,
      message: line.isEmpty ? '配置自检失败（内核没有留下错误行）' : line,
    );
  }

  /// 等内核控制端口就绪（最多 15 秒）
  static Future<void> waitReady(
    Instance inst, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      try {
        await request(inst, '/version', timeoutMs: 1500);
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
    throw StateError('内核在 ${timeout.inSeconds} 秒内没有就绪');
  }

  /// 走某个实例的端口发请求（用于取出口 IP）
  static Future<String> fetchViaProxy(
    int port,
    String url, {
    int timeoutMs = 8000,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = Duration(milliseconds: timeoutMs);
    client.findProxy = (uri) => 'PROXY 127.0.0.1:$port';
    try {
      final req = await client
          .getUrl(Uri.parse(url))
          .timeout(Duration(milliseconds: timeoutMs));
      req.headers.set('User-Agent', 'EgressNest/1.0');
      final res = await req.close().timeout(Duration(milliseconds: timeoutMs));
      final text = await res
          .transform(utf8.decoder)
          .join()
          .timeout(Duration(milliseconds: timeoutMs));
      if (res.statusCode >= 400) throw StateError('HTTP ${res.statusCode}');
      return text;
    } on TimeoutException {
      throw StateError('隧道无响应（节点可能已失效）');
    } finally {
      client.close(force: true);
    }
  }

  /// 经端口取出口 IP：**每次起一个全新 curl 进程**。
  ///
  /// 用户实机反馈（2026-12-27）：单端口切了节点，出口 IP 一直不更新。
  /// 根因是探针连接被复用/被内核缓存在旧隧道上——切节点后内核里老连接还在，
  /// 同一个探针地址走老连接就永远是旧出口。curl 每次新起进程、带
  /// `Connection: close`，内核只能按**当前的 PROXY.now** 重新选路，测出来才是真出口。
  static Future<String> fetchExitIp(
    int port,
    String url, {
    int timeoutMs = 8000,
  }) async {
    final exe = _curlPath();
    if (exe == null) return fetchViaProxy(port, url, timeoutMs: timeoutMs);
    final secs = (timeoutMs / 1000).ceil();
    try {
      final out = await Process.run(
        exe,
        [
          '-s',
          '--fail-with-body',
          '-m',
          '$secs',
          '-x',
          'http://127.0.0.1:$port',
          '-H',
          'Connection: close',
          '-H',
          'Cache-Control: no-cache',
          '-A',
          'EgressNest/1.0',
          url,
        ],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(Duration(milliseconds: timeoutMs + 3000));
      final text = (out.stdout as String).trim();
      if (out.exitCode != 0 && text.isEmpty) {
        final err = (out.stderr as String).trim();
        throw StateError(err.isEmpty ? 'curl 退出码 ${out.exitCode}' : err);
      }
      if (text.isEmpty) throw StateError('返回内容为空');
      return text;
    } on ProcessException {
      return fetchViaProxy(port, url, timeoutMs: timeoutMs);
    }
  }

  /// 按指定出口 IP 查归属信息（运营商 / ASN / 机房住宅判定），经同一端口出网。
  ///
  /// 用于：出口 IP 是从兜底裸 IP 源拿到的（没有运营商字段），或在多实例端口上
  /// 给某个实例补归属。查不到（status=fail / 429 / 网络失败）返回 null，
  /// 界面显示「类型未知」，不猜。
  static Future<IpOrgInfo?> fetchIpOrg(
    int port,
    String ip, {
    int timeoutMs = 6000,
  }) async {
    if (ip.trim().isEmpty) return null;
    final url =
        'http://ip-api.com/json/${Uri.encodeComponent(ip.trim())}'
        '?fields=status,isp,org,as,hosting,proxy,mobile&lang=zh-CN';
    final body = await fetchExitIp(port, url, timeoutMs: timeoutMs);
    final decoded = jsonDecode(body);
    if (decoded is! Map) return null;
    if ('${decoded['status'] ?? ''}' != 'success') return null;
    return IpOrgInfo.fromJson(decoded);
  }

  /// 经某个端口测一个站点的连通性（仪表盘「站点连通性」用）
  ///
  /// 真机 2026-12-26 21:32 复现到**假红**：界面 9 个站点全「不通 · 9000ms」，
  /// 而同一时刻同一端口 curl 逐个 1.4–2.7 秒就 200。原因是旧实现用
  /// `HttpClient.findProxy` 走代理，https 要 CONNECT 隧道时请求没真正落到端口上，
  /// 全部卡到超时；`curl` 走同一个端口却完全正常。
  ///
  /// 所以改成：**优先用系统自带的 curl.exe 经该端口实测**（与用户拿真实客户端验证的口径一致），
  /// 只有找不到 curl 时才回落到 HttpClient。
  /// 判据不变：拿到 HTTP 状态行就算通（4xx 也算，说明 DNS/TLS/出口都通了），5xx 不算通。
  /// 站点耗时（用户 2026-12-28 00:11 定版）：
  /// 冷启第一枪只当参考；判据看**热连接的两次**（取中位数），
  /// 避免把「冷启慢」误判成「不通」（Gemini 曾 6072ms 被判不通、下一枪 1805ms 通）。
  /// 注意口径：这是「经本端口 DNS + TLS + HTTPS 首字节」的全程耗时，
  /// 和节点行上「到节点服务器的 TCP 敲门延迟」不是一回事，不许混成一个数。
  static Future<SiteProbeResult> probeSite(
    int port,
    SiteProbe site, {
    int timeoutMs = 15000,
  }) async {
    final cold = await probeSiteOnce(port, site, timeoutMs: timeoutMs);
    final warm = <SiteProbeResult>[];
    for (var i = 0; i < 2; i++) {
      warm.add(await probeSiteOnce(port, site, timeoutMs: timeoutMs));
      // 两枪都失败就不再浪费一枪；第一枪就成功也仍要第二枪拿热值
    }
    final warmOk = warm.where((r) => r.ok).toList();
    final base = SiteProbeResult(
      site: site,
      ok: warmOk.isNotEmpty || cold.ok,
      ms: 0,
      status: 0,
      error: '',
    );
    if (warmOk.isNotEmpty) {
      final sorted = warmOk.map((r) => r.ms).toList()..sort();
      final median = sorted[sorted.length ~/ 2];
      return SiteProbeResult(
        site: site,
        ok: true,
        ms: median,
        status: warmOk.last.status,
        coldMs: cold.ms,
      );
    }
    if (cold.ok) {
      return SiteProbeResult(
        site: site,
        ok: true,
        ms: cold.ms,
        status: cold.status,
        coldMs: cold.ms,
        error: '冷启这一枪通、热连接两枪都没通（不稳定）',
      );
    }
    return SiteProbeResult(
      site: site,
      ok: false,
      ms: cold.ms,
      status: cold.status,
      coldMs: cold.ms,
      error: cold.error.isNotEmpty
          ? cold.error
          : (warm.last.error.isNotEmpty ? warm.last.error : base.error),
    );
  }

  /// 单枪探测：优先 curl 经端口实测，没有 curl 才回落 HttpClient
  static Future<SiteProbeResult> probeSiteOnce(
    int port,
    SiteProbe site, {
    int timeoutMs = 15000,
  }) async {
    final viaCurl = await _probeSiteWithCurl(port, site, timeoutMs);
    if (viaCurl != null) return viaCurl;
    return _probeSiteWithHttpClient(port, site, timeoutMs);
  }

  /// 系统自带 curl 的位置（Windows 10 1803+ 都在 System32）；找不到返回 null
  static String? _curlPath() {
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final full = '$root\\System32\\curl.exe';
    if (File(full).existsSync()) return full;
    return null;
  }

  static Future<SiteProbeResult?> _probeSiteWithCurl(
    int port,
    SiteProbe site,
    int timeoutMs,
  ) async {
    final exe = _curlPath();
    if (exe == null) return null;
    final watch = Stopwatch()..start();
    final secs = (timeoutMs / 1000).ceil();
    try {
      final out = await Process.run(
        exe,
        [
          '-s',
          '-o',
          'NUL',
          '-m',
          '$secs',
          '-x',
          'http://127.0.0.1:$port',
          '-A',
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) EgressNest/1.0',
          '-w',
          '%{http_code}|%{time_total}',
          site.url,
        ],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(Duration(milliseconds: timeoutMs + 4000));
      watch.stop();
      final text = (out.stdout as String).trim();
      final bits = text.split('|');
      final code = int.tryParse(bits.isNotEmpty ? bits[0] : '') ?? 0;
      final exit = out.exitCode;
      if (code >= 100 && code < 500) {
        return SiteProbeResult(
          site: site,
          ok: true,
          ms: watch.elapsedMilliseconds,
          status: code,
        );
      }
      if (code >= 500) {
        return SiteProbeResult(
          site: site,
          ok: false,
          ms: watch.elapsedMilliseconds,
          status: code,
          error: 'HTTP $code，出口或链路被拒',
        );
      }
      return SiteProbeResult(
        site: site,
        ok: false,
        ms: watch.elapsedMilliseconds,
        error: _curlReason(exit, out.stderr as String),
      );
    } catch (err) {
      watch.stop();
      return SiteProbeResult(
        site: site,
        ok: false,
        ms: watch.elapsedMilliseconds,
        error: '调用 curl 失败：${_shortText(err)}',
      );
    }
  }

  /// curl 退出码翻成人话（28 超时、7 连不上、35 TLS…）
  static String _curlReason(int exit, String stderr) {
    switch (exit) {
      case 28:
        return '超时（节点到站点没在限定时间内响应）';
      case 7:
        return '连不上代理端口（实例没在跑？）';
      case 35:
        return 'TLS 握手失败（节点到站点的 443 不通）';
      case 52:
        return '空响应（节点把连接掐了）';
      case 56:
        return '连接被重置（节点可能失效）';
      case 60:
        return '站点证书校验失败';
      case 6:
        return '域名解析失败';
    }
    final tail = stderr.trim();
    final first = tail.split('\n').first;
    return first.isEmpty ? 'curl 退出码 $exit' : _shortText(first);
  }

  static String _shortText(Object text) {
    final t = text.toString().replaceAll('\n', ' ').trim();
    return t.length > 80 ? '${t.substring(0, 80)}…' : t;
  }

  /// 没有 curl 时才会用到：旧的 HttpClient 路径（保留作降级）
  static Future<SiteProbeResult> _probeSiteWithHttpClient(
    int port,
    SiteProbe site,
    int timeoutMs,
  ) async {
    final watch = Stopwatch()..start();
    HttpClient? client;
    try {
      client = HttpClient()
        ..connectionTimeout = Duration(milliseconds: timeoutMs);
      client.findProxy = (uri) => 'PROXY 127.0.0.1:$port';
      client.userAgent =
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) EgressNest/1.0';
      final req = await client
          .getUrl(Uri.parse(site.url))
          .timeout(Duration(milliseconds: timeoutMs));
      req.followRedirects = false;
      final res = await req.close().timeout(Duration(milliseconds: timeoutMs));
      watch.stop();
      final code = res.statusCode;
      unawaited(res.drain<void>().catchError((_) {}));
      if (code >= 500) {
        return SiteProbeResult(
          site: site,
          ok: false,
          ms: watch.elapsedMilliseconds,
          status: code,
          error: 'HTTP $code，出口或链路被拒',
        );
      }
      return SiteProbeResult(
        site: site,
        ok: true,
        ms: watch.elapsedMilliseconds,
        status: code,
      );
    } catch (err) {
      watch.stop();
      return SiteProbeResult(
        site: site,
        ok: false,
        ms: watch.elapsedMilliseconds,
        error: _probeError(err),
      );
    } finally {
      client?.close(force: true);
    }
  }

  /// 把探测异常翻成人话（不要把整段 Dart 异常堆到界面上）
  static String _probeError(Object err) {
    if (err is TimeoutException)
      return '超时（${err.duration?.inSeconds ?? 0} 秒无响应）';
    if (err is SocketException) {
      final text = err.osError?.message ?? err.message;
      if (text.isEmpty) return '连接被拒绝或重置';
      if (text.contains('refused')) return '连接被拒绝（端口没在听？）';
      if (text.contains('reset')) return '连接被重置（节点可能失效）';
      return text;
    }
    if (err is HandshakeException) return 'TLS 握手失败';
    final text = err.toString();
    return text.length > 90 ? '${text.substring(0, 90)}…' : text;
  }

  /// 从任意文本里抠出第一个 IPv4 / IPv6
  static String extractIp(String text) {
    final v4 = RegExp(r'\b\d{1,3}(?:\.\d{1,3}){3}\b').firstMatch(text);
    if (v4 != null) return v4.group(0)!;
    final v6 = RegExp(r'\b(?:[0-9a-fA-F]{1,4}:){4,7}[0-9a-fA-F]{1,4}\b')
        .firstMatch(text);
    return v6?.group(0) ?? '';
  }
}

/// 出口 IP 探测源，按顺序试，命中一个就停
/// 第一个源同时给出国家与两位国家码（ip-api 的行模式，lang=zh-CN 出中文国名），
/// 后面几个只给 IP，用于它失败时兜底。
/// 用户 2026-12-28：再加 isp/org/as/hosting/proxy/mobile，一次拿回「机房 / 住宅 / 移动网络」判定。
const List<String> kIpEndpoints = [
  'http://ip-api.com/json/?fields=status,query,country,countryCode,isp,org,as,hosting,proxy,mobile&lang=zh-CN',
  // 纯 http 的裸 IP 源：部分节点 https 443 被限速/掐断，只留 https 源会探测失败
  'http://members.3322.org/dyndns/getip',
  'http://ip.3322.net',
  'http://checkip.amazonaws.com',
  'https://api.ipify.org',
  'https://ipinfo.io/ip',
  'https://api.ip.sb/ip',
];

/// 出口 IP 的归属信息（ip-api 标注）：运营商 / ASN / 机房·住宅·移动判定。
/// 只照数据库字段判，字段缺失就「类型未知」，不靠名字猜。
class IpOrgInfo {
  const IpOrgInfo({
    this.isp = '',
    this.org = '',
    this.asn = '',
    this.hosting = false,
    this.proxy = false,
    this.mobile = false,
  });

  final String isp;
  final String org;

  /// `as` 字段原文，形如 `AS13335 Cloudflare, Inc.`
  final String asn;
  final bool hosting;
  final bool proxy;
  final bool mobile;

  bool get known => isp.isNotEmpty || org.isNotEmpty || asn.isNotEmpty;

  /// 运营商名：ISP 优先，其次 org
  String get operator => isp.isNotEmpty ? isp : org;

  /// 类型判定顺序：机房 > 移动网络 > 住宅（有运营商名）；都没有就类型未知
  String get kind {
    if (hosting) return '机房';
    if (mobile) return '移动网络';
    if (isp.isNotEmpty || org.isNotEmpty) return '住宅';
    return '类型未知';
  }

  static IpOrgInfo? fromJson(Map<dynamic, dynamic> map) {
    String text(Object? v) => v is String ? v.trim() : '';
    bool flag(Object? v) => v == true || '${v ?? ''}'.toLowerCase() == 'true';
    final info = IpOrgInfo(
      isp: text(map['isp']),
      org: text(map['org']),
      asn: text(map['as']),
      hosting: flag(map['hosting']),
      proxy: flag(map['proxy']),
      mobile: flag(map['mobile']),
    );
    return info.known ? info : null;
  }
}

/// 仪表盘「站点连通性」要逐个测的站点（顺序即界面显示顺序）
class SiteProbe {
  const SiteProbe(this.name, this.url);

  final String name;
  final String url;
}

const List<SiteProbe> kSiteProbes = [
  SiteProbe('YouTube', 'https://www.youtube.com/'),
  SiteProbe('X', 'https://x.com/'),
  SiteProbe('GitHub', 'https://github.com/'),
  SiteProbe('Google', 'https://www.google.com/generate_204'),
  SiteProbe('Muse', 'https://muse.ai/'),
  SiteProbe('Gemini', 'https://gemini.google.com/'),
  SiteProbe('Claude', 'https://claude.ai/'),
  SiteProbe('ChatGPT', 'https://chatgpt.com/'),
  SiteProbe('Netflix', 'https://www.netflix.com/'),
];

/// 单个站点的探测结果（不通时必须带原因，不许静默显示成绿灯）
class SiteProbeResult {
  const SiteProbeResult({
    required this.site,
    required this.ok,
    required this.ms,
    this.status = 0,
    this.error = '',
    this.coldMs = 0,
  });

  final SiteProbe site;
  final bool ok;

  /// 热连接中位数（口径：经本端口 DNS + TLS + HTTPS 首字节全程耗时）
  final int ms;
  final int status;
  final String error;

  /// 冷启第一枪的耗时，只作参考，不参与判通
  final int coldMs;
}

/// 一次出口 IP 探测的结果：IP + 国家名 + 两位国家码（有就带运营商/ASN/类型）
class IpProbe {
  const IpProbe(
    this.ip, {
    this.country = '',
    this.countryCode = '',
    this.org,
  });

  final String ip;
  final String country;
  final String countryCode;

  /// ip-api 的运营商/ASN/机房住宅判定；裸 IP 源没有，为 null（界面上显示「类型未知」）
  final IpOrgInfo? org;

  static IpProbe parse(String text) {
    final raw = text.trim();
    // ip-api 的 json 模式（用户 2026-12-28：带 isp/org/as/hosting/proxy/mobile）
    if (raw.startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final ip = '${decoded['query'] ?? ''}'.trim();
          final status = '${decoded['status'] ?? ''}';
          if (status == 'success' && ip.isNotEmpty) {
            return IpProbe(
              ip,
              country: '${decoded['country'] ?? ''}'.trim(),
              countryCode: '${decoded['countryCode'] ?? ''}'.trim().toUpperCase(),
              org: IpOrgInfo.fromJson(decoded),
            );
          }
        }
      } catch (_) {
        // 不是合法 json 就当普通文本往下走
      }
    }
    final lines = raw
        .split(RegExp(r'\r?\n'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    // ip-api 行模式：success 开头，其余行是 ip / 国家 / 两位国家码，顺序不保证
    if (lines.length >= 2 && lines.first.toLowerCase() == 'success') {
      final rest = lines.sublist(1);
      String? ip;
      String? code;
      final names = <String>[];
      for (final line in rest) {
        if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(line) ||
            line.contains(':')) {
          ip ??= line;
        } else if (RegExp(r'^[A-Za-z]{2}$').hasMatch(line)) {
          code ??= line.toUpperCase();
        } else {
          names.add(line);
        }
      }
      if (ip != null) {
        return IpProbe(
          ip,
          country: names.isEmpty ? '' : names.join(' '),
          countryCode: code ?? '',
        );
      }
    }
    return IpProbe(KernelApi.extractIp(text));
  }
}

/// 两位国家码转国旗 emoji（Windows 字体若无旗帜字形，会显示成两个字母方块）
String flagEmoji(String countryCode) {
  final cc = countryCode.trim().toUpperCase();
  if (cc.length != 2 || !RegExp(r'^[A-Z]{2}$').hasMatch(cc)) return '';
  const base = 0x1F1E6;
  return String.fromCharCodes([
    base + cc.codeUnitAt(0) - 65,
    base + cc.codeUnitAt(1) - 65,
  ]);
}

// ---------------------------------------------------------------- 内核更新

/// 内核升级/回滚：一律「先校验、再备份、后替换」，任一步失败都还原。
///
/// 校验三件事（顺序即成本从低到高）：
/// 1. `-v` 能跑出版本号 —— 文件本身是能执行的 mihomo，不是坏包/别的程序
/// 2. `-t -f <现有实例配置>` 能通过 —— 配置语法（含 listeners / mixed-port /
///    external-controller / dns / rules）在新内核上依然合法
/// 3. 控制口字段存在 —— 生成的配置里必须有 external-controller，否则界面所有
///    节点/出口功能都会失效（这是最容易被内核版本变更坑到的地方）
class KernelUpdate {
  KernelUpdate._();

  /// 备份文件名：替换前把当前内核改名到这个
  static const String backupName = 'mihomo.prev.exe';

  static String _dirOf(String kernelPath) => File(kernelPath).parent.path;

  static String backupPathFor(String kernelPath) =>
      p.join(_dirOf(kernelPath), backupName);

  /// 检查远端最新版本。返回 (ok, 文本)。不联网就明确说失败，不假装「已是最新」。
  static Future<(bool, String)> checkLatest(String currentVersion) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.getUrl(
        Uri.parse(
          'https://api.github.com/repos/MetaCubeX/mihomo/releases/latest',
        ),
      );
      req.headers.set('User-Agent', 'EgressNest');
      final res = await req.close().timeout(const Duration(seconds: 8));
      final text = await res.transform(utf8.decoder).join();
      if (res.statusCode >= 400) {
        return (false, '检查更新失败：HTTP ${res.statusCode}（本机网络或代理限制）');
      }
      final match = RegExp(r'"tag_name"\s*:\s*"([^"]+)"').firstMatch(text);
      if (match == null) return (false, '检查更新失败：没解析到版本号');
      final latest = match.group(1)!;
      final local = currentVersion.replaceAll(RegExp(r'[^0-9.]'), '');
      final remote = latest.replaceAll(RegExp(r'[^0-9.]'), '');
      final same = local.isNotEmpty && remote.isNotEmpty && local == remote;
      return (
        true,
        same
            ? '已是最新：$latest（本机 $currentVersion）'
            : '有新版本：$latest（本机 $currentVersion）',
      );
    } catch (err) {
      return (false, '检查更新失败：$err');
    } finally {
      client.close(force: true);
    }
  }

  /// 用 [candidate] 这个 exe 替换 [kernelPath]。
  /// [configToValidate] 给我一份真实配置去跑 `-t`，为空就只做版本校验。
  static Future<String> install(
    String candidate, {
    required String kernelPath,
    String? configToValidate,
  }) async {
    final next = p.join(_dirOf(kernelPath), 'mihomo.next.exe');
    final src = File(candidate);
    if (!src.existsSync()) throw StateError('选中的文件不存在：$candidate');
    File(candidate).copySync(next);

    // 1. 能不能跑
    final check = await Process.run(next, [
      '-v',
    ]).timeout(const Duration(seconds: 10));
    final versionLine = (check.stdout as String)
        .trim()
        .split('\n')
        .first
        .trim();
    if (check.exitCode != 0 || versionLine.isEmpty) {
      File(next).deleteSync();
      throw StateError('新内核跑不起来（-v 失败），已放弃替换');
    }

    // 2. 配置能不能加载
    if (configToValidate != null && configToValidate.isNotEmpty) {
      final file = File(configToValidate);
      if (file.existsSync()) {
        final test = await Process.run(next, [
          '-t',
          '-f',
          configToValidate,
        ]).timeout(const Duration(seconds: 20));
        if (test.exitCode != 0) {
          final out = '${test.stdout}${test.stderr}'.trim();
          File(next).deleteSync();
          throw StateError(
            '新内核不兼容现有配置（-t 失败）：'
            '${out.length > 200 ? out.substring(0, 200) : out}，已回滚',
          );
        }
        final text = file.readAsStringSync();
        if (!text.contains('external-controller')) {
          File(next).deleteSync();
          throw StateError('现有配置里没有 external-controller，换内核后节点/出口检测会全部失效，已放弃');
        }
      }
    }

    // 3. 备份 + 替换（先备份再改名，任何一步失败都能用备份还原）
    final backup = backupPathFor(kernelPath);
    final current = File(kernelPath);
    if (current.existsSync()) {
      final bak = File(backup);
      if (bak.existsSync()) bak.deleteSync();
      current.renameSync(backup);
    }
    try {
      File(next).renameSync(kernelPath);
    } catch (err) {
      // 替换失败：把备份改名回去
      final bak = File(backup);
      if (bak.existsSync() && !File(kernelPath).existsSync()) {
        bak.renameSync(kernelPath);
      }
      rethrow;
    }
    return '已更新内核：$versionLine（旧内核备份为 $backupName）';
  }

  /// 回滚到备份内核（把当前内核改名成 .failed，再把备份换回来）
  static Future<String> rollback(String kernelPath) async {
    final backup = File(backupPathFor(kernelPath));
    if (!backup.existsSync()) throw StateError('没有可回滚的旧内核（$backupName 不存在）');
    final failed = p.join(_dirOf(kernelPath), 'mihomo.failed.exe');
    final current = File(kernelPath);
    if (current.existsSync()) {
      final f = File(failed);
      if (f.existsSync()) f.deleteSync();
      current.renameSync(failed);
    }
    backup.renameSync(kernelPath);
    final check = await Process.run(kernelPath, [
      '-v',
    ]).timeout(const Duration(seconds: 10));
    final versionLine = (check.stdout as String)
        .trim()
        .split('\n')
        .first
        .trim();
    return '已回滚内核：${versionLine.isEmpty ? '（版本未知）' : versionLine}';
  }
}

/// 一次走端口的下载探测结果
class DownloadProbe {
  int bytes = 0;
  int ms = 0;
  String target = '';
  String error = '';

  double get mbps => ms > 0 ? bytes * 8 / (ms / 1000) / 1000000 : 0;
}

/// 通过实例自己的 mixed-port 下载 [target]，最多跑 [budgetMs] 毫秒。
/// 纯 dart:io，不依赖 Flutter，方便直接跑测试。
Future<DownloadProbe> downloadViaPort({
  required int port,
  required String target,
  int budgetMs = 8000,
  void Function(int bytes, int millis)? onProgress,
}) async {
  final result = DownloadProbe()..target = target;
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..idleTimeout = const Duration(seconds: 12)
    ..userAgent = 'EgressNest/1.1';
  client.findProxy = (uri) => 'PROXY 127.0.0.1:$port';
  final watch = Stopwatch()..start();
  var lastTick = 0;
  try {
    final req = await client.getUrl(Uri.parse(target));
    final res = await req.close().timeout(const Duration(seconds: 10));
    if (res.statusCode >= 400) throw StateError('HTTP ${res.statusCode}');
    await for (final chunk in res) {
      result.bytes += chunk.length;
      final elapsed = watch.elapsedMilliseconds;
      if (elapsed - lastTick >= 250) {
        lastTick = elapsed;
        onProgress?.call(result.bytes, elapsed);
      }
      if (elapsed >= budgetMs) break;
    }
  } catch (err) {
    result.error = err is StateError ? err.message : err.toString();
  } finally {
    onProgress?.call(result.bytes, watch.elapsedMilliseconds);
    client.close(force: true);
  }
  watch.stop();
  result.ms = watch.elapsedMilliseconds;
  return result;
}
