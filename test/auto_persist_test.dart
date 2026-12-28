/// 单端口 AUTO 持久模式的自测（不需要内核，只验状态与落盘口径）：
/// 勾选状态只认 store.singleAuto，点 AUTO 常驻、手动选节点才退出、重启后仍是 AUTO。
/// 跑法：flutter test test\auto_persist_test.dart
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:egress_nest/app_state.dart';
import 'package:egress_nest/store.dart';

void main() {
  test('AUTO 是持久模式：点 AUTO 后落盘，重载/重启仍是 AUTO，手动选节点才退出', () async {
    final work = Directory.systemTemp.createTempSync('mph_auto');
    try {
      final store = AppStore(dataDir: work.path);
      store.singleNode = '手动选过的节点';
      store.singleAuto = false;
      await store.save();
      final app = AppState(store);

      // 1) 点 AUTO（端口没启动也照样记持久模式，勾选不能消失）
      await app.pickAutoSingle();
      expect(app.store.singleAuto, isTrue, reason: '点 AUTO 后持久字段必须是 true');
      expect(store.singleNode, isEmpty, reason: 'AUTO 模式下不许残留固定节点');
      expect(
        store.prefsFor(AppState.kSingleId).manualNode,
        isEmpty,
        reason: 'AUTO 模式不许留手动锁',
      );

      // 2) 落盘 → 重新加载（等价于切页/重启后读配置）
      final reloaded = AppStore(dataDir: work.path);
      await reloaded.load();
      expect(reloaded.singleAuto, isTrue, reason: 'settings.single.auto 没落盘');

      // 3) 切页之后仍是 AUTO：勾选只看持久字段，不看当前节点名
      expect(reloaded.singleAuto, isTrue);
      expect(reloaded.singleNode, isEmpty);

      // 4) 手动选具体节点 → 退出 AUTO 并且落盘
      final app2 = AppState(reloaded);
      await app2.preselectSingleNode('另一个节点');
      expect(reloaded.singleAuto, isFalse, reason: '手动选节点必须退出 AUTO');
      expect(reloaded.singleNode, '另一个节点');
      final reloaded2 = AppStore(dataDir: work.path);
      await reloaded2.load();
      expect(reloaded2.singleAuto, isFalse);
      expect(reloaded2.singleNode, '另一个节点');

      // 5) 再点 AUTO 恢复：清掉固定节点，勾选回来
      final app3 = AppState(reloaded2);
      await app3.pickAutoSingle();
      expect(reloaded2.singleAuto, isTrue);
      expect(reloaded2.singleNode, isEmpty);
    } finally {
      try {
        work.deleteSync(recursive: true);
      } catch (_) {}
    }
  });
}
