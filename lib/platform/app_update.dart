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
  });

  /// 最新 tag，例如 v0.5.10
  final String tag;

  /// 发版页（给人看）
  final String pageUrl;

  /// 安装包直链（可能为空）
  final String? setupUrl;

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
      final assets = map['assets'];
      if (assets is List) {
        for (final a in assets) {
          if (a is Map) {
            final name = (a['name'] as String?) ?? '';
            if (name.toLowerCase().endsWith('.exe')) {
              setup = a['browser_download_url'] as String?;
              if (name.contains('setup')) break;
            }
          }
        }
      }
      return AppRelease(tag: tag, pageUrl: page, setupUrl: setup);
    } catch (e) {
      lastError = e;
    } finally {
      client?.close(force: true);
    }
  }
  throw Exception('$lastError');
}
