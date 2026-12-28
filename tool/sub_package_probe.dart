/// 核查工具：逐条订阅统计「本地副本里到底有什么」。
///
/// 输出：proxies / proxy-groups（含组名与类型）/ rules / rule-providers /
/// proxy-providers / dns 段是否存在，以及文件大小和更新时间。
/// 只读本地副本，不联网、不打印订阅链接。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

void main() {
  final home = Platform.environment['APPDATA'] ?? '';
  final dataDir = p.join(home, 'mihomo-port-hub', 'data');
  final appJson = File(p.join(dataDir, 'app.json'));
  if (!appJson.existsSync()) {
    stdout.writeln('app.json 不存在：$dataDir');
    return;
  }
  final cfg = jsonDecode(appJson.readAsStringSync()) as Map<String, dynamic>;
  final profiles = (cfg['profiles'] as List?) ?? const [];
  stdout.writeln('profiles=${profiles.length}');
  for (final item in profiles) {
    final map = item as Map<String, dynamic>;
    final id = '${map['id'] ?? ''}';
    final localFile = '${map['localFile'] ?? ''}';
    final file = File(p.join(dataDir, localFile));
    stdout.writeln('---');
    stdout.writeln('id=$id name=${map['name']} localFile=$localFile');
    if (!file.existsSync()) {
      stdout.writeln('  本地副本：不存在');
      continue;
    }
    stdout.writeln(
      '  bytes=${file.lengthSync()} mtime=${file.lastModifiedSync()}',
    );
    final text = file.readAsStringSync();
    Object? doc;
    try {
      doc = loadYaml(text);
    } catch (err) {
      stdout.writeln('  YAML 解析失败：$err');
      continue;
    }
    if (doc is! YamlMap) {
      stdout.writeln('  不是 map 结构');
      continue;
    }
    final proxies = doc['proxies'];
    final groups = doc['proxy-groups'];
    final rules = doc['rules'];
    final ruleProviders = doc['rule-providers'];
    final proxyProviders = doc['proxy-providers'];
    final dns = doc['dns'];
    stdout.writeln('  proxies=${proxies is YamlList ? proxies.length : 0}');
    stdout.writeln('  proxy-groups=${groups is YamlList ? groups.length : 0}');
    if (groups is YamlList) {
      final names = <String>[];
      for (final g in groups) {
        if (g is YamlMap) {
          names.add('${g['name']}(${g['type']})');
        }
      }
      stdout.writeln('    groups: ${names.join(' | ')}');
    }
    stdout.writeln('  rules=${rules is YamlList ? rules.length : 0}');
    if (rules is YamlList && rules.isNotEmpty) {
      final head = rules.take(3).map((e) => '$e').join(' ;; ');
      stdout.writeln('    rules head: $head');
      stdout.writeln('    rules tail: ${rules.last}');
    }
    stdout.writeln(
      '  rule-providers=${ruleProviders is YamlMap ? ruleProviders.length : 0}',
    );
    if (ruleProviders is YamlMap) {
      stdout.writeln('    providers: ${ruleProviders.keys.join(' | ')}');
    }
    stdout.writeln(
      '  proxy-providers=${proxyProviders is YamlMap ? proxyProviders.length : 0}',
    );
    stdout.writeln('  dns=${dns != null ? '有' : '无'}');
    final topKeys = doc.keys.map((e) => '$e').toList();
    stdout.writeln('  top keys: ${topKeys.join(', ')}');
  }
}
