import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:egress_nest/app_state.dart';
import 'package:egress_nest/store.dart';

/// 用户 2026-12-28 报的 bug：「站点连通性」设了别的间隔，退出客户端重启又变回 1 分钟；
/// 另外新增「节点测延迟定时任务」也要能跨重启保留。
///
/// 根因：周期只存在 AppState 的内存字段里，load/save 里根本没有它。
/// 现在两个值都落在 app.json，AppState 只是读 store。
void main() {
  test('站点检测间隔落盘：改完重开（新 AppStore 读同一目录）仍是用户设的值', () async {
    final dir = Directory.systemTemp.createTempSync('mph_settings_persist');
    try {
      final store = AppStore(dataDir: dir.path);
      await store.load();
      final state = AppState(store);
      expect(state.sitesIntervalMin, 1, reason: '默认 1 分钟');
      state.setSitesInterval(7);
      // setSitesInterval 是 void + unawaited(save)：给落盘一点时间
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(store.sitesIntervalMin, 7);

      // 模拟「退出客户端后重新加载」
      final reopened = AppStore(dataDir: dir.path);
      await reopened.load();
      expect(reopened.sitesIntervalMin, 7, reason: '重开不许变回 1 分钟');
      expect(AppState(reopened).sitesIntervalMin, 7);
    } finally {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  test('节点测延迟定时任务落盘：默认关（0），设了之后重开仍是那个分钟数', () async {
    final dir = Directory.systemTemp.createTempSync('mph_node_probe_persist');
    try {
      final store = AppStore(dataDir: dir.path);
      await store.load();
      final state = AppState(store);
      expect(store.nodeProbeIntervalMin, 0, reason: '默认关：不再自动周期测延迟');
      await state.setNodeProbeIntervalMin(15);
      expect(store.nodeProbeIntervalMin, 15);

      final reopened = AppStore(dataDir: dir.path);
      await reopened.load();
      expect(reopened.nodeProbeIntervalMin, 15);

      // 关回来也要落盘
      await state.setNodeProbeIntervalMin(0);
      final again = AppStore(dataDir: dir.path);
      await again.load();
      expect(again.nodeProbeIntervalMin, 0);
    } finally {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });
}
