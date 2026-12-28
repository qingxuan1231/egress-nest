/// 订阅整包：除了节点，还要把订阅里的策略组、规则、规则集、DNS 原样留住。
///
/// 背景（用户 2026-12-27 18:42 定版）：以前只把 proxies 抽出来做节点池，
/// 订阅自带的 proxy-groups / rules / rule-providers / dns 全部丢掉，
/// 于是「切机场」只换节点、规则永远是我们自己那 5 条。
/// 现在订阅的本地副本（subs\*.yaml）就是整包，解析后按整包生成内核配置。
library;

import 'dart:io';

import 'package:yaml/yaml.dart';

import 'pool.dart';

/// 一份订阅 YAML 的完整内容（节点 + 组 + 规则 + 规则集 + DNS）
class SubPackage {
  const SubPackage({
    required this.proxies,
    required this.groups,
    required this.rules,
    required this.ruleProviders,
    required this.dns,
    required this.error,
  });

  final List<Map<String, dynamic>> proxies;
  final List<Map<String, dynamic>> groups;
  final List<String> rules;
  final Map<String, dynamic> ruleProviders;
  final Map<String, dynamic>? dns;
  final String error;

  static const SubPackage empty = SubPackage(
    proxies: [],
    groups: [],
    rules: [],
    ruleProviders: {},
    dns: null,
    error: '还没有可用的本地副本，先在订阅页点一次「更新」',
  );

  bool get ok => error.isEmpty && proxies.isNotEmpty;
  bool get hasRules => rules.isNotEmpty;
  int get groupCount => groups.length;
  int get ruleCount => rules.length;
  int get providerCount => ruleProviders.length;
  bool get hasDns => dns != null && dns!.isNotEmpty;

  Set<String> get nodeNames => {
    for (final node in proxies)
      if ('${node['name'] ?? ''}'.trim().isNotEmpty) '${node['name']}'.trim(),
  };

  Set<String> get groupNames => {
    for (final group in groups)
      if ('${group['name'] ?? ''}'.trim().isNotEmpty) '${group['name']}'.trim(),
  };

  /// 可以作为「规则目标」的组（select / url-test / fallback / load-balance）
  List<String> get routingGroups => [
    for (final group in groups)
      if (_routingTypes.contains('${group['type'] ?? 'select'}'))
        if ('${group['name'] ?? ''}'.trim().isNotEmpty) '${group['name']}'.trim(),
  ];

  /// 订阅自带的出口组：优先第一个 select 组，没有就第一个组
  String get primaryGroup {
    for (final name in routingGroups) {
      for (final group in groups) {
        if ('${group['name']}' == name && '${group['type']}' == 'select') {
          return name;
        }
      }
    }
    return routingGroups.isEmpty ? '' : routingGroups.first;
  }

  /// 组名 ↔ 节点名是否对得上：规则里指向的组必须真的存在
  List<String> get issues {
    final list = <String>[];
    if (error.isNotEmpty) return [error];
    final valid = {...nodeNames, ...groupNames, 'DIRECT', 'REJECT', 'PASS'};
    for (final rule in rules) {
      final parts = rule.split(',');
      if (parts.length < 2) {
        list.add('规则格式看不懂：$rule');
        continue;
      }
      final type = parts.first.trim().toUpperCase();
      final target = (type == 'MATCH' ? parts[1] : (parts.length >= 3 ? parts[2] : ''))
          .trim();
      if (target.isEmpty) {
        list.add('规则缺少目标：$rule');
        continue;
      }
      if (!valid.contains(target)) {
        list.add('规则目标「$target」在订阅里既不是节点也不是策略组：$rule');
      }
      if (type == 'RULE-SET') {
        final provider = parts[1].trim();
        if (!ruleProviders.containsKey(provider)) {
          list.add('RULE-SET 引用的规则集「$provider」不在 rule-providers 里');
        }
      }
    }
    return list;
  }
}

const Set<String> _routingTypes = {
  'select',
  'url-test',
  'fallback',
  'load-balance',
  'relay',
};

/// 从订阅文本解析整包；解析不了就带上人话原因，绝不假装成功
SubPackage parseSubPackage(String content) {
  Object? doc;
  try {
    doc = loadYaml(content);
  } catch (err) {
    return SubPackage(
      proxies: const [],
      groups: const [],
      rules: const [],
      ruleProviders: const {},
      dns: null,
      error: '不是合法的 YAML（$err）',
    );
  }
  if (doc is! YamlMap) {
    return const SubPackage(
      proxies: [],
      groups: [],
      rules: [],
      ruleProviders: {},
      dns: null,
      error: '根节点不是 map（不是 Clash YAML）',
    );
  }
  final proxies = <Map<String, dynamic>>[];
  final rawProxies = doc['proxies'];
  if (rawProxies is YamlList) {
    for (final item in rawProxies) {
      final plain = PoolBuilder.plain(item);
      if (plain is Map<String, dynamic>) proxies.add(plain);
    }
  }
  final groups = <Map<String, dynamic>>[];
  final rawGroups = doc['proxy-groups'];
  if (rawGroups is YamlList) {
    for (final item in rawGroups) {
      final plain = PoolBuilder.plain(item);
      if (plain is Map<String, dynamic>) groups.add(plain);
    }
  }
  final rules = <String>[];
  final rawRules = doc['rules'];
  if (rawRules is YamlList) {
    for (final item in rawRules) {
      final text = '$item'.trim();
      if (text.isNotEmpty) rules.add(text);
    }
  }
  final providers = <String, dynamic>{};
  final rawProviders = doc['rule-providers'];
  if (rawProviders is YamlMap) {
    rawProviders.forEach((key, value) {
      providers['$key'] = PoolBuilder.plain(value);
    });
  }
  final dnsRaw = doc['dns'];
  final dns = dnsRaw is YamlMap ? PoolBuilder.plain(dnsRaw) : null;
  return SubPackage(
    proxies: proxies,
    groups: groups,
    rules: rules,
    ruleProviders: providers,
    dns: dns is Map<String, dynamic> ? dns : null,
    error: proxies.isEmpty ? '订阅里没有 proxies（可能不是 Clash YAML，或被压缩过）' : '',
  );
}

/// 读本地副本；文件不在就返回带原因的 empty 包
SubPackage loadSubPackageFile(String? path) {
  if (path == null || path.isEmpty) return SubPackage.empty;
  final file = File(path);
  if (!file.existsSync()) return SubPackage.empty;
  try {
    return parseSubPackage(file.readAsStringSync());
  } catch (err) {
    return SubPackage(
      proxies: const [],
      groups: const [],
      rules: const [],
      ruleProviders: const {},
      dns: null,
      error: '读取失败：$err',
    );
  }
}
