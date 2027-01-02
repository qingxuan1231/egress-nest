/// 节点池：把多条订阅里的节点合成一个池子（按地区归类、跨订阅去重）。
///
/// 设计约束（对应用户要求）：
/// - 一条订阅只解析一次，结果缓存在内存里，所有端口档案共用同一份节点池；
/// - 每个节点都记着它来自哪条订阅，界面上要能看出来；
/// - 跨订阅去重按「协议 + 服务器 + 端口 + 凭据 + 入口区分位」判定，重复时保留延迟更低
///   的那条，延迟都没测过就按订阅优先级保留前面的。入口区分位 = SNI / 传输方式 / 路径 /
///   Host——同一台机器上共用 IP 的多个 SNI 入口、CDN 上不同路径的入口是真能出不同线路的
///   独立节点，不能当重复删掉（用户 2026-12-29：「万一是不同的节点」）；
/// - 解析不了（不是 Clash YAML、还没更新过）就明确报出来，不假装有节点。
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'l10n.dart';
import 'models.dart';
import 'store.dart';

/// 地区关键字表：先看国旗 emoji，再看中文，再看英文 token。
const Map<String, List<String>> kRegionKeywords = {
  'HK': ['香港', 'hongkong', 'hong kong', 'hk'],
  'JP': ['日本', '东京', '大阪', 'japan', 'tokyo', 'osaka', 'jp'],
  'SG': ['新加坡', '狮城', 'singapore', 'sg'],
  'US': [
    '美国',
    '洛杉矶',
    '西雅图',
    '圣何塞',
    '硅谷',
    '纽约',
    '达拉斯',
    'united states',
    'usa',
    'los angeles',
    'seattle',
    'san jose',
    'new york',
    'dallas',
    'us',
  ],
  'TW': ['台湾', '台北', 'taiwan', 'taipei', 'tw'],
  'KR': ['韩国', '首尔', 'korea', 'seoul', 'kr'],
  'GB': ['英国', '伦敦', 'britain', 'united kingdom', 'london', 'uk', 'gb'],
  'DE': ['德国', '法兰克福', 'germany', 'frankfurt', 'de'],
  'RU': ['俄罗斯', '莫斯科', 'russia', 'moscow', 'ru'],
  'CA': ['加拿大', 'canada', 'ca'],
  'AU': ['澳大利亚', '澳洲', 'australia', 'au'],
  'FR': ['法国', '巴黎', 'france', 'paris', 'fr'],
  'NL': ['荷兰', '阿姆斯特丹', 'netherlands', 'amsterdam', 'nl'],
  'IN': ['印度', 'india', 'in'],
  'TR': ['土耳其', 'turkey', 'tr'],
  'MY': ['马来西亚', 'malaysia', 'my'],
  'TH': ['泰国', 'thailand', 'th'],
  'VN': ['越南', 'vietnam', 'vn'],
};

const Map<String, String> kRegionFlags = {
  '🇭🇰': 'HK',
  '🇯🇵': 'JP',
  '🇸🇬': 'SG',
  '🇺🇸': 'US',
  '🇹🇼': 'TW',
  '🇰🇷': 'KR',
  '🇬🇧': 'GB',
  '🇩🇪': 'DE',
  '🇷🇺': 'RU',
  '🇨🇦': 'CA',
  '🇦🇺': 'AU',
  '🇫🇷': 'FR',
  '🇳🇱': 'NL',
  '🇮🇳': 'IN',
  '🇹🇷': 'TR',
  '🇲🇾': 'MY',
  '🇹🇭': 'TH',
  '🇻🇳': 'VN',
};

const String kRegionOther = 'OTHER';

/// 真正能作为出口的协议类型（订阅里的 select/url-test 组、信息行都在这个表外）
const Set<String> kProxyTypes = {
  'ss',
  'ssr',
  'vmess',
  'vless',
  'trojan',
  'hysteria',
  'hysteria2',
  'tuic',
  'anytls',
  'wireguard',
  'openvpn',
  'socks5',
  'http',
  'snell',
  'mieru',
  'ssh',
  'direct',
};

/// 订阅信息行（剩余流量/套餐到期/官网…）不是节点
const List<String> kInfoRowWords = [
  '剩余流量',
  '流量',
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
  '避免',
  '切勿',
  '禁止',
];

const Map<String, String> kRegionLabels = {
  'HK': '香港',
  'JP': '日本',
  'SG': '新加坡',
  'US': '美国',
  'TW': '台湾',
  'KR': '韩国',
  'GB': '英国',
  'DE': '德国',
  'RU': '俄罗斯',
  'CA': '加拿大',
  'AU': '澳大利亚',
  'FR': '法国',
  'NL': '荷兰',
  'IN': '印度',
  'TR': '土耳其',
  'MY': '马来西亚',
  'TH': '泰国',
  'VN': '越南',
  kRegionOther: '其他',
};

const Map<String, String> _kRegionLabelsJa = {
  '香港': '香港',
  '日本': '日本',
  '新加坡': 'シンガポール',
  '美国': 'アメリカ',
  '台湾': '台湾',
  '韩国': '韓国',
  '英国': 'イギリス',
  '德国': 'ドイツ',
  '俄罗斯': 'ロシア',
  '加拿大': 'カナダ',
  '澳大利亚': 'オーストラリア',
  '法国': 'フランス',
  '荷兰': 'オランダ',
  '印度': 'インド',
  '土耳其': 'トルコ',
  '马来西亚': 'マレーシア',
  '泰国': 'タイ',
  '越南': 'ベトナム',
  '其他': 'その他',
};

String regionLabel(String code) {
  final base = kRegionLabels[code] ?? code;
  if (L.isJa) return _kRegionLabelsJa[base] ?? base;
  return base;
}

/// 地区识别顺序：国旗 → 中文/英文长词 → 两字母缩写（按 token 精确匹配，避免 "us" 命中 "plus"）
String regionOf(String nodeName) {
  final name = nodeName.trim();
  if (name.isEmpty) return kRegionOther;
  for (final entry in kRegionFlags.entries) {
    if (name.contains(entry.key)) return entry.value;
  }
  final lower = name.toLowerCase();
  // 长词/中文先判（避免 "香港01" 被别的词抢走）
  var best = '';
  var bestLen = 0;
  for (final entry in kRegionKeywords.entries) {
    for (final word in entry.value) {
      // 两字母英文缩写留到 token 阶段（避免 front 命中 fr）；中文两字照常匹配
      if (_isShortCode(word)) continue;
      if (lower.contains(word) && word.length > bestLen) {
        best = entry.key;
        bestLen = word.length;
      }
    }
  }
  if (best.isNotEmpty) return best;
  final tokens = lower
      .split(RegExp(r'[^a-z0-9]+'))
      .where((t) => t.isNotEmpty)
      .toSet();
  for (final entry in kRegionKeywords.entries) {
    for (final word in entry.value) {
      if (!_isShortCode(word)) continue;
      if (tokens.contains(word)) return entry.key;
    }
  }
  return kRegionOther;
}

/// 只有「纯字母且长度 ≤2」才算缩写代码（HK/US/JP…），中文词不适用这条
bool _isShortCode(String word) =>
    word.length <= 2 && RegExp(r'^[a-z]+$').hasMatch(word);

/// 顺着 key 链往下取，遇到非 Map 或缺 key 就返回 null（不抛异常）
dynamic _dig(dynamic node, List<String> keys) {
  dynamic current = node;
  for (final key in keys) {
    if (current is Map && current.containsKey(key)) {
      current = current[key];
    } else {
      return null;
    }
  }
  return current;
}

/// 取第一个非空值并统一小写（去重 key 用，大小写不同不算不同入口）
String _pick(List<dynamic> values) {
  for (final value in values) {
    if (value == null) continue;
    final text = value is String ? value.trim() : '$value'.trim();
    if (text.isEmpty) continue;
    return text.toLowerCase();
  }
  return '';
}

/// 池子里的一个节点
class PoolNode {
  PoolNode({
    required this.name,
    required this.type,
    required this.server,
    required this.port,
    required this.region,
    required this.profileId,
    required this.profileName,
    required this.raw,
    this.delay = 0,
  });

  final String name;
  final String type;
  final String server;
  final int port;
  final String region;
  final String profileId;
  final String profileName;

  /// 订阅里那一项的原始 map，生成配置时原样写回去
  final Map<String, dynamic> raw;

  /// 最近一次测得的延迟（毫秒）；0 未测，-1 超时/失败
  int delay;

  String get dedupeKey {
    final credential =
        '${raw['uuid'] ?? raw['password'] ?? raw['auth'] ?? raw['psk'] ?? ''}';
    return '${type.toLowerCase()}|$server|$port|$credential|$_entrySig';
  }

  /// 入口区分位：同一个服务器 / 端口 / 凭据也可能不是同一个入口。
  /// 共用 IP 的多 SNI 入口、CDN 上不同路径、不同 Host、ws / grpc 不同传输，
  /// 都可能连到不同后端或走不同线路，这些差异必须进 key，否则会被当重复删掉。
  String get _entrySig {
    final sni = _pick([
      raw['sni'],
      raw['servername'],
      _dig(raw, ['tls-opts', 'sni']),
      _dig(raw, ['reality-opts', 'server-name']),
    ]);
    final network = _pick([
      raw['network'],
      _dig(raw, ['tls-opts', 'network']),
    ]);
    final path = _pick([
      raw['ws-path'],
      raw['grpc-service-name'],
      _dig(raw, ['ws-opts', 'path']),
      _dig(raw, ['http-opts', 'path']),
      _dig(raw, ['h2-opts', 'path']),
    ]);
    final host = _pick([
      raw['host'],
      _dig(raw, ['ws-opts', 'headers', 'Host']),
      _dig(raw, ['ws-opts', 'headers', 'host']),
      _dig(raw, ['http-opts', 'headers', 'Host']),
      _dig(raw, ['http-opts', 'headers', 'host']),
      _dig(raw, ['h2-opts', 'host']),
    ]);
    return 'sni=$sni|net=$network|path=$path|host=$host';
  }

  bool get usable => delay > 0;

  Map<String, dynamic> toJson() => {
    'name': name,
    'type': type,
    'server': server,
    'port': port,
    'region': region,
    'profileId': profileId,
    'profileName': profileName,
    'delay': delay,
  };
}

/// 一次池子构建的结果
class PoolSnapshot {
  PoolSnapshot({
    required this.nodes,
    required this.sources,
    required this.errors,
    required this.builtAt,
  });

  final List<PoolNode> nodes;
  final List<PoolSourceInfo> sources;
  final List<String> errors;
  final int builtAt;

  List<PoolNode> ofRegion(String region) =>
      nodes.where((n) => n.region == region).toList(growable: false);

  PoolNode? byName(String name) {
    for (final node in nodes) {
      if (node.name == name) return node;
    }
    return null;
  }

  /// 地区 → 节点数（按节点数从多到少，其他放最后）
  Map<String, int> get regionCounts {
    final map = <String, int>{};
    for (final node in nodes) {
      map[node.region] = (map[node.region] ?? 0) + 1;
    }
    final keys = map.keys.toList()
      ..sort((a, b) {
        if (a == kRegionOther) return 1;
        if (b == kRegionOther) return -1;
        return (map[b] ?? 0).compareTo(map[a] ?? 0);
      });
    return {for (final key in keys) key: map[key] ?? 0};
  }

  static final PoolSnapshot empty = PoolSnapshot(
    nodes: const [],
    sources: const [],
    errors: const [],
    builtAt: 0,
  );
}

/// 某条订阅在池子里的统计
class PoolSourceInfo {
  PoolSourceInfo({
    required this.profileId,
    required this.name,
    required this.nodes,
    required this.duplicates,
    this.error = '',
  });

  final String profileId;
  final String name;

  /// 这条订阅最终贡献的节点数（去重后）
  final int nodes;

  /// 因为与更高优先级订阅重复被丢掉的节点数
  final int duplicates;
  final String error;
}

/// 一份订阅 YAML 的体检结果（更新订阅前先验，绝不把好文件覆盖成空文件）
class SubInspection {
  const SubInspection({
    required this.rawCount,
    required this.usable,
    required this.duplicates,
    required this.reason,
  });

  /// YAML 里 proxies 的原始条数（含信息行、策略、不支持的协议）
  final int rawCount;

  /// 去重、剔掉信息行之后真正能当出口的节点数
  final int usable;

  /// 被去重掉的条数
  final int duplicates;

  /// 不可用时的人话原因
  final String reason;

  bool get ok => usable > 0;
}

/// 体检订阅内容：能不能解析、有没有真节点、去重后还剩几个。
///
/// 实机痛点（2026-12-27）：一条订阅更新完「去重后 0 节点」，旧节点也被新文件顶掉，
/// 端口直接空了，界面上还没有原因。所以更新前必须先验，不通过就保留旧文件。
SubInspection inspectSubYaml(String content) {
  final List<Map<String, dynamic>> parsed;
  try {
    parsed = _parseProxiesText(content);
  } catch (err) {
    return SubInspection(
      rawCount: 0,
      usable: 0,
      duplicates: 0,
      reason: '不是合法的 YAML（$err）',
    );
  }
  if (parsed.isEmpty) {
    return const SubInspection(
      rawCount: 0,
      usable: 0,
      duplicates: 0,
      reason: '没有 proxies 段（不是 Clash YAML，或内容被压缩过）',
    );
  }
  final seen = <String>{};
  var usable = 0;
  var duplicates = 0;
  var infoRows = 0;
  for (final raw in parsed) {
    final name = '${raw['name'] ?? ''}'.trim();
    final server = '${raw['server'] ?? ''}'.trim();
    final type = '${raw['type'] ?? ''}'.trim().toLowerCase();
    if (name.isEmpty || server.isEmpty) continue;
    if (!kProxyTypes.contains(type)) continue;
    if (kInfoRowWords.any((word) => name.contains(word))) {
      infoRows++;
      continue;
    }
    final credential =
        '${raw['uuid'] ?? raw['password'] ?? raw['auth'] ?? raw['psk'] ?? ''}';
    final key =
        '$type|$server|${(raw['port'] as num?)?.toInt() ?? 0}|$credential';
    if (!seen.add(key)) {
      duplicates++;
      continue;
    }
    usable++;
  }
  final reason = usable > 0
      ? ''
      : '解析到 ${parsed.length} 条 proxies，剔掉 $infoRows 条信息行、$duplicates 条重复后没有可用节点';
  return SubInspection(
    rawCount: parsed.length,
    usable: usable,
    duplicates: duplicates,
    reason: reason,
  );
}

/// 从订阅 YAML 里拿 proxies 列表（把 YamlMap 转成普通 Map）
List<Map<String, dynamic>> _parseProxiesText(String content) {
  final doc = loadYaml(content);
  if (doc is! YamlMap) return const [];
  final proxies = doc['proxies'];
  if (proxies is! YamlList) return const [];
  final result = <Map<String, dynamic>>[];
  for (final item in proxies) {
    final plain = PoolBuilder.plain(item);
    if (plain is Map<String, dynamic>) result.add(plain);
  }
  return result;
}

/// 构建节点池：按 [order]（订阅优先级，前面的优先）依次解析本地 YAML
class PoolBuilder {
  PoolBuilder(this.store, {this.order = const []});

  final AppStore store;

  /// 订阅优先级顺序（profile.id 列表）；不在列表里的排在后面，按 store.profiles 原顺序
  final List<String> order;

  List<SubProfile> get _orderedProfiles {
    final list = <SubProfile>[];
    for (final id in order) {
      for (final profile in store.profiles) {
        if (profile.id == id && !list.contains(profile)) list.add(profile);
      }
    }
    for (final profile in store.profiles) {
      if (!list.contains(profile)) list.add(profile);
    }
    return list;
  }

  Future<PoolSnapshot> build() async {
    final nodes = <PoolNode>[];
    final seen = <String, PoolNode>{};
    final sources = <PoolSourceInfo>[];
    final errors = <String>[];

    for (final profile in _orderedProfiles) {
      var contributed = 0;
      var duplicated = 0;
      var error = '';
      final path = _localPathFor(profile);
      if (path == null) {
        error = '还没有可用的本地副本，先在订阅页点一次「更新」';
      } else {
        try {
          final parsed = _parseProxies(await File(path).readAsString());
          if (parsed.isEmpty) {
            error = '这条订阅里没解析出节点（可能不是 Clash YAML，或被压缩过）';
          }
          for (final raw in parsed) {
            final node = _toNode(raw, profile);
            if (node == null) continue;
            final exists = seen[node.dedupeKey];
            if (exists != null) {
              duplicated++;
              // 重复时保留延迟更低的那条；都没测过就保留优先级更高的（已在前面）
              if (node.delay > 0 &&
                  (exists.delay <= 0 || node.delay < exists.delay)) {
                final index = nodes.indexOf(exists);
                if (index >= 0) nodes[index] = node;
                seen[node.dedupeKey] = node;
              }
              continue;
            }
            seen[node.dedupeKey] = node;
            nodes.add(node);
            contributed++;
          }
        } catch (err) {
          error = '解析失败：$err';
        }
      }
      if (error.isNotEmpty) errors.add('${profile.name}：$error');
      sources.add(
        PoolSourceInfo(
          profileId: profile.id,
          name: profile.name,
          nodes: contributed,
          duplicates: duplicated,
          error: error,
        ),
      );
    }

    return PoolSnapshot(
      nodes: nodes,
      sources: sources,
      errors: errors,
      builtAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// 订阅的本地 YAML：优先本地副本，其次直接把 source 当本地路径
  String? _localPathFor(SubProfile profile) {
    if (profile.localFile.isNotEmpty) {
      final file = File(p.join(store.dataDir, profile.localFile));
      if (file.existsSync()) return file.path;
    }
    if (!profile.isRemote) {
      final abs = p.isAbsolute(profile.source)
          ? profile.source
          : p.join(store.dataDir, profile.source);
      if (File(abs).existsSync()) return abs;
    }
    return null;
  }

  /// 从订阅 YAML 里拿 proxies 列表（把 YamlMap 转成普通 Map）
  List<Map<String, dynamic>> _parseProxies(String content) =>
      _parseProxiesText(content);

  PoolNode? _toNode(Map<String, dynamic> raw, SubProfile profile) {
    final name = '${raw['name'] ?? ''}'.trim();
    final server = '${raw['server'] ?? ''}'.trim();
    if (name.isEmpty || server.isEmpty) return null;
    final type = '${raw['type'] ?? ''}'.trim().toLowerCase();
    // 订阅里常混着「剩余流量 / 套餐到期 / 官网」这类信息行和策略组，
    // 它们不是节点：不能进节点列表、不能参与测速、更不能被自动选为出口。
    if (!kProxyTypes.contains(type)) return null;
    if (kInfoRowWords.any((word) => name.contains(word))) return null;
    final port = (raw['port'] as num?)?.toInt() ?? 0;
    return PoolNode(
      name: name,
      type: type,
      server: server,
      port: port,
      region: regionOf(name),
      profileId: profile.id,
      profileName: profile.name,
      raw: raw,
    );
  }

  static Object? plain(Object? node) {
    if (node is YamlMap) {
      final map = <String, dynamic>{};
      node.forEach((key, value) => map['$key'] = plain(value));
      return map;
    }
    if (node is YamlList) {
      return node.map(plain).toList();
    }
    return node;
  }
}
