/// 出站网卡枚举（Windows）。
///
/// 只用系统自带的 netsh，不依赖 PowerShell 是否存在：
/// `netsh interface ipv4 show interfaces` 的列是「Idx Met MTU 状态 名称」，
/// 名称里带空格（「WLAN 2」「以太网 2」）也能完整取回来。
/// 状态词随系统语言变，中文「已连接」/ 英文 "connected" / 繁体「已連線」都认；
/// 一个都没认出来就退回「全部列出」，宁可在启动前校验时拦下，也不假装没有网卡。
library;

import 'dart:convert';
import 'dart:io';

/// 一行网卡信息
class NetInterfaceRow {
  NetInterfaceRow(this.name, this.state);

  final String name;

  /// 原始状态词（系统语言决定）
  final String state;

  bool get connected {
    final s = state.toLowerCase();
    return state.contains('已连接') ||
        state.contains('已連線') ||
        state.contains('已連綫') ||
        s == 'connected' ||
        s == 'verbunden' ||
        s == 'connecté';
  }
}

/// 解析 netsh 输出；行格式不对就跳过，不抛异常
List<NetInterfaceRow> parseInterfaceRows(String stdout) {
  final rows = <NetInterfaceRow>[];
  for (final raw in const LineSplitter().convert(stdout)) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final parts = line.split(RegExp(r'\s+'));
    if (parts.length < 5) continue;
    if (int.tryParse(parts[0]) == null) continue; // 表头
    if (int.tryParse(parts[1]) == null) continue; // 第一列不是 idx
    if (int.tryParse(parts[2]) == null) continue; // 第二列不是 metric
    final state = parts[3];
    final name = parts.sublist(4).join(' ').trim();
    if (name.isEmpty) continue;
    // 回环伪接口永远不是可用的出口：列出来只会让用户选到一个必然没网的选项
    final lower = name.toLowerCase();
    if (lower.contains('loopback') ||
        lower.contains('pseudo-interface') ||
        name.contains('回环')) {
      continue;
    }
    if (rows.any((row) => row.name == name)) continue;
    rows.add(NetInterfaceRow(name, state));
  }
  return rows;
}

/// 本机全部网卡（含未连接的）
///
/// 必须经 `cmd /c chcp 65001` 再跑 netsh：直接 `Process.run('netsh', ...)` 拿到的
/// 网卡名是乱码（真机 0.5.23 首测界面显示成「溡┒お牋?」），既认不出网卡，
/// 写进 `interface-name` 也绑不上。切到 65001 后 netsh 按 UTF-8 输出，解码才对得上。
Future<List<NetInterfaceRow>> networkInterfaceRows() async {
  try {
    final res = await Process.run(
      'cmd',
      ['/c', 'chcp 65001 >nul & netsh interface ipv4 show interfaces'],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
      runInShell: false,
    );
    if (res.exitCode != 0) return const [];
    return parseInterfaceRows('${res.stdout}');
  } catch (_) {
    return const [];
  }
}

/// 出站网卡三态解析（档案值 + 全局默认 → 实际绑哪块网卡）
///
/// - 档案空：跟随全局默认（全局也空就是不绑）
/// - 档案 `auto`：这个口强制不绑，用来压过全局默认
/// - 档案是网卡名：就用档案的
String resolveEgressInterface(String own, String global) {
  final o = own.trim();
  if (o == 'auto') return '';
  if (o.isNotEmpty) return o;
  return global.trim();
}

/// 「已连接」的网卡名（按 netsh 顺序）；识别不出状态就返回全部
Future<List<String>> listConnectedInterfaces() async {
  final rows = await networkInterfaceRows();
  final up = rows.where((row) => row.connected).map((row) => row.name).toList();
  if (up.isNotEmpty) return up;
  return rows.map((row) => row.name).toList();
}
