// ignore_for_file: avoid_print

/// 生成一份「节点池模式」实例配置，用真内核做 -t 校验，并打印 keys 缩进样例。
/// 用法：dart run tool/config_probe.dart <sub.yaml> [...]  [--region JP]
/// 产物：%TEMP%\mph_probe\config.yaml
library;

import 'dart:io';

import 'package:egress_nest/config_gen.dart';
import 'package:egress_nest/models.dart';
import 'package:egress_nest/pool.dart';
import 'package:yaml/yaml.dart';

Object? _plain(Object? node) {
  if (node is YamlMap) {
    final map = <String, dynamic>{};
    node.forEach((key, value) => map['$key'] = _plain(value));
    return map;
  }
  if (node is YamlList) return node.map(_plain).toList();
  return node;
}

void main(List<String> args) {
  final paths = args.where((a) => !a.startsWith('--')).toList();
  final nodes = <PoolNode>[];
  for (final path in paths) {
    final doc = loadYaml(File(path).readAsStringSync());
    final proxies = (doc is YamlMap ? doc['proxies'] : null);
    if (proxies is! YamlList) continue;
    for (final item in proxies) {
      final raw = _plain(item);
      if (raw is! Map<String, dynamic>) continue;
      final name = '${raw['name'] ?? ''}';
      final server = '${raw['server'] ?? ''}';
      if (name.isEmpty || server.isEmpty) continue;
      final port = raw['port'];
      nodes.add(
        PoolNode(
          name: name,
          type: '${raw['type'] ?? ''}',
          server: server,
          port: port is int ? port : int.tryParse('$port') ?? 0,
          region: 'XX',
          profileId: 'probe',
          profileName: 'probe',
          raw: raw,
        ),
      );
    }
  }
  print('nodes=${nodes.length}');

  final inst = Instance(
    id: 'probe',
    name: 'probe',
    port: 17890,
    ctrlPort: 18890,
    secret: 'probe',
  );
  final yaml = buildPoolConfig(inst, nodes);
  final dir = Directory('${Directory.systemTemp.path}\\mph_probe')
    ..createSync(recursive: true);
  final file = File('${dir.path}\\config.yaml')..writeAsStringSync(yaml);
  print('written ${file.path} (${yaml.split('\n').length} lines)');

  for (final marker in const ['reality-opts:', 'ws-opts:', 'hysteria2']) {
    final idx = yaml.split('\n').indexWhere((l) => l.contains(marker));
    if (idx < 0) continue;
    print('--- $marker');
    final lines = yaml.split('\n');
    for (var i = idx - 1; i <= idx + 5 && i < lines.length; i++) {
      print('${i + 1}| ${lines[i]}');
    }
  }
}
