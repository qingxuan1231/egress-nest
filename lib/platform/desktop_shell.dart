/// 桌面壳通道（托盘 / 全局热键 / 关闭到托盘）。
///
/// 原生侧在 windows/runner/flutter_window.cpp 里用 Shell_NotifyIconW 建托盘图标、
/// RegisterHotKey 注册全局热键，两边通过 `mph/desktop` 通道通信：
/// - Dart → 原生：setTooltip（速率气泡）、setCloseToTray、hide、show、quit
/// - 原生 → Dart：action(startAll | stopAll)，由托盘菜单和热键触发
library;

import 'package:flutter/services.dart';

class DesktopShell {
  DesktopShell._();

  static const MethodChannel _channel = MethodChannel('mph/desktop');

  /// 托盘菜单/热键触发的批量启停
  static Future<void> Function()? onStartAll;
  static Future<void> Function()? onStopAll;

  /// 原生侧点了「退出」：先把内核停掉、系统代理恢复，再回 quitNow 真关。
  /// 以前退出只走 WM_CLOSE，被 close_to_tray_ 拦成隐藏 —— 进程还活着、
  /// 图标却已经删掉，用户看到的就是「退出没退掉，重开也没图标」。
  static Future<void> Function()? onBeforeQuit;

  static bool _installed = false;
  static bool _trayReady = true;
  static bool? _darkMenu;

  /// 原生侧有没有托盘（非 Windows 或加载失败时为 false，界面据此说明）
  static bool get trayReady => _trayReady;

  /// 装一次就够：重复调用直接返回
  static void install() {
    if (_installed) return;
    _installed = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'action') {
        final action = '${call.arguments}';
        if (action == 'startAll') {
          await onStartAll?.call();
        } else if (action == 'stopAll') {
          await onStopAll?.call();
        } else if (action == 'beforeQuit') {
          try {
            await onBeforeQuit?.call();
          } finally {
            await quitNow();
          }
        }
      }
      return null;
    });
  }

  /// 原生侧托盘图标是否真的挂上了（设置页直接显示，不猜）
  static Future<bool> trayReadyNow() async {
    try {
      final ok = await _channel.invokeMethod<bool>('isTrayReady');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 托盘悬停文字：带上下行速率的简短状态
  static Future<String> hotkeyInfo() async {
    try {
      final raw = await _channel.invokeMethod<String>('hotkeys');
      return raw ?? '';
    } catch (_) {
      return '';
    }
  }

  /// 托盘图标按状态换色（stopped/single/multi/takeover/starting/error）。
  /// 只在真的变了才发，避免每秒一次 NIM_MODIFY 刷 explorer。
  static String _trayState = '';
  static Future<void> setTrayState(String state) async {
    if (state == _trayState) return;
    if (!_trayReady) return;
    try {
      await _channel.invokeMethod<void>('setTrayState', state);
      _trayState = state;
    } on MissingPluginException {
      _trayReady = false;
    } catch (_) {}
  }

  /// 当前模式（single / multi）推给原生：托盘右键菜单的措辞要跟着换，
  /// 单端口模式下不能再写「启动全部端口」（用户 2026-12-29 指出的）。
  static String _trayMode = '';
  static Future<void> setTrayMode(String mode) async {
    if (mode == _trayMode) return;
    _trayMode = mode;
    if (!_trayReady) return;
    try {
      await _channel.invokeMethod<void>('setTrayMode', mode);
    } on MissingPluginException {
      _trayReady = false;
    } catch (_) {}
  }

  static Future<void> setTooltip(String text) async {    if (!_trayReady) return;
    try {
      await _channel.invokeMethod<void>('setTooltip', text);
    } on MissingPluginException {
      _trayReady = false;
    } catch (_) {
      // 托盘偶发失败不影响主流程
    }
  }

  /// 关窗口是退出还是收进托盘
  static Future<void> setCloseToTray(bool on) async {
    if (!_trayReady) return;
    try {
      await _channel.invokeMethod<void>('setCloseToTray', on);
    } on MissingPluginException {
      _trayReady = false;
    } catch (_) {}
  }

  /// 让原生侧的托盘右键菜单跟随应用深浅色（系统菜单默认跟系统主题走，
  /// 深色界面里弹出一块浅色菜单会很突兀）
  static Future<void> setDarkMenu(bool dark) async {
    if (_darkMenu == dark) return;
    _darkMenu = dark;
    try {
      await _channel.invokeMethod<void>('setDarkMenu', dark);
    } catch (_) {}
  }

  static Future<void> hideWindow() async {
    try {
      await _channel.invokeMethod<void>('hide');
    } catch (_) {}
  }

  static Future<void> showWindow() async {
    try {
      await _channel.invokeMethod<void>('show');
    } catch (_) {}
  }

  /// 收尾做完后真关窗口（原生 DestroyWindow，进程随之退出）
  static Future<void> quitNow() async {
    try {
      await _channel.invokeMethod<void>('quitNow');
    } catch (_) {}
  }
}
