/// 删掉的订阅不许在重启后复活的自测（不需要内核，只验存储口径）。
///
/// 复现路径（用户 2026-12-28 实机反馈「删除的订阅，重启之后又出现」）：
///   load() 会把单端口历史 single.subs / 单端口当前订阅 / 实例订阅里的地址
///   adoptSource() 收编回订阅库，于是删掉的订阅下次启动又出现在列表里。
/// 修法：removeProfile 记墓碑 deletedSubs 并落盘，adoptSource 见到墓碑跳过，
/// 用户重新 addProfile 同一地址时撤墓碑。
/// 跑法：flutter test test\deleted_sub_persist_test.dart
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:egress_nest/models.dart';
import 'package:egress_nest/store.dart';

void main() {
  test('删掉的订阅重启后不再被单端口历史/实例订阅收编回来', () async {
    final work = Directory.systemTemp.createTempSync('mph_delsub');
    try {
      final store = AppStore(dataDir: work.path);
      final keep = store.addProfile('保留', 'https://example.com/keep.yaml');
      final gone = store.addProfile('要删', 'https://example.com/gone.yaml');
      // 单端口用着它，历史里也留着它 —— 这两处正是复活的来源
      store.singleSubscription = gone.source;
      store.rememberSingleSubscription(gone.source);
      store.rememberSingleSubscription(keep.source);
      await store.save();

      // 删除并落盘（AppState.removeProfile 同样走 store.removeProfile + save）
      store.removeProfile(gone.id);
      expect(store.profiles.length, 1);
      expect(store.singleSubscription, isEmpty, reason: '单端口当前订阅指向已删项时必须清空');
      expect(
        store.singleSubscriptions.contains(gone.source),
        isFalse,
        reason: '单端口历史里不许再留着已删订阅',
      );
      await store.save();

      // 重启：重新 load 同一份 app.json
      final reloaded = AppStore(dataDir: work.path);
      await reloaded.load();
      expect(
        reloaded.profiles.map((item) => item.id),
        contains(keep.id),
        reason: '没删的订阅必须还在',
      );
      expect(
        reloaded.profiles.any((item) => item.source == gone.source),
        isFalse,
        reason: '删掉的订阅重启后又出现了（adoptSource 复活）',
      );

      // 墓碑已落盘
      final raw = jsonDecode(await File(reloaded.stateFile).readAsString())
          as Map<String, dynamic>;
      expect(raw['deletedSubs'], contains(gone.source));

      // 用户主动重新加回同一地址：墓碑要撤掉，加回来的不能再被吞
      reloaded.addProfile('要删', gone.source);
      await reloaded.save();
      final again = AppStore(dataDir: work.path);
      await again.load();
      expect(
        again.profiles.any((item) => item.source == gone.source),
        isTrue,
        reason: '重新添加的订阅被墓碑挡住了',
      );
    } finally {
      work.deleteSync(recursive: true);
    }
  });

  test('升级前就有残留：库里已有订阅时，单端口历史里的幽灵来源不再被收编', () async {
    final work = Directory.systemTemp.createTempSync('mph_delsub_up');
    try {
      final store = AppStore(dataDir: work.path);
      final keep = store.addProfile('保留', 'https://example.com/keep.yaml');
      // 模拟老版本留下的 app.json：库里只有 keep，但单端口历史里还有一条已删地址
      store.singleSubscriptions
        ..clear()
        ..addAll([keep.source, 'https://example.com/ghost.yaml']);
      await store.save();

      final reloaded = AppStore(dataDir: work.path);
      await reloaded.load();
      expect(
        reloaded.profiles.any((item) => item.source == 'https://example.com/ghost.yaml'),
        isFalse,
        reason: '库里已有订阅时，历史里的幽灵地址被收编了（删除等于没删）',
      );
      expect(reloaded.singleSubscriptions.contains('https://example.com/ghost.yaml'), isFalse);
      expect(reloaded.singleSubscriptions, contains(keep.source));
    } finally {
      work.deleteSync(recursive: true);
    }
  });

  test('老配置（订阅库为空）仍按老规矩从单端口历史/实例收编，不丢订阅', () async {
    final work = Directory.systemTemp.createTempSync('mph_delsub_legacy');
    try {
      final seed = <String, dynamic>{
        'version': 1,
        'profiles': <dynamic>[],
        'single': {
          'subscription': 'https://example.com/legacy.yaml',
          'subs': ['https://example.com/legacy.yaml', 'https://example.com/legacy2.yaml'],
        },
      };
      await File('${work.path}${Platform.pathSeparator}app.json')
          .writeAsString(jsonEncode(seed));

      final store = AppStore(dataDir: work.path);
      await store.load();
      final sources = store.profiles.map((item) => item.source).toList();
      expect(sources, contains('https://example.com/legacy.yaml'));
      expect(sources, contains('https://example.com/legacy2.yaml'));
      expect(store.singleSubscription, 'https://example.com/legacy.yaml');
    } finally {
      work.deleteSync(recursive: true);
    }
  });

  test('实例绑着已删订阅时：重启不复活，端口绑定不被静默改掉', () async {
    final work = Directory.systemTemp.createTempSync('mph_delsub_inst');
    try {
      final store = AppStore(dataDir: work.path);
      final sub = store.addProfile('端口用的', 'https://example.com/inst.yaml');
      final inst = Instance(
        id: 'i1',
        name: '香港1',
        port: 17891,
        ctrlPort: 17892,
        secret: 'x',
        subscription: sub.source,
      );
      store.instances.add(inst);
      await store.save();

      store.removeProfile(sub.id);
      await store.save();

      final reloaded = AppStore(dataDir: work.path);
      await reloaded.load();
      expect(
        reloaded.profiles.any((item) => item.source == sub.source),
        isFalse,
        reason: '绑在端口上的已删订阅也被复活了',
      );
      expect(
        reloaded.find('i1')?.subscription,
        sub.source,
        reason: '删除订阅不许静默改端口绑定（出口会变）',
      );
    } finally {
      work.deleteSync(recursive: true);
    }
  });
}
