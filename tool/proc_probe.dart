// ignore_for_file: avoid_print

/// 手工验证进程枚举：`dart run tool/proc_probe.dart [关键字]`
///
/// 只读枚举，不结束任何进程；用来在真机上确认
/// 「进程名 / PID / 路径 / 窗口标题 / 图标」都拿得到，选择器不是空壳。
library;

import 'package:egress_nest/platform/proc_list.dart';

Future<void> main(List<String> args) async {
  final watch = Stopwatch()..start();
  final all = await ProcList.load();
  final cost = watch.elapsedMilliseconds;
  final withIcon = all.where((proc) => proc.icon.isNotEmpty).length;
  final withPath = all.where((proc) => proc.path.isNotEmpty).length;
  final withTitle = all.where((proc) => proc.title.isNotEmpty).length;
  print('枚举 ${all.length} 个进程，耗时 ${cost}ms');
  print('有图标 $withIcon / 有路径 $withPath / 有窗口标题 $withTitle');

  final query = args.isEmpty ? '' : args.first;
  final groups = ProcList.group(all, query: query);
  print('分组 ${groups.length} 组（关键字「$query」）');
  for (final group in groups.take(12)) {
    print(
      '  ${group.label} [${group.name}] x${group.procs.length} '
      'pid=${group.primary.pid} '
      '标题=${group.primary.title.isEmpty ? '（无窗口）' : group.primary.title}',
    );
    print('     ${group.path}');
    if (group.icon.isNotEmpty) print('     图标 ${group.icon}');
  }
}
