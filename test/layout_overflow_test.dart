import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:egress_nest/app_state.dart';
import 'package:egress_nest/design/app_theme.dart';
import 'package:egress_nest/models.dart';
import 'package:egress_nest/store.dart';
import 'package:egress_nest/ui.dart';

/// 回归：8 个页面在 640~1900 逻辑宽下都不许出现 RenderFlex 横向溢出。
///
/// 真机上曾出现「页面右侧露出一条 20px 宽的竖排残字」，根因就是卡片标题行
/// 没有可压缩的子项、标题一长就把整行撑宽 6.5px，超出部分被窗口右缘裁掉。
void main() {
  testWidgets('各宽度下 8 页无横向溢出', (tester) async {
    final prev = FlutterError.onError;
    final errors = <String>[];
    FlutterError.onError = (FlutterErrorDetails d) {
      errors.add(d.exceptionAsString());
      prev?.call(d);
    };
    addTearDown(() => FlutterError.onError = prev);

    final dir = Directory.systemTemp.createTempSync('mph_ovf');
    final store = AppStore(dataDir: dir.path);
    for (var i = 0; i < 5; i++) {
      store.instances.add(Instance(
        id: 'i_$i',
        name: ['吹雪', '云家宽-2', '纯净家宽', '云家宽', '在线订阅'][i],
        port: 17890 + i,
        ctrlPort: 18890 + i,
        secret: 'sec$i',
        subscription: 'https://example.com/s$i.yaml',
      ));
    }
    final state = AppState(store);
    addTearDown(() {
      try {
        Directory(store.dataDir).deleteSync(recursive: true);
      } catch (_) {}
    });

    const pages = <String>['总览', '流量', '测速', '订阅', '规则', '设置', '连接', '关于'];
    final bad = <String>[];

    for (final w in <double>[640, 700, 800, 1000, 1200, 1400, 1900]) {
      tester.view.physicalSize = Size(w, 800);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(MaterialApp(
        theme: MphTheme.dark(),
        home: HomePage(state: state),
      ));
      await tester.pump(const Duration(milliseconds: 300));

      for (final label in pages) {
        final nav = find.text(label);
        if (nav.evaluate().isEmpty) {
          bad.add('[$w] $label：找不到导航项');
          continue;
        }
        errors.clear();
        await tester.tap(nav.first);
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump(const Duration(milliseconds: 250));
        final err = tester.takeException();
        for (final e in errors) {
          bad.add('[$w] $label：$e');
        }
        if (err != null) bad.add('[$w] $label：${err.toString()}');
      }
    }

    expect(bad, isEmpty, reason: bad.join('\n'));
  });
}
