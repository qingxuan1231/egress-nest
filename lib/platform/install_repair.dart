/// 安装信息与系统代理残留的自查/修复。
///
/// 为什么需要它：0.5.7 及更早的安装器把「已装在同名 EgressNest 目录（可能是用户
/// 自己选的路径）」误判成「改名前的旧版本」，于是把安装位置改成 %LOCALAPPDATA%
/// 并把原目录当旧版清掉；另外早期「接管系统网络代理」在没有端口在跑时也会写
/// PAC/系统代理。结果在别的机器上会留下：InstallDir 指向已不存在的目录、卸载项
/// 指向不存在的 uninstall.exe、开机自启指向不存在的 exe，以及系统代理/PAC 还指向
/// 本应用已经不在的 127.0.0.1 端口。
///
/// 这里只做注册表 / 旧快捷方式与系统代理的修正，**不动程序目录，也不碰
/// %APPDATA% 里的订阅与配置**。系统代理那部分在 AppState 里做（要用到接管备份）。
library;

import 'dart:io';

const String _exe = 'egress_nest.exe';
const String _uninstExe = 'uninstall.exe';
const String _regInst = r'HKCU\Software\EgressNest';
const String _regUninst =
    r'HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\EgressNest';
const String _oldRegInst = r'HKCU\Software\MihomoPortHub';
const String _oldRegUninst =
    r'HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\MihomoPortHub';
const String _runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';

Future<ProcessResult> _reg(List<String> args) async {
  try {
    return await Process.run('reg', args);
  } catch (err) {
    return ProcessResult(0, 1, '', '$err');
  }
}

String _join(String? root, String tail) {
  if (root == null || root.isEmpty) return tail;
  final sep = root.endsWith(r'\') || root.endsWith('/') ? '' : r'\';
  return '$root$sep$tail';
}

/// 读一个 REG_SZ 值；键或值不存在返回 null
Future<String?> _queryValue(String key, String name) async {
  final r = await _reg(['query', key, '/v', name]);
  if (r.exitCode != 0) return null;
  for (final raw in '${r.stdout}'.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('HKEY')) continue;
    final cells = line.split(RegExp(r'\s{2,}'));
    if (cells.length >= 3 && cells.first == name) {
      return cells.sublist(2).join('  ').trim();
    }
  }
  return null;
}

Future<bool> _keyExists(String key) async {
  final r = await _reg(['query', key]);
  return r.exitCode == 0;
}

Future<void> _setValue(String key, String name, String value) async {
  await _reg(['add', key, '/v', name, '/t', 'REG_SZ', '/d', value, '/f']);
}

Future<void> _deleteValue(String key, String name) async {
  await _reg(['delete', key, '/v', name, '/f']);
}

Future<void> _deleteKey(String key) async {
  await _reg(['delete', key, '/f']);
}

/// 从 `"C:\x\y.exe" --flag` 里取 exe 路径
String? _exeFromCommand(String? command) {
  if (command == null) return null;
  final text = command.trim();
  if (text.isEmpty) return null;
  if (text.startsWith('"')) {
    final end = text.indexOf('"', 1);
    if (end > 1) return text.substring(1, end);
    return null;
  }
  final space = text.indexOf(' ');
  return space < 0 ? text : text.substring(0, space);
}

/// 检查并修复安装相关的注册表与旧快捷方式，返回逐条结果。
/// [fix] 为 false 时只读：一行都不写，问题项标成「将修 / 将删」。
Future<List<String>> repairInstallRegistry({bool fix = true}) async {
  final out = <String>[];
  final env = Platform.environment;
  final defaultDir = _join(env['LOCALAPPDATA'], r'Programs\EgressNest');

  final cands = <String>{};
  void add(String? dir) {
    if (dir == null) return;
    final d = dir.trim().replaceAll('"', '');
    if (d.isEmpty) return;
    cands.add(d.endsWith(r'\') ? d.substring(0, d.length - 1) : d);
  }

  final regDir = await _queryValue(_regInst, 'InstallDir');
  add(regDir);
  add(await _queryValue(_regUninst, 'InstallLocation'));
  add(defaultDir);
  add(_join(env['ProgramFiles'], 'EgressNest'));
  add(_join(env['ProgramFiles(x86)'], 'EgressNest'));

  final live = <String>[];
  for (final dir in cands) {
    if (await File(_join(dir, _exe)).exists()) live.add(dir);
  }

  if (live.isEmpty) {
    out.add('没有找到可用的安装目录（egress_nest.exe 都不存在），只清注册表残留');
  } else {
    out.add('可用安装：${live.join('、')}');
    if (live.length > 1) {
      out.add('注意：同时有多套可用安装，请手动保留一套、删掉另一套（这里不删程序目录）');
    }
  }

  // 1) 安装位置记录
  if (regDir == null) {
    out.add('安装位置记录：没有 InstallDir（没装过新版或已卸载）');
  } else if (live.contains(regDir)) {
    out.add('安装位置记录正常：$regDir');
  } else if (live.isNotEmpty) {
    if (fix) await _setValue(_regInst, 'InstallDir', live.first);
    out.add('${fix ? '已修' : '将修'}安装位置记录：$regDir → ${live.first}');
  } else {
    if (fix) await _deleteValue(_regInst, 'InstallDir');
    out.add('${fix ? '已删' : '将删'}过期安装位置记录：$regDir');
  }

  // 2) 卸载项
  if (!await _keyExists(_regUninst)) {
    out.add('卸载项：不存在');
  } else {
    final uninstall = await _queryValue(_regUninst, 'UninstallString');
    final target = _exeFromCommand(uninstall);
    final ok = target != null && await File(target).exists();
    if (ok) {
      out.add('卸载项正常：$target');
    } else if (live.isNotEmpty) {
      final dir = live.first;
      if (fix) {
        await _setValue(_regUninst, 'UninstallString', '"${_join(dir, _uninstExe)}"');
        await _setValue(_regUninst, 'InstallLocation', dir);
        await _setValue(_regUninst, 'DisplayIcon', _join(dir, _exe));
      }
      out.add('${fix ? '已修' : '将修'}卸载项：$uninstall → "$dir"');
    } else {
      if (fix) await _deleteKey(_regUninst);
      out.add('${fix ? '已删' : '将删'}卸载项（卸载程序已不存在）：$uninstall');
    }
  }

  // 3) 开机自启
  final runVal = await _queryValue(_runKey, 'EgressNest');
  if (runVal == null) {
    out.add('开机自启：没有 EgressNest 自启值');
  } else {
    final target = _exeFromCommand(runVal);
    if (target != null && await File(target).exists()) {
      out.add('开机自启正常：$target');
    } else if (live.isNotEmpty) {
      if (fix) {
        await _setValue(_runKey, 'EgressNest', '"${_join(live.first, _exe)}" --silent');
      }
      out.add('${fix ? '已修' : '将修'}开机自启：$runVal → ${_join(live.first, _exe)}');
    } else {
      if (fix) await _deleteValue(_runKey, 'EgressNest');
      out.add('${fix ? '已删' : '将删'}开机自启（目标 exe 已不存在）：$runVal');
    }
  }
  final oldRun = await _queryValue(_runKey, 'MihomoPortHub');
  if (oldRun != null) {
    if (fix) await _deleteValue(_runKey, 'MihomoPortHub');
    out.add('${fix ? '已删' : '将删'}改名前的自启值：$oldRun');
  }

  // 4) 改名前的旧名键
  for (final key in const [_oldRegInst, _oldRegUninst]) {
    if (await _keyExists(key)) {
      final v = await _queryValue(key, 'InstallDir') ??
          await _queryValue(key, 'UninstallString') ??
          '';
      if (fix) await _deleteKey(key);
      out.add('${fix ? '已删' : '将删'}旧名注册表键：$key${v.isEmpty ? '' : '（$v）'}');
    }
  }

  // 5) 改名前的旧快捷方式
  final roots = <String>[
    _join(env['USERPROFILE'], r'Desktop'),
    _join(env['APPDATA'], r'Microsoft\Windows\Start Menu\Programs'),
  ];
  var deleted = 0;
  for (final root in roots) {
    final dir = Directory(root);
    if (!await dir.exists()) continue;
    try {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        final name = entity.path.split(RegExp(r'[\\/]')).last;
        if (entity is File && name.contains('Mihomo Port Hub')) {
          if (fix) {
            try {
              await entity.delete();
            } catch (_) {}
          }
          deleted++;
        }
      }
    } catch (_) {}
  }
  if (deleted == 0) {
    out.add('旧快捷方式：没有需要清理的');
  } else {
    out.add('${fix ? '已删' : '将删'}旧快捷方式：$deleted 个');
  }

  return out;
}
