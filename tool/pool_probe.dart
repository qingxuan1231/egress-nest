// ignore_for_file: avoid_print

/// 手工核对订阅本地副本里的节点：类型、地区分布、信息行过滤情况。
/// 用法：dart run tool/pool_probe.dart <yaml 路径> [...]
library;

import 'dart:io';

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

Future<void> main(List<String> args) async {
  for (final path in args) {
    final file = File(path);
    print('=== $path 存在=${file.existsSync()}');
    if (!file.existsSync()) continue;
    final doc = loadYaml(await file.readAsString());
    final proxies = (doc is YamlMap ? doc['proxies'] : null);
    if (proxies is! YamlList) {
      print('  没有 proxies 列表');
      continue;
    }
    final byType = <String, int>{};
    final byRegion = <String, int>{};
    var skippedInfo = 0;
    var skippedType = 0;
    final samples = <String>[];
    for (final item in proxies) {
      final raw = _plain(item);
      if (raw is! Map<String, dynamic>) continue;
      final name = '${raw['name'] ?? ''}'.trim();
      final type = '${raw['type'] ?? ''}'.trim().toLowerCase();
      byType[type] = (byType[type] ?? 0) + 1;
      if (!kProxyTypes.contains(type)) {
        skippedType++;
        continue;
      }
      if (kInfoRowWords.any((word) => name.contains(word))) {
        skippedInfo++;
        continue;
      }
      final region = regionOf(name);
      byRegion[region] = (byRegion[region] ?? 0) + 1;
      if (samples.length < 8) samples.add('$name [$type] -> $region');
    }
    print('  proxies=${proxies.length} 类型分布=$byType');
    print('  过滤：非节点类型=$skippedType 信息行=$skippedInfo');
    print('  地区分布=$byRegion');
    for (final sample in samples) {
      print('    样例 $sample');
    }
  }
}
