/// 开机自启：HKCU\Software\Microsoft\Windows\CurrentVersion\Run
///
/// 只写用户级 Run 键（不需要管理员），值名固定为 `EgressNest`，
/// 卸载/关闭时删掉同一个值；不碰系统级 Run、不写计划任务。
///
/// 改名兼容：旧版本用的值名不同，读的时候会回退到旧值名，
/// 开/关一次就把旧值清掉、只剩新值（不静默丢掉用户开过的自启）。
library;

import 'dart:io';

const String _kRunKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
const String _kValueName = 'EgressNest';

/// 改名前的 Run 值名：只在读取与清理时用，应用自身不再用这个名字
const String _kLegacyValueName = 'MihomoPortHub';

/// 测试环境不碰注册表：widget 测试里跑 reg.exe 会留下 pending timer
bool get _disabled =>
    !Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true';

Future<String?> _queryValue(String name) async {
  final result = await Process.run('reg', ['query', _kRunKey, '/v', name]);
  if (result.exitCode != 0) return null;
  return '${result.stdout}';
}

/// 当前是否已开启开机自启（且指向的就是当前这个 exe）
Future<bool> isAppAutoStartOn() async {
  if (_disabled) return false;
  try {
    final exe = Platform.resolvedExecutable;
    final current = await _queryValue(_kValueName);
    if (current != null) {
      return current.toLowerCase().contains(exe.toLowerCase());
    }
    // 旧值名还在：说明是从改名前的版本升上来的，按「已开启」处理（下次写入时搬到新值名）
    final legacy = await _queryValue(_kLegacyValueName);
    return legacy != null;
  } catch (_) {
    return false;
  }
}

/// 开/关开机自启，返回操作后的实际状态
Future<bool> setAppAutoStart(bool on) async {
  if (_disabled) return false;
  final exe = Platform.resolvedExecutable;
  if (on) {
    await Process.run('reg', [
      'add',
      _kRunKey,
      '/v',
      _kValueName,
      '/t',
      'REG_SZ',
      // 带上 --silent：只有自启这条路径才安静进托盘，手动双击一定有窗口
      '/d',
      '"$exe" --silent',
      '/f',
    ]);
    // 旧值名指向的是旧版 exe（升级后已不存在），删掉免得开机跑空
    await Process.run('reg', ['delete', _kRunKey, '/v', _kLegacyValueName, '/f']);
  } else {
    await Process.run('reg', ['delete', _kRunKey, '/v', _kValueName, '/f']);
    await Process.run('reg', ['delete', _kRunKey, '/v', _kLegacyValueName, '/f']);
  }
  return isAppAutoStartOn();
}
