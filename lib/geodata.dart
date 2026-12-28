/// 地理数据（GeoSite.dat / geoip.metadb / ASN.mmdb）的体检与自愈。
///
/// 背景（真机 2026-12-29，荣耀 MagicBook）：单端口用「订阅整包」配置，
/// DNS 里有 `fallback-filter.geosite: [gfw]`、规则里有 GEOSITE/GEOIP。
/// 发布包的 bin 里只有一个 mihomo.exe，没有地理数据文件，内核启动时会自己去
/// GitHub 补；这台机器下回来的是半截文件（3.7MB，正常 4.4MB，里面没有 gfw 列表），
/// 于是内核 `level=fatal: Parse config error: ... list gfw not found`，
/// 界面只等到一句「内核在 15 秒内没有就绪」——真因被吃掉。
///
/// 现在的口径：
/// 1. 起内核前先看配置要不要地理数据，要就先补齐（随包副本优先，其次可达镜像）；
/// 2. 补完再用 `mihomo -t` 自检一次，配置根本加载不了就当场把内核原话报出来；
/// 3. 自检失败且配置依赖地理数据时，强制换一份数据再试一次。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// 配置里是否引用了 geosite / geoip 数据（引用就必须有数据文件，否则内核必然 fatal）。
bool configNeedsGeodata(String configText) {
  final text = configText.toLowerCase();
  if (text.contains('geosite')) return true;
  return RegExp(r'(^|[,\s])geoip([,\s:]|$)').hasMatch(text);
}

/// 随包数据目录：跟内核同级的 `geodata\`（安装器会把 geosite.dat / geoip.metadb 放进去）
String? seedGeodataDir(String? kernelPath) {
  if (kernelPath == null || kernelPath.trim().isEmpty) return null;
  final dir = p.join(p.dirname(kernelPath.trim()), 'geodata');
  return Directory(dir).existsSync() ? dir : null;
}

class GeodataFix {
  const GeodataFix({this.actions = const [], this.error = ''});

  /// 这一轮做了什么（写进 egress.log，界面也能看到一句「已自动补齐」）
  final List<String> actions;

  /// 补不动的原因；空串表示正常
  final String error;

  bool get ok => error.isEmpty;
  String get note => actions.join('；');
}

/// 文件名的「够不够」下限：只要不是空文件/半截文件就算有，真正的校验交给内核 `-t`。
/// ASN.mmdb 是可选的（只有配置里显式写 asn 才要），不在这里强制补。
const Map<String, int> _minBytes = {
  'geosite.dat': 512 * 1024,
  'geoip.metadb': 1024 * 1024,
};

/// 可达镜像优先（真机实测 ghproxy.net 通、github 直连超时），最后才试官方直链
const List<String> _mirrors = [
  'https://ghproxy.net/https://github.com/MetaCubeX/meta-rules-dat/releases/latest/download/{file}',
  'https://gh-proxy.com/https://github.com/MetaCubeX/meta-rules-dat/releases/latest/download/{file}',
  'https://github.moeyy.xyz/https://github.com/MetaCubeX/meta-rules-dat/releases/latest/download/{file}',
  'https://github.com/MetaCubeX/meta-rules-dat/releases/latest/download/{file}',
];

/// 实例目录里按名字（不分大小写）找文件：内核在 Windows 上会写 GeoSite.dat
String? findGeodataFile(String dir, String lowerName) {
  final d = Directory(dir);
  if (!d.existsSync()) return null;
  final want = lowerName.toLowerCase();
  try {
    for (final entry in d.listSync()) {
      if (entry is File && p.basename(entry.path).toLowerCase() == want) {
        return entry.path;
      }
    }
  } catch (_) {}
  return null;
}

bool _plausible(String path, int min) {
  try {
    return File(path).lengthSync() >= min;
  } catch (_) {
    return false;
  }
}

/// 补齐实例目录里缺的/坏的地理数据。
///
/// [force] = true 时即使文件看着有也强制换一份（用于「内核自检说数据解不开」）；
/// 换之前把原文件改名成 `*.bad-时间戳` 留证，不直接删。
Future<GeodataFix> ensureGeodata({
  required String instanceDir,
  String? seedDir,
  bool force = false,
  Duration timeout = const Duration(seconds: 60),
  Set<String>? only,
}) async {
  final actions = <String>[];
  Directory(instanceDir).createSync(recursive: true);
  for (final entry in _minBytes.entries) {
    final lower = entry.key;
    if (only != null && !only.contains(lower)) continue;
    final min = entry.value;
    // 实例里已有的文件名可能是 GeoSite.dat / geosite.dat，保持原名写回
    final existing = findGeodataFile(instanceDir, lower);
    if (!force && existing != null && _plausible(existing, min)) continue;

    if (existing != null) {
      final stamp = _stamp();
      try {
        File(existing).renameSync('$existing.bad-$stamp');
      } catch (_) {
        try {
          File(existing).deleteSync();
        } catch (_) {}
      }
    }

    final target = existing ?? p.join(instanceDir, _defaultName(lower));
    var done = false;
    if (seedDir != null) {
      final seed = findGeodataFile(seedDir, lower);
      if (seed != null && _plausible(seed, min)) {
        try {
          File(seed).copySync(target);
          actions.add('${p.basename(target)} 用随包副本补齐');
          done = true;
        } catch (_) {}
      }
    }
    if (!done) {
      final from = await _download(lower, target, min, timeout);
      if (from.isEmpty) {
        return GeodataFix(actions: actions, error: '${p.basename(target)} 缺失或损坏，镜像都下不动');
      }
      actions.add('${p.basename(target)} 从 ${_hostOf(from)} 下载补齐');
    }
    if (!_plausible(target, min)) {
      return GeodataFix(actions: actions, error: '${p.basename(target)} 补齐后文件仍然不对');
    }
  }
  return GeodataFix(actions: actions);
}

String _defaultName(String lower) {
  switch (lower) {
    case 'geosite.dat':
      return 'GeoSite.dat';
    case 'asn.mmdb':
      return 'ASN.mmdb';
    default:
      return lower;
  }
}

String _stamp() {
  final now = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${now.year}${two(now.month)}${two(now.day)}-'
      '${two(now.hour)}${two(now.minute)}${two(now.second)}';
}

String _hostOf(String url) {
  try {
    return Uri.parse(url).host;
  } catch (_) {
    return '镜像';
  }
}

/// 依次试镜像；下到临时文件、大小过关才改名到目标位置（避免再留半截文件）
Future<String> _download(
  String file,
  String target,
  int min,
  Duration timeout,
) async {
  final temp = '$target.part';
  for (final template in _mirrors) {
    final url = template.replaceAll('{file}', file);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    // 下载必须直连：系统代理指向的端口可能正是还没起来的这个端口
    client.findProxy = (uri) => 'DIRECT';
    try {
      final req = await client.getUrl(Uri.parse(url)).timeout(timeout);
      final res = await req.close().timeout(timeout);
      if (res.statusCode != 200) {
        await res.drain<void>().catchError((_) {});
        continue;
      }
      final sink = File(temp).openWrite();
      await res.pipe(sink).timeout(timeout);
      try {
        await sink.close();
      } catch (_) {}
      if (!_plausible(temp, min)) {
        try {
          File(temp).deleteSync();
        } catch (_) {}
        continue;
      }
      final f = File(temp);
      if (File(target).existsSync()) {
        try {
          File(target).deleteSync();
        } catch (_) {}
      }
      f.renameSync(target);
      return url;
    } catch (_) {
      try {
        if (File(temp).existsSync()) File(temp).deleteSync();
      } catch (_) {}
    } finally {
      client.close(force: true);
    }
  }
  return '';
}

/// 给测试/界面用：文件是不是看着正常（不验证内容，内容校验靠内核 `-t`）
bool geodataLooksPresent(String instanceDir) {
  for (final entry in _minBytes.entries) {
    final file = findGeodataFile(instanceDir, entry.key);
    if (file == null || !_plausible(file, entry.value)) return false;
  }
  return true;
}

/// 把配置里引用的 geosite 列表名扫出来（日志里说清楚「差哪个列表」用）
Set<String> geositeListsIn(String configText) {
  final out = <String>{};
  void take(String raw) {
    final name = raw.trim().replaceAll('"', '').replaceAll("'", '');
    if (name.isNotEmpty) out.add(name.toLowerCase());
  }

  for (final match in RegExp(
    r'GEOSITE\s*,\s*([A-Za-z0-9_\-!@]+)',
    caseSensitive: false,
  ).allMatches(configText)) {
    take(match.group(1)!);
  }
  // 行内的 `geosite: [gfw, cn]`
  for (final match in RegExp(
    r'geosite\s*:\s*\[([^\]]*)\]',
    caseSensitive: false,
  ).allMatches(configText)) {
    for (final item in match.group(1)!.split(',')) {
      take(item);
    }
  }
  // YAML 块状：
  //   geosite:
  //     - gfw
  final lines = configText.split('\n');
  for (var i = 0; i < lines.length; i++) {
    if (!lines[i].trimLeft().toLowerCase().startsWith('geosite:')) continue;
    final head = lines[i].trimLeft().substring('geosite:'.length).trim();
    if (head.startsWith('[')) continue; // 行内写法上面已处理
    for (var j = i + 1; j < lines.length; j++) {
      final line = lines[j];
      final body = line.trimLeft();
      if (body.isEmpty) continue;
      if (!body.startsWith('-')) break;
      take(body.substring(1));
    }
  }
  return out;
}

/// 日志里用的短摘要（不含订阅链接、不含密钥）
String geodataSummary(String instanceDir) {
  final list = <String>[];
  for (final entry in _minBytes.entries) {
    final file = findGeodataFile(instanceDir, entry.key);
    if (file == null) {
      list.add('${_defaultName(entry.key)}=无');
    } else {
      list.add('${p.basename(file)}=${File(file).lengthSync()}');
    }
  }
  return list.join(' ');
}

/// 供自检失败时把内核原话整理成一行（去掉 time= 前缀与引号）
String kernelMessageLine(String raw) {
  var line = raw;
  final at = line.indexOf('msg=');
  if (at >= 0) line = line.substring(at + 4);
  line = line.replaceAll('"', '').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (line.length > 220) line = '${line.substring(0, 220)}…';
  return line;
}

/// 把一段内核日志里最后一条 fatal/error 行挑出来
String kernelFatalLine(String logText) {
  final lines = logText
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
  if (lines.isEmpty) return '';
  final hits = lines
      .where((line) => line.contains('level=fatal') || line.contains('level=error'))
      .toList();
  final source = hits.isNotEmpty ? hits : lines;
  return kernelMessageLine(source.last);
}

/// 在目录里找日志文本（core-test.log / core.log / core.err.log 谁有读谁）
String readKernelLogText(String instanceDir) {
  final buffer = StringBuffer();
  for (final name in ['core-test.log', 'core.log', 'core.err.log']) {
    final file = File(p.join(instanceDir, name));
    if (!file.existsSync()) continue;
    try {
      final text = utf8.decode(file.readAsBytesSync(), allowMalformed: true);
      if (text.trim().isNotEmpty) buffer.writeln(text);
    } catch (_) {}
  }
  return buffer.toString();
}
