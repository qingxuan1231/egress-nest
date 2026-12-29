/// 按实例生成 mihomo 配置（与 Node 版 configgen.js 保持同一口径）
library;

import 'dart:convert';

import 'models.dart';
import 'pool.dart';
import 'rulesets.dart';
import 'sub_package.dart';

/// 健康检查地址：必须用 http，https 在这个探测路径上会被大部分节点/TLS 握手拖死。
/// 真机实测（2026-12-26）：不同节点对不同探针表现差异很大——有的 cloudflare 502 但
/// gstatic/hicloud 204，有的反过来。所以判定「能上网」必须是多探针任一命中，
/// 只认单一地址会把可用端口误判成不通（多端口"完全不通"的假象就是这么来的）。
const String kHealthUrl = 'http://cp.cloudflare.com/generate_204';

/// 探针回退顺序：命中一个就停（能打开网页就算通，不要求特定站点通）
const List<String> kHealthFallbacks = [
  'http://cp.cloudflare.com/generate_204',
  'http://www.gstatic.com/generate_204',
  'http://connectivitycheck.platform.hicloud.com/generate_204',
  'http://www.msftconnecttest.com/connecttest.txt',
];

/// JSON 字符串就是合法的 YAML 双引号标量，直接拿来转义
String _q(String value) => jsonEncode(value);

/// 订阅里不是节点的信息行（剩余流量、套餐到期、官网、客服…）。
/// 这些行会以 proxy 身份混进 provider，必须挡在组外：拿它们当出口必死，
/// 拿它们参与测速会拖垮整组（真机上就是「选中节点和出口对不上」的来源之一）。
const String kFakeNodeFilter = '流量|到期|剩余|过期|套餐|官网|网址|客服|订阅|重置|重置时间|避免|切勿|禁止';

/// 全局网络选项：来自设置页，写进每份生成的配置
class NetOptions {
  const NetOptions({
    this.tun = false,
    this.ipv6Mode = 'off',
    this.dnsOverride = false,
    this.dnsServers = const [],
    this.egressInterface = '',
  });

  /// 虚拟网卡模式（默认关，与 Clash Verge / FlClash 抢占，只能由用户显式打开）
  final bool tun;

  /// 'off' | 'on' | 'dns'（仅 DNS 解析走 v6，连接仍走 v4）
  final String ipv6Mode;

  final bool dnsOverride;
  final List<String> dnsServers;

  /// 出站网卡名（空 = 不绑，系统路由自己挑）。非空就写进顶层 `interface-name`，
  /// 内核的每一次拨号都只从这块网卡出去；只影响出口路径，不碰分流规则。
  final String egressInterface;

  /// 顶层出站网卡；空就整行不出现（与之前的配置完全一致）
  List<String> egressLines() {
    final name = egressInterface.trim();
    if (name.isEmpty) return const [];
    return ['interface-name: ${_q(name)}'];
  }

  bool get ipv6 => ipv6Mode == 'on' || ipv6Mode == 'dns';
  bool get dnsIpv6 => ipv6Mode == 'on';

  /// 内置 DNS（默认值）：阿里 + 腾讯 DoH
  static const List<String> kDefaultNameservers = [
    'https://223.5.5.5/dns-query',
    'https://doh.pub/dns-query',
  ];

  /// 实际写进配置的 nameserver：开关打开且填了才覆盖，否则用默认
  List<String> get effectiveNameservers =>
      dnsOverride && dnsServers.isNotEmpty ? dnsServers : kDefaultNameservers;

  /// 生成 tun 段；关着就返回空列表（配置里不出现 tun 键，行为与之前完全一致）
  List<String> tunLines() {
    if (!tun) return const [];
    return const [
      'tun:',
      '  enable: true',
      '  stack: mixed',
      '  auto-route: true',
      '  auto-detect-interface: true',
      '  dns-hijack:',
      '    - any:53',
      '',
    ];
  }
}

class ProviderSpec {
  const ProviderSpec.http(this.url) : type = 'http', filePath = '';
  const ProviderSpec.file(this.filePath) : type = 'file', url = '';

  final String type;
  final String url;
  final String filePath;
}

/// 一个实例只开一个 mixed 入站，不写 listeners，保证「一个实例一个端口」
String buildConfig(
  Instance inst, [
  ProviderSpec? provider,
  NetOptions net = const NetOptions(),
]) {
  final lines = <String>[
    '# 本文件由 EgressNest 生成，实例启动时会整体覆盖',
    '# instance: ${inst.id}  ${inst.name}',
    '',
    'mixed-port: ${inst.port}',
    'allow-lan: false',
    'bind-address: 127.0.0.1',
    ...net.egressLines(),
    'mode: ${inst.mode.isEmpty ? 'rule' : inst.mode}',
    'log-level: warning',
    'ipv6: ${net.ipv6}',
    'unified-delay: true',
    'tcp-concurrent: true',
    'external-controller: 127.0.0.1:${inst.ctrlPort}',
    'secret: ${_q(inst.secret)}',
    '',
    ...net.tunLines(),
    'profile:',
    '  store-selected: true',
    '  store-fake-ip: true',
    '',
    'dns:',
    '  enable: true',
    '  ipv6: ${net.dnsIpv6}',
    '  enhanced-mode: fake-ip',
    '  fake-ip-range: 198.18.0.1/16',
    '  default-nameserver:',
    '    - 223.5.5.5',
    '    - 119.29.29.29',
    '  nameserver:',
    for (final server in net.effectiveNameservers) '    - $server',
    '  proxy-server-nameserver:',
    '    - https://223.5.5.5/dns-query',
    '',
  ];

  if (provider != null) {
    lines.add('proxy-providers:');
    lines.add('  sub:');
    lines.add('    type: ${provider.type}');
    if (provider.type == 'http') {
      lines.add('    url: ${_q(provider.url)}');
      lines.add('    path: ./providers/sub.yaml');
      lines.add('    interval: 3600');
    } else {
      lines.add('    path: ${_q(provider.filePath)}');
    }
    lines.addAll([
      '    health-check:',
      '      enable: true',
      '      url: $kHealthUrl',
      '      interval: 600',
      '',
      // PROXY 的第一项是 AUTO(url-test)：内核启动后会自动挑一个健康节点，
      // 不会再默认落在订阅第一条（真机上那是 `☁️ FRONT` 跳板，选中它端口全 502）。
      'proxy-groups:',
      '  - name: AUTO',
      '    type: url-test',
      '    use:',
      '      - sub',
      '    exclude-filter: ${_q(kFakeNodeFilter)}',
      '    url: $kHealthUrl',
      '    interval: 300',
      '    tolerance: 50',
      '  - name: PROXY',
      '    type: select',
      '    proxies:',
      '      - AUTO',
      '    use:',
      '      - sub',
      '    exclude-filter: ${_q(kFakeNodeFilter)}',
    ]);
  } else {
    lines.addAll([
      'proxy-groups:',
      '  - name: PROXY',
      '    type: select',
      '    proxies:',
      '      - DIRECT',
    ]);
  }

  lines.addAll([
    '',
    'rules:',
    '  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve',
    '  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve',
    '  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve',
    '  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve',
    '  - MATCH,PROXY',
    '',
  ]);

  return lines.join('\n');
}

/// 节点池模式：把选中的节点直接内联进配置（节点来自共享池，不再按端口重复导入订阅）
///
/// - [candidates]：这个端口档案可用的节点（单个节点 / 某地区全部节点 / 整条订阅）
/// - [current]：当前应该排在第一位（select 组默认选中第一项）
/// - [processRules]：写进这份配置的 PROCESS-NAME 规则（只有该进程流量进内核/TUN 才生效）
/// - [extraProxies]：只写进 proxies 但不进选择组的节点（链式代理的跳板，如 dialer-proxy 引用的节点）
String buildPoolConfig(
  Instance inst,
  List<PoolNode> candidates, {
  String? current,
  List<String> processRules = const [],
  List<PoolNode> extraProxies = const [],
  RuleSetOptions ruleSets = const RuleSetOptions(),
  NetOptions net = const NetOptions(),
}) {
  final ordered = <PoolNode>[];
  if (current != null && current.isNotEmpty) {
    for (final node in candidates) {
      if (node.name == current) ordered.add(node);
    }
  }
  for (final node in candidates) {
    if (!ordered.any((n) => n.name == node.name)) ordered.add(node);
  }

  final lines = <String>[
    '# 本文件由 EgressNest 生成，端口档案启动时会整体覆盖',
    '# profile: ${inst.id}  ${inst.name}',
    '',
    'mixed-port: ${inst.port}',
    'allow-lan: ${inst.allowLan}',
    'bind-address: ${inst.allowLan ? '0.0.0.0' : '127.0.0.1'}',
    ...net.egressLines(),
    'mode: ${inst.mode.isEmpty ? 'rule' : inst.mode}',
    'log-level: warning',
    'ipv6: ${net.ipv6}',
    'udp: ${inst.udp}',
    'unified-delay: true',
    'tcp-concurrent: true',
    'external-controller: 127.0.0.1:${inst.ctrlPort}',
    'secret: ${_q(inst.secret)}',
    '',
    ...net.tunLines(),
    // 局域网共享：默认关。开了没填账号就等于同网段谁都能用，所以只认「有账号」的配置
    if (inst.allowLan && inst.lanUser.trim().isNotEmpty) ...[
      'authentication:',
      '  - ${_q('${inst.lanUser.trim()}:${inst.lanPass}')}',
      '',
    ],
    'profile:',
    '  store-selected: true',
    '  store-fake-ip: true',
    '',
    'dns:',
    '  enable: true',
    '  ipv6: ${net.dnsIpv6}',
    '  enhanced-mode: fake-ip',
    '  fake-ip-range: 198.18.0.1/16',
    '  default-nameserver:',
    '    - 223.5.5.5',
    '    - 119.29.29.29',
    '  nameserver:',
    for (final server in net.effectiveNameservers) '    - $server',
    '  proxy-server-nameserver:',
    '    - https://223.5.5.5/dns-query',
    '',
  ];

  if (ordered.isEmpty) {
    // 池子里一个节点都没有：不写 proxies，PROXY 直接兜到 DIRECT 会「悄悄直连」，
    // 所以这里挂一个不存在的选择组，让连接明确失败；界面同时报错。
    lines.addAll([
      'proxy-groups:',
      '  - name: PROXY',
      '    type: select',
      '    proxies:',
      '      - REJECT',
      '',
      'rules:',
      '  - MATCH,REJECT',
      '',
    ]);
    return lines.join('\n');
  }

  // 链式代理的跳板：dialer-proxy 指向的节点必须也在 proxies 里，否则内核直接 fatal
  // （Parse config error: proxy [x] dialer-proxy [y] not found）。订阅里还可能指向某个组名
  // （例如 "☁️ FRONT [家宽]"），我们不会生成那个组 —— 这种一律剔除该字段让节点直连，
  // 绝不因为一个跳板引用让整个端口起不来。
  final emittedNames = <String>{
    for (final node in ordered) node.name,
    for (final node in extraProxies) node.name,
  };
  Map<String, dynamic> cleanRaw(Map<String, dynamic> raw) {
    final ref = raw['dialer-proxy'];
    if (ref is! String || ref.isEmpty) return raw;
    if (emittedNames.contains(ref)) return raw;
    return Map<String, dynamic>.from(raw)..remove('dialer-proxy');
  }

  lines.add('proxies:');
  for (final node in ordered) {
    lines.addAll(_emitProxy(cleanRaw(node.raw)));
  }
  // 跳板节点：只写进 proxies，不进选择组（否则用户能把跳板当出口选）
  for (final node in extraProxies) {
    if (ordered.any((n) => n.name == node.name)) continue;
    lines.addAll(_emitProxy(cleanRaw(node.raw)));
  }
  lines.add('');
  lines.add('proxy-groups:');
  // AUTO 放在最前，PROXY 默认跟随它：即使配置里第一个节点已经挂了，
  // 内核也会自己挑一个能用的，不会一启动就「运行中但连不通」。
  lines.add('  - name: AUTO');
  lines.add('    type: url-test');
  lines.add('    url: $kHealthUrl');
  lines.add('    interval: 300');
  lines.add('    tolerance: 50');
  lines.add('    proxies:');
  for (final node in ordered) {
    lines.add('      - ${_q(node.name)}');
  }
  lines.add('  - name: PROXY');
  lines.add('    type: select');
  lines.add('    proxies:');
  lines.add('      - AUTO');
  for (final node in ordered) {
    lines.add('      - ${_q(node.name)}');
  }

  // 流媒体组：只在开了「流媒体走指定地区池」时生成。
  // 组里优先放该地区的节点（按节点名关键词匹配），一个都匹配不上就退回 PROXY 的成员，
  // 绝不生成一个空组（空组会让整份配置加载失败）。
  final streamRegion = ruleSets.streamRegion.toUpperCase();
  if (streamRegion.isNotEmpty) {
    final keys = regionKeywords(streamRegion);
    final picked = ordered
        .where((node) => keys.any((key) => node.name.contains(key)))
        .toList();
    final members = picked.isEmpty ? ordered : picked;
    lines.add('  - name: STREAM');
    lines.add('    type: url-test');
    lines.add('    url: $kHealthUrl');
    lines.add('    interval: 300');
    lines.add('    tolerance: 50');
    lines.add('    proxies:');
    for (final node in members) {
      lines.add('      - ${_q(node.name)}');
    }
    lines.add(
      '    # 指定地区 $streamRegion：匹配到 ${picked.length} 个节点${picked.isEmpty ? '，无匹配时用整池兜底' : ''}',
    );
  }

  lines.add('');
  lines.add('rules:');
  lines.addAll([
    '  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve',
    '  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve',
    '  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve',
    '  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve',
  ]);
  // 常用规则集：顺序 = 广告拦截 → 流媒体 → 国内直连 → 进程规则 → 兜底
  if (ruleSets.adBlock) {
    for (final domain in ruleSets.adSuffixes) {
      lines.add('  - DOMAIN-SUFFIX,${_q(domain)},REJECT');
    }
  }
  if (streamRegion.isNotEmpty) {
    for (final entry in kStreamPlatforms.entries) {
      for (final domain in entry.value) {
        lines.add('  - DOMAIN-SUFFIX,${_q(domain)},STREAM');
      }
    }
  }
  if (ruleSets.domesticDirect) {
    for (final domain in ruleSets.cnSuffixes) {
      lines.add('  - DOMAIN-SUFFIX,${_q(domain)},DIRECT');
    }
  }
  for (final process in processRules) {
    final name = process.trim();
    if (name.isEmpty) continue;
    lines.add('  - PROCESS-NAME,${_q(name)},PROXY');
  }
  lines.add('  - MATCH,PROXY');
  lines.add('');
  return lines.join('\n');
}

/// 写一条 proxy：键值对按 YAML 缩进展开（字符串统一走 JSON 双引号，含表情/中文都安全）
///
/// 缩进规则（真机 2026-12-27 踩过的坑）：子键位置必须由「父键实际所在列」推出来。
/// 旧实现把 '- ' 当两格缩进算，第一层子键算到第 4 列、和父键同列，
/// 于是 `reality-opts:` 的 `public-key` 被写成兄弟键 —— 内核读不到 REALITY 公钥，
/// 握手直接失败（香港1/日本1「无可用节点」的真因），端口看起来在跑但一个站都打不开。
List<String> _emitProxy(Map<String, dynamic> raw) {
  final lines = <String>[];
  var first = true;
  raw.forEach((key, value) {
    final prefix = first ? '  - ' : '    ';
    first = false;
    lines.addAll(_emitKeyValue(prefix, key, value));
  });
  if (lines.isEmpty) lines.add('  - {}');
  return lines;
}

/// 父键下一层的前缀：父键起始列 + 2
String _childPrefix(String prefix) => ' ' * (prefix.length + 2);

/// list 里的一个 Map：首键跟 `- `，其余键与首键同列
List<String> _emitMapInList(String dashIndent, Map<dynamic, dynamic> map) {
  final lines = <String>[];
  final keyCol = ' ' * (dashIndent.length + 2);
  var first = true;
  map.forEach((k, v) {
    final prefix = first ? '$dashIndent- ' : keyCol;
    first = false;
    lines.addAll(_emitKeyValue(prefix, '$k', v));
  });
  if (lines.isEmpty) lines.add('$dashIndent- {}');
  return lines;
}

List<String> _emitKeyValue(String prefix, String key, Object? value) {
  final name = _emitKey(key);
  final child = _childPrefix(prefix);
  if (value is Map) {
    final lines = <String>['$prefix$name:'];
    value.forEach((k, v) {
      lines.addAll(_emitKeyValue(child, '$k', v));
    });
    if (lines.length == 1) lines[0] = '$prefix$name: {}';
    return lines;
  }
  if (value is List) {
    final lines = <String>['$prefix$name:'];
    for (final item in value) {
      if (item is Map) {
        lines.addAll(_emitMapInList(child, item));
      } else if (item is List) {
        lines.addAll(_emitMapInList(child, {'value': item}));
      } else {
        lines.add('$child- ${_emitScalar(item)}');
      }
    }
    if (lines.length == 1) lines[0] = '$prefix$name: []';
    return lines;
  }
  return ['$prefix$name: ${_emitScalar(value)}'];
}

String _emitKey(String key) {
  if (RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(key)) return key;
  return _q(key);
}

String _emitScalar(Object? value) {
  if (value == null) return 'null';
  if (value is num || value is bool) return '$value';
  if (value is String) return _q(value);
  return _q('$value');
}

/// 整包生成的返回值：配置正文 + 组名/目标对不上等问题清单
class PackageConfigResult {
  const PackageConfigResult(this.text, this.issues);

  final String text;
  final List<String> issues;

  bool get ok => issues.isEmpty;
}

/// 按「订阅整包」生成内核配置：节点 + 订阅自带的策略组 + 规则 + 规则集 + DNS。
///
/// 口径（用户 2026-12-27 18:42 定版）：
/// - 订阅是整包，切换订阅就整包换；这里不掺别家订阅的组名/节点名，避免 MATCH 冲突；
/// - 用户自定义规则是**前置覆盖层**（[overrideRules] 排在最前面，先命中先用）；
/// - 各组选过的节点按订阅记忆（[groupPicks]），选中的成员排到组内第一项；
/// - 规则指向的组/节点在订阅里不存在时，替换成订阅的主出口组并写进 issues（绝不静默丢规则）。
PackageConfigResult buildPackageConfig(
  Instance inst,
  SubPackage pkg, {
  List<String> overrideRules = const [],
  Map<String, String> groupPicks = const {},
  List<String> processRules = const [],
  NetOptions net = const NetOptions(),
  bool usePackageDns = true,
  List<String> issues = const [],
}) {
  final problems = <String>[...issues];
  final nodes = <Map<String, dynamic>>[];
  for (final raw in pkg.proxies) {
    final name = '${raw['name'] ?? ''}'.trim();
    final server = '${raw['server'] ?? ''}'.trim();
    final type = '${raw['type'] ?? ''}'.trim().toLowerCase();
    if (name.isEmpty || server.isEmpty) continue;
    if (!kProxyTypes.contains(type)) continue;
    if (kInfoRowWords.any((word) => name.contains(word))) continue;
    nodes.add(raw);
  }
  final nodeNames = {for (final node in nodes) '${node['name']}'.trim()};
  final groupNames = {
    for (final group in pkg.groups)
      if (_safeGroupType('${group['type'] ?? 'select'}') != null)
        '${group['name'] ?? ''}'.trim(),
  }..remove('');

  final lines = <String>[
    '# 本文件由 EgressNest 生成（订阅整包：节点 + 策略组 + 规则 + 规则集 + DNS）',
    '# profile: ${inst.id}  ${inst.name}',
    '',
    'mixed-port: ${inst.port}',
    'allow-lan: ${inst.allowLan}',
    'bind-address: ${inst.allowLan ? '0.0.0.0' : '127.0.0.1'}',
    ...net.egressLines(),
    'mode: ${inst.mode.isEmpty ? 'rule' : inst.mode}',
    'log-level: warning',
    'ipv6: ${net.ipv6}',
    'udp: ${inst.udp}',
    'unified-delay: true',
    'tcp-concurrent: true',
    'external-controller: 127.0.0.1:${inst.ctrlPort}',
    'secret: ${_q(inst.secret)}',
    '',
    ...net.tunLines(),
    if (inst.allowLan && inst.lanUser.trim().isNotEmpty) ...[
      'authentication:',
      '  - ${_q('${inst.lanUser.trim()}:${inst.lanPass}')}',
      '',
    ],
    'profile:',
    '  store-selected: true',
    '  store-fake-ip: true',
    '',
  ];

  // DNS：订阅带 DNS 就原样用订阅的（用户口径：整包含 DNS）；订阅没写才用本应用默认
  final dns = usePackageDns ? pkg.dns : null;
  if (dns != null && dns.isNotEmpty) {
    lines.addAll(_emitKeyValue('', 'dns', dns));
  } else {
    lines.addAll([
      'dns:',
      '  enable: true',
      '  ipv6: ${net.dnsIpv6}',
      '  enhanced-mode: fake-ip',
      '  fake-ip-range: 198.18.0.1/16',
      '  default-nameserver:',
      '    - 223.5.5.5',
      '    - 119.29.29.29',
      '  nameserver:',
      for (final server in net.effectiveNameservers) '    - $server',
      '  proxy-server-nameserver:',
      '    - https://223.5.5.5/dns-query',
    ]);
  }
  lines.add('');

  if (nodes.isEmpty) {
    // 没有节点：不写 MATCH,DIRECT 偷偷直连，明确拒绝
    lines.addAll([
      'proxy-groups:',
      '  - name: PROXY',
      '    type: select',
      '    proxies:',
      '      - REJECT',
      '',
      'rules:',
      '  - MATCH,REJECT',
      '',
    ]);
    problems.add('订阅里没有可用节点，已生成「拒绝连接」配置（绝不直连）');
    return PackageConfigResult(lines.join('\n'), problems);
  }

  lines.add('proxies:');
  for (final node in nodes) {
    lines.addAll(_emitProxy(_cleanDialer(node, {...nodeNames, ...groupNames})));
  }
  lines.add('');

  // 策略组：把 use / include-all 展开成具体节点名（我们不引用 provider，避免路径问题）
  final emittedGroups = <String>[];
  final groupBlock = <String>[];
  // 整包也必须有应用自己的「总出口」组 PROXY：订阅里的组名千奇百怪，没有它，
  // 单端口只能去 GLOBAL 里挑，而 GLOBAL 默认可能是 DIRECT/REJECT（界面写着运行中、
  // 实际直连，等于假代理）。PROXY 成员 = 订阅里全部真节点，用户选过的排第一。
  if (nodeNames.isNotEmpty) {
    final proxyMembers = nodeNames.toList();
    final proxyPick = groupPicks['PROXY'];
    if (proxyPick != null && proxyMembers.contains(proxyPick)) {
      proxyMembers.remove(proxyPick);
      proxyMembers.insert(0, proxyPick);
    }
    groupBlock.add('  - name: PROXY');
    groupBlock.add('    type: select');
    groupBlock.add('    proxies:');
    for (final member in proxyMembers) {
      groupBlock.add('      - ${_q(member)}');
    }
    emittedGroups.add('PROXY');
  }
  for (final group in pkg.groups) {
    final name = '${group['name'] ?? ''}'.trim();
    final type = _safeGroupType('${group['type'] ?? 'select'}');
    if (name.isEmpty) continue;
    if (type == null) {
      problems.add('策略组「$name」的类型 ${group['type']} 不支持，已跳过该组');
      continue;
    }
    final members = <String>[];
    void add(String value) {
      final member = value.trim();
      if (member.isEmpty) return;
      if (!nodeNames.contains(member) &&
          !groupNames.contains(member) &&
          member != 'DIRECT' &&
          member != 'REJECT') {
        return;
      }
      if (!members.contains(member)) members.add(member);
    }

    final listed = group['proxies'];
    if (listed is List) {
      for (final item in listed) {
        add('$item');
      }
    }
    final useProviders = group['use'];
    final includeAll =
        group['include-all'] == true || group['include-all-proxies'] == true;
    if (includeAll || (useProviders is List && useProviders.isNotEmpty)) {
      for (final node in nodeNames) {
        add(node);
      }
    }
    if (members.isEmpty) {
      for (final node in nodeNames) {
        add(node);
      }
      problems.add('策略组「$name」里的成员在订阅里都不存在，已用全部节点兜底');
    }
    if (members.isEmpty) continue;

    // 组内选择记忆：用户在这个订阅上选过的节点排到第一项
    final pick = groupPicks[name];
    if (pick != null && pick.isNotEmpty && members.contains(pick)) {
      members.remove(pick);
      members.insert(0, pick);
    }

    groupBlock.add('  - name: ${_q(name)}');
    groupBlock.add('    type: $type');
    if (group['url'] is String && '${group['url']}'.isNotEmpty) {
      groupBlock.add('    url: ${_q('${group['url']}')}');
    } else if (type == 'url-test' ||
        type == 'fallback' ||
        type == 'load-balance') {
      groupBlock.add('    url: $kHealthUrl');
    }
    if (group['interval'] is num) {
      groupBlock.add('    interval: ${(group['interval'] as num).toInt()}');
    } else if (type == 'url-test' ||
        type == 'fallback' ||
        type == 'load-balance') {
      groupBlock.add('    interval: 300');
    }
    if (group['tolerance'] is num) {
      groupBlock.add('    tolerance: ${(group['tolerance'] as num).toInt()}');
    }
    if (group['lazy'] is bool) {
      groupBlock.add('    lazy: ${group['lazy']}');
    }
    groupBlock.add('    proxies:');
    for (final member in members) {
      groupBlock.add('      - ${_q(member)}');
    }
    emittedGroups.add(name);
  }

  // 订阅里一个能用的组都没有：自己补一个 select，绝不 MATCH,DIRECT
  String fallbackGroup;
  if (emittedGroups.isEmpty) {
    final name = 'PROXY';
    groupBlock.addAll([
      '  - name: PROXY',
      '    type: select',
      '    proxies:',
      for (final node in nodeNames) '      - ${_q(node)}',
    ]);
    emittedGroups.add(name);
    problems.add('订阅里没有可用的策略组，已补一个 select 组承载出口');
  }
  fallbackGroup = pkg.primaryGroup;
  if (!emittedGroups.contains(fallbackGroup)) {
    fallbackGroup = emittedGroups.first;
  }
  lines.add('proxy-groups:');
  lines.addAll(groupBlock);
  lines.add('');

  // 规则集：原样写回；本地文件型规则集找不到文件的，跳过并连同引用它的 RULE-SET 一起报出来
  final validTargets = {
    ...nodeNames,
    ...emittedGroups,
    'DIRECT',
    'REJECT',
    'PASS',
  };
  final providerBlock = <String>[];
  final droppedProviders = <String>{};
  pkg.ruleProviders.forEach((key, value) {
    if (value is! Map<String, dynamic>) return;
    final type = '${value['type'] ?? 'http'}';
    if (type == 'file') {
      final path = '${value['path'] ?? ''}';
      if (path.isEmpty) {
        droppedProviders.add(key);
        problems.add('规则集「$key」是本地文件型但没写 path，已跳过');
        return;
      }
    }
    providerBlock.addAll(_emitKeyValue('  ', key, value));
  });
  if (providerBlock.isNotEmpty) {
    lines.add('rule-providers:');
    lines.addAll(providerBlock);
    lines.add('');
  }

  // 规则：覆盖层 → 订阅原规则 → 兜底 MATCH
  final ruleLines = <String>[];
  for (final rule in overrideRules) {
    final text = rule.trim();
    if (text.isNotEmpty) ruleLines.add('  - $text');
  }
  var replaced = 0;
  var dropped = 0;
  for (final raw in pkg.rules) {
    final text = raw.trim();
    if (text.isEmpty) continue;
    final parts = _splitRuleTopLevel(text);
    final type = parts.first.trim().toUpperCase();
    if (type == 'RULE-SET') {
      if (parts.length < 3) {
        dropped++;
        problems.add('规则格式不完整，已跳过：$text');
        continue;
      }
      final provider = parts[1].trim();
      if (droppedProviders.contains(provider)) {
        dropped++;
        problems.add('规则集「$provider」没写进配置，引用它的规则已跳过：$text');
        continue;
      }
    }
    final targetIndex = type == 'MATCH' ? 1 : 2;
    if (parts.length <= targetIndex) {
      dropped++;
      problems.add('规则缺少目标，已跳过：$text');
      continue;
    }
    final target = parts[targetIndex].trim();
    if (!validTargets.contains(target)) {
      parts[targetIndex] = fallbackGroup;
      replaced++;
      problems.add('规则目标「$target」不在订阅里，已改指「$fallbackGroup」：$text');
      ruleLines.add('  - ${parts.join(',')}');
      continue;
    }
    ruleLines.add('  - $text');
  }
  for (final process in processRules) {
    final name = process.trim();
    if (name.isEmpty) continue;
    ruleLines.add('  - PROCESS-NAME,${_q(name)},$fallbackGroup');
  }
  final hasMatch = pkg.rules.any(
    (rule) => rule.trim().toUpperCase().startsWith('MATCH'),
  );
  if (!hasMatch) {
    ruleLines.add('  - MATCH,$fallbackGroup');
  }
  lines.add('rules:');
  lines.addAll(ruleLines);
  lines.add('');

  if (replaced > 0 || dropped > 0) {
    problems.add(
      '订阅规则共 ${pkg.rules.length} 条：$replaced 条目标被改指主组、$dropped 条被跳过',
    );
  }
  return PackageConfigResult(lines.join('\n'), problems);
}

/// 组类型白名单：mihomo 只认这些；relay 之类不在这里，宁可跳过也不生成坏组
String? _safeGroupType(String raw) {
  final type = raw.trim();
  const ok = {'select', 'url-test', 'fallback', 'load-balance'};
  return ok.contains(type) ? type : null;
}

/// dialer-proxy 指向跳板节点/组：目标存在就保留，否则删掉字段让节点直连
Map<String, dynamic> _cleanDialer(Map<String, dynamic> raw, Set<String> known) {
  final ref = raw['dialer-proxy'];
  if (ref is! String || ref.isEmpty) return raw;
  if (known.contains(ref)) return raw;
  return Map<String, dynamic>.from(raw)..remove('dialer-proxy');
}

/// 规则按「顶层逗号」切分：AND/OR/NOT 规则里带括号和内部逗号
/// （例：AND,((DOMAIN-REGEX,x),(RULE-SET,ai)),AI服务）。
/// 以前直接 split(',') 把括号拆断，内核报 "missing )" 直接 fatal 起不来。
List<String> _splitRuleTopLevel(String text) {
  final out = <String>[];
  final buffer = StringBuffer();
  var depth = 0;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (ch == '(') depth++;
    if (ch == ')' && depth > 0) depth--;
    if (ch == ',' && depth == 0) {
      out.add(buffer.toString());
      buffer.clear();
    } else {
      buffer.write(ch);
    }
  }
  out.add(buffer.toString());
  return out;
}
