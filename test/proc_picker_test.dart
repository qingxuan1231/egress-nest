import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:egress_nest/platform/proc_list.dart';
import 'package:egress_nest/ui.dart';

/// 软件规则的进程选择器：分组去重、搜索、多选回填。
///
/// 真机动机：PROCESS-NAME 只认 exe 名，手抄容易错（Chrome=chrome.exe、
/// Edge=msedge.exe、Electron 一堆 Helper），抄错规则就永远不命中。
ProcEntry _p(String name, int pid, {String path = '', String title = ''}) =>
    ProcEntry(name: name, pid: pid, path: path, title: title, icon: '');

void main() {
  group('ProcList.group', () {
    test('同一 exe 的多个子进程合并成一组，代表进程优先取有窗口的', () {
      final groups = ProcList.group([
        _p('chrome.exe', 100, path: r'C:\chrome\chrome.exe'),
        _p('chrome.exe', 101, path: r'C:\chrome\chrome.exe', title: '新标签页'),
        _p('chrome.exe', 102, path: r'C:\chrome\chrome.exe'),
        _p('muse.exe', 200, path: r'C:\muse\muse.exe', title: 'Muse'),
      ]);
      expect(groups.length, 2);
      final chrome = groups.firstWhere((g) => g.name == 'chrome.exe');
      expect(chrome.procs.length, 3);
      expect(chrome.primary.pid, 101);
      expect(chrome.label, 'chrome');
    });

    test('搜索匹配进程名、窗口标题和 PID', () {
      final all = [
        _p('chrome.exe', 100, path: r'C:\chrome\chrome.exe', title: 'GitHub'),
        _p('muse.exe', 200, path: r'C:\muse\muse.exe', title: 'Muse 官网'),
      ];
      expect(ProcList.group(all, query: 'muse').single.name, 'muse.exe');
      expect(ProcList.group(all, query: 'GitHub').single.name, 'chrome.exe');
      expect(ProcList.group(all, query: '200').single.name, 'muse.exe');
      expect(ProcList.group(all, query: '没有这个').length, 0);
    });

    test('有窗口的应用排在前面', () {
      final groups = ProcList.group([
        _p('aaa.exe', 10, path: r'C:\a\aaa.exe'),
        _p('zzz.exe', 20, path: r'C:\z\zzz.exe', title: '窗口'),
      ]);
      expect(groups.first.name, 'zzz.exe');
    });
  });

  testWidgets('选择器能搜到进程、多选后把进程名交回去', (tester) async {
    final fake = [
      _p('chrome.exe', 100, path: r'C:\chrome\chrome.exe', title: 'GitHub'),
      _p('chrome.exe', 101, path: r'C:\chrome\chrome.exe'),
      _p('muse.exe', 200, path: r'C:\muse\muse.exe', title: 'Muse'),
      _p('notepad.exe', 300, path: r'C:\win\notepad.exe'),
    ];
    List<String>? result;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showProcessPicker(context, loader: () async => fake);
            },
            child: const Text('open'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // 列表按应用分组：chrome / muse / notepad（用 exe 名判定，避免和搜索框文字撞车）
    expect(find.text('chrome.exe'), findsOneWidget);
    expect(find.text('muse.exe'), findsOneWidget);
    expect(find.text('notepad.exe'), findsOneWidget);

    // 搜索过滤
    await tester.enterText(find.byType(TextField).first, 'muse');
    await tester.pumpAndSettle();
    expect(find.text('muse.exe'), findsOneWidget);
    expect(find.text('chrome.exe'), findsNothing);

    // 选中 Muse，再清空搜索选 Chrome
    await tester.tap(find.text('muse.exe'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pumpAndSettle();
    expect(find.text('chrome.exe'), findsOneWidget);
    await tester.tap(find.text('chrome.exe'));
    await tester.pumpAndSettle();

    // 确定按钮上显示已选数量
    expect(find.text('填入 2 个'), findsOneWidget);
    await tester.tap(find.text('填入 2 个'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.toSet(), {'muse.exe', 'chrome.exe'});
  });

  testWidgets('展开应用能看到具体 PID，取消返回 null', (tester) async {
    final fake = [
      _p('chrome.exe', 100, path: r'C:\chrome\chrome.exe', title: 'GitHub'),
      _p('chrome.exe', 101, path: r'C:\chrome\chrome.exe'),
    ];
    List<String>? result;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showProcessPicker(context, loader: () async => fake);
            },
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('PID 100'), findsNothing);
    await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
    await tester.pumpAndSettle();
    expect(find.text('PID 100'), findsOneWidget);
    expect(find.text('PID 101'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });
}
