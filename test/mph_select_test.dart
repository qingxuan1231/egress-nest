import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:egress_nest/ui.dart';

/// 回归：自绘下拉（MphSelect）点选项必须真的回调。
///
/// 真机事故：触发器和弹出层各用一个默认 groupId 的 TapRegion，点选项时这一下
/// 被触发器判成 outside，下拉在 pointer down 就被关掉，选中行收不到 up，
/// 表现是「点了新加坡，地区还是日本」。
void main() {
  testWidgets('点下拉选项能回调新值，且不会在按下时先关掉', (tester) async {
    var value = 'jp';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: StatefulBuilder(
            builder: (context, setState) => MphSelect<String>(
              value: value,
              options: const [
                MphOption('jp', '日本'),
                MphOption('sg', '新加坡'),
              ],
              onChanged: (next) => setState(() => value = next),
            ),
          ),
        ),
      ),
    ));

    // 打开下拉
    await tester.tap(find.text('日本'));
    await tester.pumpAndSettle();
    expect(find.text('新加坡'), findsOneWidget);

    // 点选项：必须回调，不能只是把下拉关掉
    await tester.tap(find.text('新加坡'));
    await tester.pumpAndSettle();
    expect(value, 'sg');
    expect(find.text('新加坡'), findsOneWidget); // 触发器上显示的就是新值
  });
}
