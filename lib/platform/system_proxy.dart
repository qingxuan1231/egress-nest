/// Windows 系统代理 / PAC 的读写。
///
/// 为什么需要它（真机踩过的坑）：应用里把 5 个端口都跑起来、PAC 服务也在监听，
/// 但 Windows 的「使用设置脚本」根本没指向本应用，浏览器实际走的是直连或
/// Clash Verge 残留的死 PAC —— 用户看到的就是「多端口完全不通」。
/// 所以界面必须能一键写入、能看出当前系统代理指向谁、被别的客户端占着要提示。
///
/// 只改当前用户 HKCU，不动全局；写之前先读，读完再写，写完刷新让浏览器立刻生效。
library;

import 'dart:convert';
import 'dart:io';

const String _kRegKey =
    r'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings';

class SystemProxyState {
  const SystemProxyState({
    this.enabled = false,
    this.server = '',
    this.pacUrl = '',
  });

  /// 「使用代理服务器」开关
  final bool enabled;

  /// 手动代理地址，如 127.0.0.1:7890
  final String server;

  /// 自动配置脚本（PAC）地址
  final String pacUrl;

  bool get pacMode => pacUrl.isNotEmpty;

  String get summary {
    if (enabled && server.isNotEmpty) return '手动代理 $server';
    if (pacMode) return 'PAC $pacUrl';
    if (enabled) return '已开启（地址为空）';
    return '未开启';
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'server': server,
    'pac': pacUrl,
  };
}

class SystemProxyResult {
  const SystemProxyResult(this.ok, this.message);

  final bool ok;
  final String message;
}

const String _kRefresh = r'''
Add-Type -Namespace Mph -Name WinInet -MemberDefinition '[DllImport("wininet.dll", SetLastError=true)] public static extern bool InternetSetOption(IntPtr h, int o, IntPtr b, int l);'
[Mph.WinInet]::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0) | Out-Null
[Mph.WinInet]::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0) | Out-Null
''';

Future<ProcessResult> _ps(String script) => Process.run(
  'powershell',
  [
    '-NoProfile',
    '-NonInteractive',
    '-ExecutionPolicy',
    'Bypass',
    '-Command',
    script,
  ],
  stdoutEncoding: utf8,
  stderrEncoding: utf8,
).timeout(const Duration(seconds: 20));

/// 读当前系统代理（只读，不做任何修改）
Future<SystemProxyState> readSystemProxy() async {
  final script =
      '''
\$k = '$_kRegKey'
\$p = Get-ItemProperty -Path \$k -ErrorAction SilentlyContinue
if (\$p -eq \$null) { '{"enabled":0,"server":"","pac":""}'; exit 0 }
\$o = @{ enabled = [int](\$p.ProxyEnable); server = [string](\$p.ProxyServer); pac = [string](\$p.AutoConfigURL) }
\$o | ConvertTo-Json -Compress
''';
  try {
    final res = await _ps(script);
    final out = '${res.stdout}'.trim();
    if (out.isEmpty) return const SystemProxyState();
    final map = jsonDecode(out.split('\n').last.trim()) as Map<String, dynamic>;
    return SystemProxyState(
      enabled: (map['enabled'] as num?)?.toInt() == 1,
      server: '${map['server'] ?? ''}',
      pacUrl: '${map['pac'] ?? ''}',
    );
  } catch (_) {
    return const SystemProxyState();
  }
}

/// 一键启用「自动配置脚本」（PAC）：写 AutoConfigURL，同时把手动代理指向一个活端口。
///
/// 为什么两个都写（2026-12-27 真机缺陷）：只写 AutoConfigURL、ProxyEnable 置 0 时，
/// 一部分程序（WinHTTP/.NET/自绘网络栈的客户端）会认为「系统代理没开」直接直连，
/// 用户看到的就是「界面写已生效，浏览器出口还是自己的 IP」。PAC 仍优先用于浏览器；
/// 手动代理是给不读 PAC 的程序兜的那一层，必须指向**正在监听**的端口。
/// **只在用户打开「接管系统网络代理」时调用**，默认启动不写任何注册表
Future<SystemProxyResult> applyPacProxy(
  String pacUrl, {
  int? fallbackPort,
}) async {
  if (!pacUrl.startsWith('http://127.0.0.1:')) {
    return const SystemProxyResult(false, 'PAC 地址必须是本机地址');
  }
  final server = (fallbackPort != null && fallbackPort > 0)
      ? '127.0.0.1:$fallbackPort'
      : '';
  final lines = <String>[
    "Set-ItemProperty -Path \$k -Name AutoConfigURL -Value '$pacUrl' -Type String",
    if (server.isEmpty)
      "Set-ItemProperty -Path \$k -Name ProxyEnable -Value 0 -Type DWord"
    else ...[
      "Set-ItemProperty -Path \$k -Name ProxyServer -Value '$server' -Type String",
      "Set-ItemProperty -Path \$k -Name ProxyEnable -Value 1 -Type DWord",
    ],
  ];
  final script =
      '''
\$k = '$_kRegKey'
${lines.join('\n')}
$_kRefresh
'ok'
''';
  return _run(
    script,
    server.isEmpty ? '已启用系统 PAC：$pacUrl' : '已启用系统 PAC：$pacUrl（兜底代理 $server）',
  );
}

/// 一键启用手动代理（不走 PAC），用于「所有流量直接走某个端口」
Future<SystemProxyResult> applyManualProxy(String server) async {
  if (!RegExp(r'^127\.0\.0\.1:\d+$').hasMatch(server)) {
    return const SystemProxyResult(false, '代理地址必须是 127.0.0.1:端口');
  }
  final script =
      '''
\$k = '$_kRegKey'
Set-ItemProperty -Path \$k -Name ProxyServer -Value '$server' -Type String
Set-ItemProperty -Path \$k -Name ProxyEnable -Value 1 -Type DWord
Remove-ItemProperty -Path \$k -Name AutoConfigURL -ErrorAction SilentlyContinue
$_kRefresh
'ok'
''';
  return _run(script, '系统代理已指向 $server');
}

/// 关掉系统代理（恢复直连），只清本用户的两项
Future<SystemProxyResult> clearSystemProxy() async {
  final script =
      '''
\$k = '$_kRegKey'
Set-ItemProperty -Path \$k -Name ProxyEnable -Value 0 -Type DWord
Remove-ItemProperty -Path \$k -Name AutoConfigURL -ErrorAction SilentlyContinue
$_kRefresh
'ok'
''';
  return _run(script, '已关闭系统代理');
}

/// 接管前的原值：缺省的项记为 null（关接管时把它删掉，恢复原样）
Future<Map<String, String?>> readRawProxy() async {
  final script =
      '''
\$k = '$_kRegKey'
\$p = Get-ItemProperty -Path \$k -ErrorAction SilentlyContinue
if (\$p -eq \$null) { '{"ProxyEnable":"0","ProxyServer":"","ProxyOverride":"","AutoConfigURL":""}'; exit 0 }
\$o = [ordered]@{}
foreach (\$n in 'ProxyEnable','ProxyServer','ProxyOverride','AutoConfigURL') {
  \$v = \$p.\$n
  if (\$null -eq \$v) { \$o[\$n] = \$null } else { \$o[\$n] = [string]\$v }
}
\$o | ConvertTo-Json -Compress
''';
  try {
    final res = await _ps(script);
    final out = '${res.stdout}'.trim();
    if (out.isEmpty) return {};
    final map = jsonDecode(out.split('\n').last.trim()) as Map<String, dynamic>;
    return {
      for (final key in const [
        'ProxyEnable',
        'ProxyServer',
        'ProxyOverride',
        'AutoConfigURL',
      ])
        key: map[key] == null
            ? null
            : map[key] == ''
            ? ''
            : '${map[key]}',
    };
  } catch (_) {
    return {};
  }
}

/// 把接管前的原值原样还回去：原本不存在的项删掉，存在的写回原字符串。
/// 明确不用「清空」，否则会把 Clash Verge 之类的原设置弄丢。
Future<SystemProxyResult> restoreProxy(Map<String, String?> backup) async {
  if (backup.isEmpty) {
    return const SystemProxyResult(false, '没有接管前的备份，未改动系统设置');
  }
  // 值为 null 表示「原本没有这一项」→ 用 PowerShell 的 $null 传进去，函数里删掉该项
  String psValue(String key) {
    final value = backup[key];
    if (value == null) return r'$null';
    return "'${value.replaceAll("'", "''")}'";
  }

  final script =
      '''
\$k = '$_kRegKey'
if (-not (Test-Path \$k)) { New-Item -Path \$k -Force | Out-Null }
function Restore-Str(\$name, \$value) {
  if (\$null -eq \$value) { Remove-ItemProperty -Path \$k -Name \$name -ErrorAction SilentlyContinue }
  else { Set-ItemProperty -Path \$k -Name \$name -Value \$value -Type String }
}
Restore-Str 'AutoConfigURL' ${psValue('AutoConfigURL')}
Restore-Str 'ProxyServer' ${psValue('ProxyServer')}
Restore-Str 'ProxyOverride' ${psValue('ProxyOverride')}
Set-ItemProperty -Path \$k -Name ProxyEnable -Value ${int.tryParse(backup['ProxyEnable'] ?? '0') ?? 0} -Type DWord
$_kRefresh
'ok'
''';
  return _run(script, '已恢复接管前的系统代理设置');
}

Future<SystemProxyResult> _run(String script, String okMessage) async {
  try {
    final res = await _ps(script);
    final out = '${res.stdout}'.trim();
    if (res.exitCode == 0 && out.contains('ok')) {
      return SystemProxyResult(true, okMessage);
    }
    final err = '${res.stderr}'.trim();
    return SystemProxyResult(false, err.isEmpty ? '写入系统代理失败' : err);
  } catch (err) {
    return SystemProxyResult(false, '写入系统代理失败：$err');
  }
}

/// 判断当前系统代理是否被别的客户端占着（Clash Verge 默认 7897 / 随机 PAC 端口）
String? systemProxyConflict(SystemProxyState state) {
  final pac = state.pacUrl;
  final server = state.server;
  final lookingAtUs =
      pac.contains('/pac/') || server.startsWith('127.0.0.1:7890');
  if (lookingAtUs) return null;
  if (state.enabled && server.isNotEmpty) {
    return '系统代理当前指向 $server，不是本应用';
  }
  if (pac.isNotEmpty) {
    return '系统 PAC 当前指向 $pac，不是本应用（可能是 Clash Verge 残留）';
  }
  return null;
}
