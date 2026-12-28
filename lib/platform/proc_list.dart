/// 正在运行的进程枚举：给「软件规则」的进程选择器用。
///
/// 为什么借 PowerShell：要拿「可执行文件图标」必须走
/// `System.Drawing.Icon::ExtractAssociatedIcon`，要拿「窗口标题」必须走
/// `Get-Process.MainWindowTitle`，Dart 侧没有等价能力；自己写 FFI + GDI 把
/// HICON 转 PNG 是更大的坑。脚本只做**只读枚举**，绝不结束任何进程（用户硬规矩）。
///
/// 图标按 exe 路径哈希缓存在系统临时目录，刷新时只枚举、不重复抽图标。
library;

import 'dart:convert';
import 'dart:io';

/// 一个正在运行的进程实例
class ProcEntry {
  ProcEntry({
    required this.name,
    required this.pid,
    required this.path,
    required this.title,
    required this.icon,
  });

  /// 进程名（带 .exe），这就是写进 PROCESS-NAME 的值
  final String name;
  final int pid;

  /// 可执行文件绝对路径，可能为空（提权进程读不到）
  final String path;

  /// 主窗口标题，没有窗口就是空串
  final String title;

  /// 图标 png 的绝对路径；空串表示没拿到，界面回落成首字母方块
  final String icon;

  /// 展示名：去掉 .exe
  String get label {
    final lower = name.toLowerCase();
    return lower.endsWith('.exe') ? name.substring(0, name.length - 4) : name;
  }
}

/// 同一个可执行文件的一组进程（浏览器/Electron 应用都会开一堆子进程）
class ProcGroup {
  ProcGroup({
    required this.key,
    required this.label,
    required this.path,
    required this.icon,
    required this.procs,
  });

  final String key;
  final String label;
  final String path;
  final String icon;
  final List<ProcEntry> procs;

  /// 代表进程：优先取有窗口标题的那个，其次第一个
  ProcEntry get primary {
    for (final item in procs) {
      if (item.title.isNotEmpty) return item;
    }
    return procs.first;
  }

  /// 写进规则的进程名（同一组内进程名一定相同）
  String get name => primary.name;
}

abstract final class ProcList {
  static const String _script = r'''
param([string]$IconDir)
$ErrorActionPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
Add-Type -AssemblyName System.Drawing
New-Item -ItemType Directory -Force -Path $IconDir | Out-Null
$titles = @{}
foreach ($tp in (Get-Process)) {
  if ($tp.MainWindowTitle) { $titles[[int]$tp.Id] = $tp.MainWindowTitle }
}
$cache = @{}
$out = New-Object System.Collections.ArrayList
foreach ($p in (Get-CimInstance Win32_Process | Select-Object ProcessId,Name,ExecutablePath)) {
  $exe = $p.ExecutablePath
  $icon = ''
  if ($exe -and (Test-Path -LiteralPath $exe)) {
    if (-not $cache.ContainsKey($exe)) {
      $file = ''
      try {
        $md5 = [Security.Cryptography.MD5]::Create()
        $hash = [BitConverter]::ToString($md5.ComputeHash([Text.Encoding]::UTF8.GetBytes($exe))).Replace('-','')
        $file = Join-Path $IconDir ($hash.Substring(0,16) + '.png')
        if (-not (Test-Path -LiteralPath $file)) {
          $ico = [System.Drawing.Icon]::ExtractAssociatedIcon($exe)
          if ($ico) { $ico.ToBitmap().Save($file, [System.Drawing.Imaging.ImageFormat]::Png) }
        }
      } catch { $file = '' }
      $cache[$exe] = $file
    }
    $icon = $cache[$exe]
  }
  $title = ''
  if ($titles.ContainsKey([int]$p.ProcessId)) { $title = [string]$titles[[int]$p.ProcessId] }
  [void]$out.Add([pscustomobject]@{
    name  = [string]$p.Name
    pid   = [int]$p.ProcessId
    path  = [string]$exe
    title = $title
    icon  = [string]$icon
  })
}
ConvertTo-Json -InputObject @($out) -Compress -Depth 3
''';

  /// 枚举当前所有进程（含图标缓存），失败抛异常由界面显示
  static Future<List<ProcEntry>> load() async {
    if (!Platform.isWindows) return const [];
    final dir = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}mph_proc',
    );
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final script = File('${dir.path}${Platform.pathSeparator}list.ps1');
    if (!script.existsSync() || script.lengthSync() != _script.length) {
      script.writeAsStringSync(_script);
    }
    final icons = '${dir.path}${Platform.pathSeparator}icons';
    final out = await Process.run(
      'powershell.exe',
      [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        script.path,
        icons,
      ],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    final text = '${out.stdout}'.trim();
    if (text.isEmpty) {
      throw StateError('枚举进程没有返回内容：${out.stderr}'.trim());
    }
    final raw = jsonDecode(text);
    final list = raw is List ? raw : [raw];
    final entries = <ProcEntry>[];
    for (final item in list) {
      if (item is! Map) continue;
      final name = '${item['name'] ?? ''}';
      final pid = item['pid'];
      if (name.isEmpty || pid is! int) continue;
      entries.add(
        ProcEntry(
          name: name,
          pid: pid,
          path: '${item['path'] ?? ''}',
          title: '${item['title'] ?? ''}',
          icon: '${item['icon'] ?? ''}',
        ),
      );
    }
    return entries;
  }

  /// 按可执行文件分组 + 关键字过滤。
  ///
  /// [query] 同时匹配进程名、路径、窗口标题、PID（用户经常只记得「那个 Muse」）。
  static List<ProcGroup> group(List<ProcEntry> entries, {String query = ''}) {
    final q = query.trim().toLowerCase();
    final buckets = <String, List<ProcEntry>>{};
    for (final item in entries) {
      final key = item.path.isNotEmpty
          ? item.path.toLowerCase()
          : item.name.toLowerCase();
      buckets.putIfAbsent(key, () => <ProcEntry>[]).add(item);
    }
    final groups = <ProcGroup>[];
    buckets.forEach((key, procs) {
      procs.sort((a, b) {
        // 有窗口的排前面，然后按 PID
        final at = a.title.isEmpty ? 1 : 0;
        final bt = b.title.isEmpty ? 1 : 0;
        if (at != bt) return at - bt;
        return a.pid.compareTo(b.pid);
      });
      final first = procs.first;
      final labeled = procs.firstWhere(
        (p) => p.title.isNotEmpty,
        orElse: () => first,
      );
      groups.add(
        ProcGroup(
          key: key,
          label: labeled.label,
          path: first.path,
          icon: first.icon.isNotEmpty ? first.icon : labeled.icon,
          procs: procs,
        ),
      );
    });
    var result = groups;
    if (q.isNotEmpty) {
      result = groups.where((g) {
        if (g.label.toLowerCase().contains(q)) return true;
        if (g.path.toLowerCase().contains(q)) return true;
        if (g.name.toLowerCase().contains(q)) return true;
        for (final p in g.procs) {
          if (p.title.toLowerCase().contains(q)) return true;
          if ('${p.pid}' == q) return true;
        }
        return false;
      }).toList();
    }
    result.sort((a, b) {
      final at = a.procs.any((p) => p.title.isNotEmpty) ? 0 : 1;
      final bt = b.procs.any((p) => p.title.isNotEmpty) ? 0 : 1;
      if (at != bt) return at - bt;
      return a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });
    return result;
  }
}
