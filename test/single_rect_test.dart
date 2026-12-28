import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:egress_nest/app_state.dart';
import 'package:egress_nest/design/app_theme.dart';
import 'package:egress_nest/models.dart';
import 'package:egress_nest/store.dart';
import 'package:egress_nest/ui.dart';

void main() {
  testWidgets('单端口各窗口尺寸下卡片底边', (tester) async {
    final dir = Directory.systemTemp.createTempSync('mph_rect');
    final store = AppStore(dataDir: dir.path);
    store.instances.add(Instance(
      id: 'i_0',
      name: '吹雪',
      port: 17890,
      ctrlPort: 18890,
      secret: 'sec0',
      subscription: 'https://example.com/s0.yaml',
    ));
    final state = AppState(store);
    addTearDown(() {
      try {
        Directory(store.dataDir).deleteSync(recursive: true);
      } catch (_) {}
    });

    for (final s in <List<double>>[
      [640, 480],
      [2560, 1392],
      [1600, 900],
      [1100, 700],
      [900, 640],
    ]) {
      tester.view.physicalSize = Size(s[0], s[1]);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(MaterialApp(
        theme: MphTheme.dark(),
        home: HomePage(state: state),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('单端口').first);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      final cards = <String>[];
      for (final e in find.byType(Card).evaluate()) {
        final box = e.renderObject as RenderBox?;
        if (box == null || !box.hasSize || box.size.width < 60) continue;
        final pos = box.localToGlobal(Offset.zero);
        cards.add(
          'x=${pos.dx.toStringAsFixed(0)} y=${pos.dy.toStringAsFixed(0)} '
          'w=${box.size.width.toStringAsFixed(0)} '
          'h=${box.size.height.toStringAsFixed(0)} '
          'bottom=${(pos.dy + box.size.height).toStringAsFixed(0)}',
        );
      }
      // ignore: avoid_print
      print('[${s[0]}x${s[1]}] cards=${cards.length}');
      for (final c in cards) {
        // ignore: avoid_print
        print('  $c');
      }
    }
  });
}
