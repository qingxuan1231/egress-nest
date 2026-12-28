import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:egress_nest/app_state.dart';
import 'package:egress_nest/design/app_theme.dart';
import 'package:egress_nest/models.dart';
import 'package:egress_nest/store.dart';
import 'package:egress_nest/ui.dart';

void main() {
  testWidgets('多端口总览：并列两卡与流量卡矩形', (tester) async {
    final dir = Directory.systemTemp.createTempSync('mph_rect2');
    final store = AppStore(dataDir: dir.path);
    for (var i = 0; i < 8; i++) {
      store.instances.add(Instance(
        id: 'i_$i',
        name: '端口${i + 1}',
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

    for (final w in <double>[880, 1229, 2048]) {
      tester.view.physicalSize = Size(w, w < 800 ? 560 : 784);
      tester.view.devicePixelRatio = 1.0;
      final errors = <String>[];
      final prev = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d.exceptionAsString());
      await tester.pumpWidget(MaterialApp(
        theme: MphTheme.dark(),
        home: HomePage(state: state),
      ));
      await tester.pump(const Duration(milliseconds: 400));
      FlutterError.onError = prev;
      String rectOf(String text) {
        final f = find.text(text);
        if (f.evaluate().isEmpty) return '找不到 $text';
        final r = tester.getRect(f.first);
        final card = find.ancestor(of: f.first, matching: find.byType(Card));
        final cr = card.evaluate().isEmpty ? null : tester.getRect(card.first);
        return '$text text=$r card=$cr';
      }

      // ignore: avoid_print
      print('== $w 视口');
      for (final t in <String>['本地端口', '端口速览', '全局流量', '站点连通性', '端口档案']) {
        // ignore: avoid_print
        print(rectOf(t));
      }
      // ignore: avoid_print
      print('overflow=${errors.length} ${errors.map((e) => e.split('\n').first).toList()}');
    }
  });
}
