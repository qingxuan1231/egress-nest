import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:egress_nest/app_state.dart';
import 'package:egress_nest/design/app_theme.dart';
import 'package:egress_nest/kernel.dart';
import 'package:egress_nest/store.dart';
import 'package:egress_nest/ui.dart';

/// 用户 2026-12-28 报的 bug：从别的页切回总览，设定的「几分钟检测站点连通性」
/// 会被重置并立刻重测一遍。
///
/// 根因：周期和到期时间原来存在卡片的 State 里，卡片随页面销毁重建，
/// 重建后又「立刻补一枪」。现在周期/到期时间/正在测都挂在 AppState 上，
/// 每秒心跳按到期判定，切页不经过排程，所以既不重排计时也不重测。
void main() {
  test('切页不重测：到期前 tick 不触发，到期才触发，结果与倒计时都保留', () async {
    final dir = Directory.systemTemp.createTempSync('mph_sites_sched');
    final store = AppStore(dataDir: dir.path);
    final state = AppState(store);
    addTearDown(() {
      state.siteProbeTargetOverride = null;
      state.siteProbeHook = null;
      try {
        Directory(store.dataDir).deleteSync(recursive: true);
      } catch (_) {}
    });

    var calls = 0;
    state.siteProbeTargetOverride = (port: 17890, node: 'test-node', label: '测试口');
    state.siteProbeHook = (port, site) async {
      calls++;
      return SiteProbeResult(site: site, ok: true, ms: 20);
    };

    // 首轮：从没测过 → 心跳立刻测一轮
    state.tickSites();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(calls, greaterThan(0), reason: '首轮应自动测');
    final firstCalls = calls;
    final firstAt = state.siteResultsAt;
    final firstNext = state.sitesNextAt;
    expect(state.siteResults.length, state.sites.length);
    expect(firstNext, greaterThan(DateTime.now().millisecondsSinceEpoch),
        reason: '测完要排下一次到期时间');

    // 模拟「切到别的页再切回来」：页面只会重建卡片，不会再调 probeSites。
    // 这里直接按心跳走几轮，到期前一律不许再打端口。
    for (var i = 0; i < 3; i++) {
      state.tickSites();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(calls, firstCalls, reason: '没到期不许重测（切页不重置计时）');
    expect(state.siteResultsAt, firstAt, reason: '上次结果时间不许被重置');
    expect(state.sitesNextAt, firstNext, reason: '下次到期时间不许被重排');

    // 手动检测：立即触发，且结果与到期时间一起更新
    await state.probeSites();
    expect(calls, greaterThan(firstCalls), reason: '手动检测要立即测');
    expect(state.sitesNextAt, greaterThan(firstNext - 1));

    // 把到期时间拨到过去：这才允许自动测第二轮
    final beforeDue = calls;
    state.sitesNextAt = DateTime.now().millisecondsSinceEpoch - 1;
    state.tickSites();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(calls, greaterThan(beforeDue), reason: '到期了才测');
  });

  test('不自动（0 分钟）：心跳永远不测，只能手动', () async {
    final dir = Directory.systemTemp.createTempSync('mph_sites_manual');
    final store = AppStore(dataDir: dir.path);
    final state = AppState(store);
    addTearDown(() {
      state.siteProbeTargetOverride = null;
      state.siteProbeHook = null;
      try {
        Directory(store.dataDir).deleteSync(recursive: true);
      } catch (_) {}
    });

    var calls = 0;
    state.siteProbeTargetOverride = (port: 17890, node: 'n', label: '口');
    state.siteProbeHook = (port, site) async {
      calls++;
      return SiteProbeResult(site: site, ok: true, ms: 10);
    };
    state.setSitesInterval(0);
    expect(state.sitesIntervalMin, 0);

    for (var i = 0; i < 3; i++) {
      state.tickSites();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(calls, 0, reason: '不自动就不许自己测');
    expect(state.sitesNextAt, 0);

    await state.probeSites();
    expect(calls, greaterThan(0), reason: '手动仍要能测');
    expect(state.sitesNextAt, 0, reason: '不自动就没有下次到期时间');
  });
  testWidgets('页面上的「检测」按钮真能点：点一下立即开测', (tester) async {
    tester.view.physicalSize = const Size(1229, 784);
    tester.view.devicePixelRatio = 1.0;
    final dir = Directory.systemTemp.createTempSync('mph_sites_btn');
    final store = AppStore(dataDir: dir.path);
    final state = AppState(store);
    addTearDown(() {
      state.siteProbeTargetOverride = null;
      state.siteProbeHook = null;
      try {
        Directory(store.dataDir).deleteSync(recursive: true);
      } catch (_) {}
    });

    var calls = 0;
    state
      ..siteProbeTargetOverride = (port: 17890, node: 'n', label: '口')
      ..siteProbeHook = (port, site) async {
        calls++;
        return SiteProbeResult(site: site, ok: true, ms: 12);
      }
      ..setSitesInterval(0); // 关掉自动，剩下的只可能是手动

    await tester.pumpWidget(MaterialApp(
      theme: MphTheme.dark(),
      home: HomePage(state: state),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    final btn = find.text('检测');
    expect(btn, findsWidgets, reason: '页面上要有「检测」按钮');
    await tester.tap(btn.first, warnIfMissed: true);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
    expect(calls, greaterThan(0), reason: '点「检测」必须立即测，不许点了没反应');
  });
  testWidgets('卡片标题行右侧控件真能点：自定义站点图标能开对话框', (tester) async {
    tester.view.physicalSize = const Size(1229, 784);
    tester.view.devicePixelRatio = 1.0;
    final dir = Directory.systemTemp.createTempSync('mph_sites_icon');
    final store = AppStore(dataDir: dir.path);
    final state = AppState(store);
    addTearDown(() {
      state.siteProbeTargetOverride = null;
      state.siteProbeHook = null;
      try {
        Directory(store.dataDir).deleteSync(recursive: true);
      } catch (_) {}
    });
    state
      ..siteProbeTargetOverride = (port: 17890, node: 'n', label: '口')
      ..siteProbeHook = (port, site) async =>
          SiteProbeResult(site: site, ok: true, ms: 12);
    state.setSitesInterval(0);

    await tester.pumpWidget(MaterialApp(
      theme: MphTheme.dark(),
      home: HomePage(state: state),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    final icon = find.byIcon(Icons.tune_rounded);
    expect(icon, findsWidgets);
    await tester.tap(icon.first, warnIfMissed: true);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 400));
    // 对话框里有「恢复默认九站」按钮
    expect(find.textContaining('恢复默认九站'), findsWidgets,
        reason: '点标题行右侧的图标必须能开自定义站点对话框');
    await tester.tap(find.textContaining('取消').first);
    await tester.pump(const Duration(milliseconds: 200));
  });
}