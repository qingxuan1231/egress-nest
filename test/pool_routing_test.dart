import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:egress_nest/app_state.dart';
import 'package:egress_nest/config_gen.dart';
import 'package:egress_nest/models.dart';
import 'package:egress_nest/pac.dart';
import 'package:egress_nest/pool.dart';
import 'package:egress_nest/store.dart';
import 'package:path/path.dart' as p;

/// 造一条本地 Clash 订阅（只有 proxies 列表，够池子解析）
String _subYaml(List<Map<String, String>> proxies) {
  final buffer = StringBuffer('proxies:\n');
  for (final proxy in proxies) {
    buffer.writeln('  - name: "${proxy['name']}"');
    buffer.writeln('    type: ${proxy['type'] ?? 'ss'}');
    buffer.writeln('    server: ${proxy['server']}');
    buffer.writeln('    port: ${proxy['port']}');
    buffer.writeln('    cipher: aes-128-gcm');
    buffer.writeln('    password: ${proxy['password'] ?? 'pw'}');
  }
  buffer.writeln('rules:\n  - MATCH,DIRECT');
  return buffer.toString();
}

void main() {
  group('地区识别', () {
    test('国旗、中文、缩写都能认出来', () {
      expect(regionOf('🇯🇵 家宽JP-01-vpn'), 'JP');
      expect(regionOf('VG-KR-203.0.113.9'), 'KR');
      expect(regionOf('香港 01 高速'), 'HK');
      expect(regionOf('Singapore-GPT'), 'SG');
      expect(regionOf('美国 洛杉矶 02'), 'US');
      expect(regionOf('US-Plus-Premium'), 'US');
    });

    test('认不出的落进「其他」，不瞎猜', () {
      expect(regionOf('☁️ FRONT'), kRegionOther);
      expect(regionOf('node-01'), kRegionOther);
    });

    test('两字母缩写按 token 匹配，不会被 plus 里的 us 骗到', () {
      expect(regionOf('plus-node'), isNot('US'));
    });
  });

  group('节点池构建', () {
    late Directory dir;
    late AppStore store;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('mph_pool_');
      store = AppStore(dataDir: dir.path);
      Directory(p.join(dir.path, 'subs')).createSync(recursive: true);
    });

    tearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    void writeProfile(String id, String name, List<Map<String, String>> proxies) {
      final profile = store.addProfile(name, 'https://example.com/$id');
      profile
        ..localFile = 'subs/$id.yaml'
        ..updatedAt = DateTime.now().millisecondsSinceEpoch;
      File(p.join(dir.path, 'subs', '$id.yaml')).writeAsStringSync(_subYaml(proxies));
    }

    test('多条订阅合并，重复节点只留一条并记录来源', () async {
      writeProfile('a', '订阅A', [
        {'name': '🇭🇰 香港01', 'server': '1.1.1.1', 'port': '443'},
        {'name': '🇯🇵 日本01', 'server': '2.2.2.2', 'port': '443'},
      ]);
      writeProfile('b', '订阅B', [
        // 与 A 完全同一个服务器端口协议凭据 → 算重复
        {'name': '🇭🇰 香港-别名', 'server': '1.1.1.1', 'port': '443'},
        {'name': '🇺🇸 美国01', 'server': '3.3.3.3', 'port': '443'},
      ]);

      final snapshot = await PoolBuilder(store).build();
      expect(snapshot.nodes.length, 3);
      expect(snapshot.ofRegion('HK').length, 1);
      expect(snapshot.ofRegion('JP').length, 1);
      expect(snapshot.ofRegion('US').length, 1);
      // 重复的那个保留的是更高优先级订阅里的节点，且带来源
      expect(snapshot.ofRegion('HK').first.profileName, '订阅A');
      expect(snapshot.sources.firstWhere((s) => s.name == '订阅B').duplicates, 1);
      expect(snapshot.errors, isEmpty);
    });

    test('解析不出节点时明确报错，不假装有节点', () async {
      final profile = store.addProfile('空订阅', 'https://example.com/empty');
      profile
        ..localFile = 'subs/empty.yaml'
        ..updatedAt = DateTime.now().millisecondsSinceEpoch;
      File(p.join(dir.path, 'subs', 'empty.yaml')).writeAsStringSync('rules:\n  - MATCH,DIRECT');
      final snapshot = await PoolBuilder(store).build();
      expect(snapshot.nodes, isEmpty);
      expect(snapshot.errors.single, contains('没解析出节点'));
    });

    test('订阅优先级顺序决定重复节点保留谁', () async {
      writeProfile('a', '订阅A', [
        {'name': '🇭🇰 香港A', 'server': '1.1.1.1', 'port': '443'},
      ]);
      writeProfile('b', '订阅B', [
        {'name': '🇭🇰 香港B', 'server': '1.1.1.1', 'port': '443'},
      ]);
      final bId = store.profiles.firstWhere((profile) => profile.name == '订阅B').id;
      final snapshot = await PoolBuilder(store, order: [bId]).build();
      expect(snapshot.nodes.single.profileName, '订阅B');
    });
  });

  group('端口档案配置生成', () {
    Instance instance({String pickKind = 'region', String pickValue = 'JP'}) => Instance(
          id: 'i_test',
          name: '测试端口',
          port: 17990,
          ctrlPort: 18990,
          secret: 'sec',
          poolIds: const ['s_a'],
          pickKind: pickKind,
          pickValue: pickValue,
        );

    PoolNode node(String name, String server) => PoolNode(
          name: name,
          type: 'ss',
          server: server,
          port: 443,
          region: regionOf(name),
          profileId: 's_a',
          profileName: '订阅A',
          raw: {
            'name': name,
            'type': 'ss',
            'server': server,
            'port': 443,
            'cipher': 'aes-128-gcm',
            'password': 'pw',
            'udp': true,
          },
        );

    test('节点内联进 proxies，PROXY 组里当前节点排第一，进程规则与收尾规则都在', () {
      final config = buildPoolConfig(
        instance(),
        [node('🇯🇵 日本01', '2.2.2.2'), node('🇯🇵 日本02', '2.2.2.3')],
        current: '🇯🇵 日本02',
        processRules: ['chrome.exe'],
      );
      expect(config, contains('mixed-port: 17990'));
      expect(config, contains('bind-address: 127.0.0.1'));
      expect(config, contains('proxies:'));
      expect(config, contains('name: "🇯🇵 日本01"'));
      expect(config, contains('PROCESS-NAME,"chrome.exe",PROXY'));
      expect(config, contains('MATCH,PROXY'));
      final groupIndex = config.indexOf('proxy-groups:');
      final secondIndex = config.indexOf('"🇯🇵 日本02"', groupIndex);
      final firstIndex = config.indexOf('"🇯🇵 日本01"', groupIndex);
      expect(secondIndex, lessThan(firstIndex));
    });

    test('池子里没有节点时明确拒绝连接，不悄悄 DIRECT', () {
      final config = buildPoolConfig(instance(), const []);
      expect(config, contains('- REJECT'));
      expect(config, contains('MATCH,REJECT'));
      expect(config.contains('MATCH,DIRECT'), isFalse);
      expect(config.contains('proxy-groups:'), isTrue);
    });

    test('dialer-proxy 指向不存在的组时剔除该字段，不让内核 fatal 起不来', () {
      // 真机事故：订阅里某节点写 dialer-proxy: "☁️ FRONT [家宽]"（组名），
      // 我们不会生成那个组，内核直接 fatal: dialer-proxy not found
      PoolNode withRef(String name, String ref) => PoolNode(
            name: name,
            type: 'ss',
            server: '3.3.3.3',
            port: 443,
            region: regionOf(name),
            profileId: 's_a',
            profileName: '订阅A',
            raw: {
              'name': name,
              'type': 'ss',
              'server': '3.3.3.3',
              'port': 443,
              'cipher': 'aes-128-gcm',
              'password': 'pw',
              if (ref.isNotEmpty) 'dialer-proxy': ref,
            },
          );
      final config = buildPoolConfig(
        instance(),
        [
          withRef('🇯🇵 坏引用', '☁️ FRONT [家宽]'),
          withRef('🇯🇵 好引用', '🧩 跳板01'),
        ],
        extraProxies: [withRef('🧩 跳板01', '')],
      );
      expect(config.contains('FRONT'), isFalse);
      expect(config, contains('dialer-proxy: "🧩 跳板01"'));
    });
  });

  group('分流 PAC', () {
    test('后缀 / 精确 / 关键词三种匹配方式都写进 PAC 并按顺序命中', () {
      final pac = buildRoutePac(const [
        PacRoute('youtube.com', 17890),
        PacRoute('api.example.com', 17891, match: kMatchExact),
        PacRoute('goog', 17892, match: kMatchKeyword),
      ], 'DIRECT');
      expect(pac, contains('{ d: "youtube.com", p: 17890, m: 0 }'));
      expect(pac, contains('{ d: "api.example.com", p: 17891, m: 1 }'));
      expect(pac, contains('{ d: "goog", p: 17892, m: 2 }'));
      expect(pac, contains('host.indexOf(r.d) >= 0'));
    });
  });

  group('规则保存 / 冲突 / 模拟', () {
    late Directory dir;
    late AppStore store;
    late AppState state;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('mph_rules_');
      store = AppStore(dataDir: dir.path);
      store.instances.add(Instance(
        id: 'i_a',
        name: '端口A',
        port: 17890,
        ctrlPort: 18890,
        secret: 's',
      ));
      store.instances.add(Instance(
        id: 'i_b',
        name: '端口B',
        port: 17891,
        ctrlPort: 18891,
        secret: 's',
      ));
      state = AppState(store);
    });

    tearDown(() {
      state.dispose();
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('保存时同域名同匹配方式只留一条，关键词与后缀不同方式都保留', () async {
      await state.saveRoutes([
        RouteRule(domain: 'muse.ai', instanceId: 'i_a'),
        RouteRule(domain: 'MUSE.ai', instanceId: 'i_b'),
        RouteRule(domain: 'muse.ai', instanceId: 'i_a', match: kMatchKeyword),
        RouteRule(domain: 'github.com', instanceId: 'i_b'),
      ], '');
      expect(state.store.routeRules.length, 3);
      expect(state.store.routeRules.first.instanceId, 'i_a');
      expect(state.store.routeRules.where((r) => r.match == kMatchKeyword).length, 1);
    });

    test('停用的规则不写进 PAC', () async {
      await state.saveRoutes([
        RouteRule(domain: 'a.com', instanceId: 'i_a', enabled: false),
        RouteRule(domain: 'b.com', instanceId: 'i_b'),
      ], '');
      final routes = state.pacRoutes;
      expect(routes.length, 1);
      expect(routes.single.domain, 'b.com');
    });

    test('冲突检测抓出重复与被遮蔽', () async {
      await state.saveRoutes([
        RouteRule(domain: 'youtube.com', instanceId: 'i_a'),
        RouteRule(domain: 'www.youtube.com', instanceId: 'i_b'),
      ], '');
      final conflicts = state.routeConflicts();
      expect(conflicts[1], contains('先命中'));
    });

    test('规则模拟：命中哪条、走哪个端口、没命中走默认', () async {
      await state.saveRoutes([
        RouteRule(domain: 'youtube.com', instanceId: 'i_a'),
      ], 'i_b');
      final hit = state.simulateRoute('https://www.youtube.com/watch?v=1');
      expect(hit.kind, 'domain');
      expect(hit.title, contains('youtube.com'));
      expect(hit.detail, contains('端口A'));

      final miss = state.simulateRoute('example.org');
      expect(miss.title, contains('没有命中'));
      expect(miss.detail, contains('端口B'));
    });

    test('软件规则：模拟结果必须说明 PAC 不生效、要填端口', () async {
      await state.saveSoftwareRules([
        SoftwareRule(process: 'chrome.exe', instanceId: 'i_a'),
        SoftwareRule(process: 'CHROME.exe', instanceId: 'i_b'),
      ]);
      expect(state.store.softwareRules.length, 1);
      final sim = state.simulateRoute('chrome.exe');
      expect(sim.kind, 'process');
      expect(sim.detail, contains('PAC 看不到进程'));
      expect(sim.detail, contains('127.0.0.1:17890'));
    });
  });

  test('组类型大小写规范化：AUTO 不能被当成可选组', () {
    // 真机 bug：mihomo 返回 URLTest / Fallback / LoadBalance，
    // 早先按小写比，一个都没判中，于是对 AUTO 组 PUT 选节点（内核静默接受但出口不变）
    expect(isAutoGroupType('URLTest'), isTrue);
    expect(isAutoGroupType('url-test'), isTrue);
    expect(isAutoGroupType('Fallback'), isTrue);
    expect(isAutoGroupType('LoadBalance'), isTrue);
    expect(isAutoGroupType('load-balance'), isTrue);
    expect(isAutoGroupType('Selector'), isFalse);
    expect(isAutoGroupType(''), isFalse);
    final g = ProxyGroup(name: 'AUTO', type: 'URLTest', now: 'x', all: ['x']);
    expect(g.isAuto, isTrue);
  });
}
