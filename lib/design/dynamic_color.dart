/// 动态取色：读系统强调色，作为主题的种子色。
///
/// 说明：`dynamic_color` 这类插件要靠平台原生代码（Windows 下需要符号链接/开发者模式），
/// 本机不具备该条件，所以这里用各系统自带的命令读取强调色，纯 Dart 实现、不引入插件：
/// - Windows：注册表 HKCU\Software\Microsoft\Windows\DWM\ColorizationColor
/// - macOS：`defaults read -g AppleAccentColor`
/// - Linux：`gsettings get org.gnome.desktop.interface accent-color`
/// - Android / iOS：目前读不到系统色，返回 null（主题回落到品牌色）
///
/// 拿到种子色后只影响容器/表面色调，按钮与图表仍然使用品牌强调色（见 MphTheme）。
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

abstract final class MphSystemAccent {
  static Color? _cached;
  static bool _probed = false;

  /// 已经读到的系统色（没读过或读不到时为 null）
  static Color? get cached => _cached;

  /// 当前平台是否支持读系统强调色
  static bool get supported =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  /// 读一次并缓存；重复调用不会重新起进程
  static Future<Color?> ensure() async {
    if (_probed) return _cached;
    _probed = true;
    if (!supported) return null;
    try {
      _cached = await _read().timeout(const Duration(seconds: 2));
    } catch (_) {
      _cached = null;
    }
    return _cached;
  }

  /// 读到的系统色（#RRGGBB）；没读到时为空串。
  /// 文案由 UI 层用 L.f 拼，设计层不写中文，避免英文界面漏中文。
  static String get hex {
    final color = _cached;
    if (color == null) return '';
    final argb = color
        .toARGB32()
        .toRadixString(16)
        .padLeft(8, '0')
        .toUpperCase();
    return '#${argb.substring(2)}';
  }

  static Future<Color?> _read() async {
    if (Platform.isWindows) return _readWindows();
    if (Platform.isMacOS) return _readMac();
    if (Platform.isLinux) return _readLinux();
    return null;
  }

  /// Windows：`reg query ... /v ColorizationColor` 输出形如 `0xc40078d4`（ARGB，A 通常为 c4）
  static Future<Color?> _readWindows() async {
    final result = await Process.run('reg', <String>[
      'query',
      r'HKCU\Software\Microsoft\Windows\DWM',
      '/v',
      'ColorizationColor',
    ]);
    if (result.exitCode != 0) return null;
    final match = RegExp(r'0x([0-9a-fA-F]{8})')
        .firstMatch(result.stdout.toString());
    if (match == null) return null;
    final value = int.parse(match.group(1)!, radix: 16);
    // 丢掉 alpha，只留 RGB
    return Color(0xFF000000 | (value & 0x00FFFFFF));
  }

  /// macOS：AppleAccentColor 是 0..6 的序号（-1 为石墨色）
  static Future<Color?> _readMac() async {
    final result = await Process.run('defaults', <String>[
      'read',
      '-g',
      'AppleAccentColor',
    ]);
    if (result.exitCode == 0) {
      final index = int.tryParse(result.stdout.toString().trim());
      const palette = <int, int>{
        0: 0xFFFF5252,
        1: 0xFFFF9F0A,
        2: 0xFFFFD60A,
        3: 0xFF30D158,
        4: 0xFF0A84FF,
        5: 0xFFBF5AF2,
        6: 0xFFFF375F,
        -1: 0xFF8E8E93,
      };
      final argb = palette[index];
      if (argb != null) return Color(argb);
    }
    final highlight = await Process.run('defaults', <String>[
      'read',
      '-g',
      'AppleHighlightColor',
    ]);
    if (highlight.exitCode != 0) return null;
    final parts = highlight.stdout.toString().trim().split(RegExp(r'\s+'));
    if (parts.length < 3) return null;
    final rgb = parts.take(3).map(double.tryParse).toList();
    if (rgb.any((value) => value == null)) return null;
    return Color.fromARGB(
      255,
      (rgb[0]! * 255).round().clamp(0, 255),
      (rgb[1]! * 255).round().clamp(0, 255),
      (rgb[2]! * 255).round().clamp(0, 255),
    );
  }

  /// Linux（GNOME 47+）：accent-color 是名字，如 `'blue'`
  static Future<Color?> _readLinux() async {
    final result = await Process.run('gsettings', <String>[
      'get',
      'org.gnome.desktop.interface',
      'accent-color',
    ]);
    if (result.exitCode != 0) return null;
    final name = result.stdout.toString().trim().replaceAll("'", '');
    const palette = <String, int>{
      'blue': 0xFF3584E4,
      'teal': 0xFF2190A4,
      'green': 0xFF3A944A,
      'yellow': 0xFFC88800,
      'orange': 0xFFED5B00,
      'red': 0xFFE62D42,
      'pink': 0xFFD56199,
      'purple': 0xFF9141AC,
      'slate': 0xFF6F8396,
    };
    final argb = palette[name];
    return argb == null ? null : Color(argb);
  }

  /// 兜底：读不到系统色时用品牌色
  static Color get seedOrBrand => _cached ?? MphPalette.accent;
}
