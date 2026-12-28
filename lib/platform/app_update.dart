import 'dart:convert';
import 'dart:io';

/// 检查本应用自己的新版本。
///
/// 为什么要有这个：内核有「检查更新」，应用本体却只能自己来仓库看，用户
/// 2026-12-29 明确要求补上。数据来源就是本仓库的 latest release，不引第三方。
///
/// 网络策略：先直连；直连不通（国内常见）再依次借本应用已经跑起来的端口
/// 做一次 HTTP 代理重试。只用运行中的端口，不新建任何代理设置。
class AppRelease {
  const AppRelease({
    required this.tag,
    required this.pageUrl,
    required this.setupUrl,
    this.setupSize,
  });

  /// 最新 tag，例如 v0.5.10
  final String tag;

  /// 发版页（给人看）
  final String pageUrl;

  /// 安装包直链（可能为空）
  final String? setupUrl;

  /// 安装包字节数（发版记录里的 size；拿不到就是 null）
  final int? setupSize;

  String get version => tag.replaceFirst(RegExp('^[vV]'), '');
}

/// 版本比较：只比数字段，忽略 +build 与后缀；返回 latest 是否比 current 新。
bool isNewerVersion(String latest, String current) {
  List<int> parse(String v) {
    final core = v.split('+').first.split('-').first.trim();
    return core
        .split('.')
        .map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
  }

  final a = parse(latest);
  final b = parse(current);
  final n = a.length > b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

const String _apiLatest =
    'https://api.github.com/repos/qingxuan1231/egress-nest/releases/latest';

/// 拉取最新版本；[proxyPorts] 是直连失败后可以借用的本机端口。
Future<AppRelease> fetchLatestRelease({
  List<int> proxyPorts = const <int>[],
}) async {
  Object? lastError;
  final attempts = <int?>[null, ...proxyPorts];
  for (final port in attempts) {
    HttpClient? client;
    try {
      client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 8);
      if (port != null) {
        client.findProxy = (uri) => 'PROXY 127.0.0.1:$port';
      }
      final req = await client.getUrl(Uri.parse(_apiLatest));
      req.headers.set('Accept', 'application/vnd.github+json');
      // GitHub API 要求带 UA，不然会被拒
      req.headers.set('User-Agent', 'EgressNest-update-check');
      final res = await req.close().timeout(const Duration(seconds: 12));
      final body = await res
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) {
        throw 'HTTP ${res.statusCode}';
      }
      final map = jsonDecode(body) as Map<String, dynamic>;
      final tag = (map['tag_name'] as String?)?.trim() ?? '';
      if (tag.isEmpty) throw '返回里没有 tag_name';
      final page = (map['html_url'] as String?) ?? '';
      String? setup;
      int? setupSize;
      final assets = map['assets'];
      if (assets is List) {
        for (final a in assets) {
          if (a is Map) {
            final name = (a['name'] as String?) ?? '';
            if (name.toLowerCase().endsWith('.exe')) {
              setup = a['browser_download_url'] as String?;
              final size = a['size'];
              setupSize = size is int ? size : null;
              if (name.contains('setup')) break;
            }
          }
        }
      }
      return AppRelease(
        tag: tag,
        pageUrl: page,
        setupUrl: setup,
        setupSize: setupSize,
      );
    } catch (e) {
      lastError = e;
    } finally {
      client?.close(force: true);
    }
  }
  throw Exception('$lastError');
}

/// 把安装包直接下载到本地（用户 2026-12-29：更新要「直接获取下载到本地」，
/// 不能只弹一句「去发版页自己下」）。
///
/// 网络策略与检查更新一致：先直连，直连不成再依次借运行中的本机端口。
/// 落盘先写 `.part` 再改名，中途失败绝不留半个包；下完校验字节数与
/// Windows 可执行文件头（MZ），拿到错误页/拦截页的 HTML 会直接报错。
Future<File> downloadSetup(
  AppRelease rel, {
  required String dir,
  void Function(int got, int total)? onProgress,
  List<int> proxyPorts = const <int>[],
}) async {
  final url = rel.setupUrl;
  if (url == null || url.trim().isEmpty) {
    throw StateError('这个版本没有可下载的 .exe 安装包');
  }
  final folder = Directory(dir)..createSync(recursive: true);
  final fileName = Uri.parse(url).pathSegments.isEmpty
      ? 'EgressNest-${rel.version}-setup.exe'
      : Uri.parse(url).pathSegments.last;
  final out = File('${folder.path}${Platform.pathSeparator}$fileName');
  final part = File('${out.path}.part');
  Object? lastError;
  // 直连 github.com 在国内经常 56/连接重置（实测笔记本上就是），所以除本机端口外
  // 再把两个公共镜像也排进候选：它们只是把同一个 release 资产转发一遍，
  // 字节数与 MZ 头都照样校验，不信任任何「看起来像」的响应。
  const mirrors = <String>[
    'https://ghproxy.net/',
    'https://gh-proxy.com/',
  ];
  final candidates = <(String url, int? port)>[
    (url, null),
    for (final port in proxyPorts) (url, port),
    for (final m in mirrors) ('$m$url', null),
  ];
  for (final (target, port) in candidates) {
    HttpClient? client;
    IOSink? sink;
    try {
      if (part.existsSync()) part.deleteSync();
      client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 10)
        ..autoUncompress = false;
      if (port != null) {
        client.findProxy = (uri) => 'PROXY 127.0.0.1:$port';
      }
      final req = await client.getUrl(Uri.parse(target));
      req.headers.set('User-Agent', 'EgressNest-updater');
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) throw 'HTTP ${res.statusCode}';
      final total = res.contentLength;
      onProgress?.call(0, total);
      sink = part.openWrite();
      var got = 0;
      await for (final chunk in res.timeout(const Duration(seconds: 60))) {
        sink.add(chunk);
        got += chunk.length;
        onProgress?.call(got, total);
      }
      await sink.flush();
      await sink.close();
      sink = null;
      final want = rel.setupSize ?? -1;
      if (want > 0 && got != want) {
        throw '下载了 $got 字节，发版记录是 $want 字节';
      }
      final raf = await part.open();
      final head = await raf.read(2);
      await raf.close();
      if (head.length < 2 || head[0] != 0x4D || head[1] != 0x5A) {
        throw '下到的不是 Windows 可执行文件';
      }
      if (out.existsSync()) out.deleteSync();
      return part.renameSync(out.path);
    } catch (e) {
      lastError = e;
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (part.existsSync()) part.deleteSync();
      } catch (_) {}
    } finally {
      client?.close(force: true);
    }
  }
  throw Exception('$lastError');
}
