/// Windows 窗口标题栏配色：让系统画的那条标题栏跟着应用主题走。
///
/// 只调 DWM 属性（不改 C++ runner、不加平台通道）：
/// - `DWMWA_USE_IMMERSIVE_DARK_MODE`：深色标题栏开关
/// - `DWMWA_CAPTION_COLOR` / `DWMWA_TEXT_COLOR`：Win11 起可自定义标题栏与文字颜色
///
/// 非 Windows 平台或不支持的系统上静默跳过。
library;

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

typedef _FindWindowWNative = IntPtr Function(
  Pointer<Utf16> className,
  Pointer<Utf16> windowName,
);
typedef _FindWindowWDart = int Function(
  Pointer<Utf16> className,
  Pointer<Utf16> windowName,
);

typedef _DwmSetWindowAttributeNative = Int32 Function(
  IntPtr hwnd,
  Uint32 attribute,
  Pointer<Void> value,
  Uint32 size,
);
typedef _DwmSetWindowAttributeDart = int Function(
  int hwnd,
  int attribute,
  Pointer<Void> value,
  int size,
);

abstract final class MphWindowChrome {
  /// Flutter Windows runner 注册的窗口类名（见 windows/runner/win32_window.cpp）
  static const String _windowClass = 'FLUTTER_RUNNER_WIN32_WINDOW';

  static const int _dwmUseImmersiveDarkMode = 20;
  static const int _dwmUseImmersiveDarkModeLegacy = 19;
  static const int _dwmCaptionColor = 35;
  static const int _dwmTextColor = 36;

  static bool _applied = false;
  static bool _failed = false;

  /// 按当前主题给标题栏刷色；重复调用无副作用。
  static void apply() {
    if (!Platform.isWindows || _failed) return;
    final dark = MphPalette.isDark;
    final caption = MphPalette.railBg;
    final text = MphPalette.text;
    try {
      final user32 = DynamicLibrary.open('user32.dll');
      final dwmapi = DynamicLibrary.open('dwmapi.dll');
      final findWindow = user32
          .lookupFunction<_FindWindowWNative, _FindWindowWDart>('FindWindowW');
      final setAttr = dwmapi
          .lookupFunction<
            _DwmSetWindowAttributeNative,
            _DwmSetWindowAttributeDart
          >('DwmSetWindowAttribute');

      final cls = _windowClass.toNativeUtf16();
      int hwnd;
      try {
        hwnd = findWindow(cls, nullptr);
      } finally {
        calloc.free(cls);
      }
      if (hwnd == 0) return;

      final intPtr = calloc<Int32>();
      try {
        intPtr.value = dark ? 1 : 0;
        final ok =
            setAttr(hwnd, _dwmUseImmersiveDarkMode, intPtr.cast(), 4) == 0 ||
            setAttr(hwnd, _dwmUseImmersiveDarkModeLegacy, intPtr.cast(), 4) ==
                0;
        if (ok) _applied = true;
      } finally {
        calloc.free(intPtr);
      }

      // COLORREF 是 0x00BBGGRR，DWM 在 Win11 22000+ 才认这两个属性；失败就只保留暗色开关
      final colorPtr = calloc<Uint32>();
      try {
        colorPtr.value = _colorRef(caption);
        setAttr(hwnd, _dwmCaptionColor, colorPtr.cast(), 4);
        colorPtr.value = _colorRef(text);
        setAttr(hwnd, _dwmTextColor, colorPtr.cast(), 4);
      } finally {
        calloc.free(colorPtr);
      }
    } catch (_) {
      _failed = true;
    }
  }

  static bool get applied => _applied;

  static int _colorRef(Color color) {
    final r = (color.r * 255).round() & 0xFF;
    final g = (color.g * 255).round() & 0xFF;
    final b = (color.b * 255).round() & 0xFF;
    return (b << 16) | (g << 8) | r;
  }
}
