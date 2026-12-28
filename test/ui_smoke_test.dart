import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:egress_nest/app_state.dart';
import 'package:egress_nest/design/app_theme.dart';
import 'package:egress_nest/models.dart';
import 'package:egress_nest/store.dart';
import 'package:egress_nest/ui.dart';

/// 界面冒烟测试：五个页面在「宽屏 / 窄屏」和「深色 / 浅色」下各渲染一次，
/// 任何布局溢出、空指针、断言失败都会让测试失败。
void main() {
  late AppStore store;
  late AppState state;

  setUp(() {
    final dir = Directory.systemTemp.createTempSync('mph_ui_test');
    store = AppStore(dataDir: dir.path);
    store.instances.addAll([
      Instance(
        id: 'i_a',
        name: '云家宽-2',
        port: 17891,
        ctrlPort: 18891,
        secret: 'abc123',
        subscription: 'https://example.com/a.yaml',
        note: '测试实例',
      ),
      Instance(
          id: 'i_b',
          name: '直连口',
          port: 17892,
          ctrlPort: 18892,
          secret: 'def456',
          mode: 'direct'),
    ]);
    store.profiles.addAll([
      SubProfile(
        id: 's_a',
        name: '云家宽',
        source: 'https://example.com/a.yaml',
        size: 175688,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
      SubProfile(
        id: 's_b',
        name: '本地测试',
        source: r'E:\subs\local.yaml',
      ),
    ]);
    store.speedTargets.addAll(['https://speed.example.com/100mb.bin']);
    state = AppState(store);
  });

  tearDown(() {
    try {
      Directory(store.dataDir).deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> renderAll(WidgetTester tester, Size size, Brightness brightness) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(
      theme: brightness == Brightness.dark ? MphTheme.dark() : MphTheme.light(),
      home: HomePage(state: state),
    ));
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull, reason: '总览页渲染异常（$size / $brightness）');

    for (final label in ['流量', '测速', '订阅', '规则', '设置', '连接', '关于']) {
      final target = find.text(label);
      expect(target, findsWidgets, reason: '$label 入口没找到');
      await tester.tap(target.first);
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull, reason: '$label 页渲染异常（$size / $brightness）');
    }
  }

  testWidgets('宽屏 1340×880 · 深色', (tester) async {
    await renderAll(tester, const Size(1340, 880), Brightness.dark);
  });

  testWidgets('宽屏 1340×880 · 浅色', (tester) async {
    await renderAll(tester, const Size(1340, 880), Brightness.light);
  });

  testWidgets('窄屏 560×820 · 深色', (tester) async {
    await renderAll(tester, const Size(560, 820), Brightness.dark);
  });

  testWidgets('窄屏 480×760 · 浅色', (tester) async {
    await renderAll(tester, const Size(480, 760), Brightness.light);
  });

  /// 真机反馈：「窗口窄了只是把按钮缩小」，顶栏按钮被压成「全部启…」。
  /// 这里用用户真机窗口尺寸 1230×820 和更窄的 760×820 各渲染一次，断言：
  /// ① 按钮文字不再走省略号截断；② 窄窗操作整体换到第二行（真的重排，不是缩窄）。
  testWidgets('页头响应式：宽窗同排不截断 / 窄窗操作换行', (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    Future<void> pumpAt(Size s) async {
      tester.view.physicalSize = s;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(MaterialApp(
        theme: MphTheme.dark(),
        home: HomePage(state: state),
      ));
      await tester.pump(const Duration(milliseconds: 250));
      // 上次用例可能停在「关于」页，首页按上次页面恢复；这里显式回到总览
      final overview = find.text('总览');
      if (overview.evaluate().isNotEmpty) {
        await tester.tap(overview.first);
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    await pumpAt(const Size(1230, 820));
    expect(tester.takeException(), isNull, reason: '1230×820 渲染异常');
    // 页头分段控件里的「多实例」（12.5px）与窄窗底部导航里的同名标签（11px）要区分开
    Finder headSeg() => find.byWidgetPredicate((w) =>
        w is Text && w.data == '多实例' && (w.style?.fontSize ?? 0) > 12);
    // 用户定版：页头不放「多端口/单端口」标题，模式由最左侧分段控件表达
    expect(find.text('多端口'), findsNothing, reason: '页头标题应已去掉');
    final wideSeg = tester.getCenter(headSeg());
    final wideBtn = tester.getCenter(find.text('全部启动'));
    expect((wideSeg.dy - wideBtn.dy).abs() < 8, isTrue,
        reason: '宽窗分段控件与操作应同一行');
    expect(wideSeg.dx < 340, isTrue, reason: '分段控件应贴着内容区左侧');
    expect(tester.widget<Text>(find.text('全部启动')).overflow, isNull,
        reason: '按钮文字不许省略号截断');

    await pumpAt(const Size(760, 820));
    expect(tester.takeException(), isNull, reason: '760×820 渲染异常');
    final narrowSeg = tester.getCenter(headSeg());
    final narrowBtn = tester.getCenter(find.text('全部启动'));
    expect(narrowBtn.dy - narrowSeg.dy > 10, isTrue,
        reason: '窄窗操作应换到第二行');
    expect(narrowSeg.dx < narrowBtn.dx, isTrue,
        reason: '窄窗分段控件仍在左侧（按钮换到第二行右对齐）');
    expect(tester.widget<Text>(find.text('全部启动')).overflow, isNull,
        reason: '窄窗按钮文字同样不许截断');
  });

  testWidgets('侧栏可折叠（宽屏）', (tester) async {    tester.view.physicalSize = const Size(1340, 880);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(
      theme: MphTheme.dark(),
      home: HomePage(state: state),
    ));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('EgressNest'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.keyboard_double_arrow_left_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.text('EgressNest'), findsNothing);
    await tester.tap(find.byIcon(Icons.keyboard_double_arrow_right_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('EgressNest'), findsOneWidget);
  });
}

