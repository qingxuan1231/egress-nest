/// Windows 宿主能力（纯 FFI，不加插件、不动 C++ runner）：
/// - 单实例锁：第二个进程发现互斥体已存在，就把已有窗口唤到前台并退出
/// - 窗口位置/大小记忆：读回窗口矩形，下次启动复原（并保证不跑出屏幕）
///
/// 非 Windows 平台全部静默跳过，调用方不需要写平台判断。
library;

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

final class _Rect extends Struct {
  @Int32()
  external int left;
  @Int32()
  external int top;
  @Int32()
  external int right;
  @Int32()
  external int bottom;
}

typedef _CreateMutexWNative = IntPtr Function(
  Pointer<Void> attrs,
  Int32 owner,
  Pointer<Utf16> name,
);
typedef _CreateMutexWDart = int Function(
  Pointer<Void> attrs,
  int owner,
  Pointer<Utf16> name,
);

typedef _NoArgBoolNative = Int32 Function();
typedef _NoArgBoolDart = int Function();

typedef _FindWindowWNative = IntPtr Function(
  Pointer<Utf16> cls,
  Pointer<Utf16> title,
);
typedef _FindWindowWDart = int Function(
  Pointer<Utf16> cls,
  Pointer<Utf16> title,
);

typedef _HwndIntNative = Int32 Function(IntPtr hwnd, Int32 value);
typedef _HwndIntDart = int Function(int hwnd, int value);

typedef _HwndNative = Int32 Function(IntPtr hwnd);
typedef _HwndDart = int Function(int hwnd);

typedef _GetWindowRectNative = Int32 Function(IntPtr hwnd, Pointer<_Rect> rect);
typedef _GetWindowRectDart = int Function(int hwnd, Pointer<_Rect> rect);

typedef _SetWindowPosNative = Int32 Function(
  IntPtr hwnd,
  IntPtr after,
  Int32 x,
  Int32 y,
  Int32 cx,
  Int32 cy,
  Uint32 flags,
);
typedef _SetWindowPosDart = int Function(
  int hwnd,
  int after,
  int x,
  int y,
  int cx,
  int cy,
  int flags,
);

typedef _GetSystemMetricsNative = Int32 Function(Int32 index);
typedef _GetSystemMetricsDart = int Function(int index);

typedef _EnumProcNative = Int32 Function(IntPtr hwnd, IntPtr lParam);
typedef _EnumWindowsNative = Int32 Function(
  Pointer<NativeFunction<_EnumProcNative>> proc,
  IntPtr lParam,
);
typedef _EnumWindowsDart = int Function(
  Pointer<NativeFunction<_EnumProcNative>> proc,
  int lParam,
);

typedef _GetWindowPidNative = Uint32 Function(IntPtr hwnd, Pointer<Uint32> pid);
typedef _GetWindowPidDart = int Function(int hwnd, Pointer<Uint32> pid);

typedef _GetClassNameWNative = Int32 Function(
  IntPtr hwnd,
  Pointer<Utf16> buffer,
  Int32 maxCount,
);
typedef _GetClassNameWDart = int Function(
  int hwnd,
  Pointer<Utf16> buffer,
  int maxCount,
);

typedef _OpenProcessNative = IntPtr Function(
  Uint32 access,
  Int32 inherit,
  Uint32 pid,
);
typedef _OpenProcessDart = int Function(int access, int inherit, int pid);

/// SwitchToThisWindow(HWND, BOOL)：把窗口真正提到前台（SetForegroundWindow
/// 在后台进程里会被系统静默拒绝）
typedef _SwitchToNative = Void Function(IntPtr hwnd, Int32 altTab);
typedef _SwitchToDart = void Function(int hwnd, int altTab);

/// AllowSetForegroundWindow(DWORD pid)：把「允许抢前台」的许可让给别的进程
typedef _AllowSetFgNative = Int32 Function(Int32 pid);
typedef _AllowSetFgDart = int Function(int pid);

typedef _QueryImageNative = Int32 Function(
  IntPtr process,
  Uint32 flags,
  Pointer<Utf16> buffer,
  Pointer<Uint32> size,
);
typedef _QueryImageDart = int Function(
  int process,
  int flags,
  Pointer<Utf16> buffer,
  Pointer<Uint32> size,
);

/// RTL_OSVERSIONINFOEXW：RtlGetVersion 的入参/出参
final class _OsVersionInfo extends Struct {
  @Uint32()
  external int dwOSVersionInfoSize;
  @Uint32()
  external int dwMajorVersion;
  @Uint32()
  external int dwMinorVersion;
  @Uint32()
  external int dwBuildNumber;
  @Uint32()
  external int dwPlatformId;
  @Array(128)
  external Array<Uint16> szCSDVersion;
  @Uint16()
  external int wServicePackMajor;
  @Uint16()
  external int wServicePackMinor;
  @Uint16()
  external int wSuiteMask;
  @Uint8()
  external int wProductType;
  @Uint8()
  external int wReserved;
}

typedef _RtlGetVersionNative = Int32 Function(Pointer<_OsVersionInfo> info);
typedef _RtlGetVersionDart = int Function(Pointer<_OsVersionInfo> info);

typedef _RegGetValueNative = Int32 Function(
  IntPtr hkey,
  Pointer<Utf16> subKey,
  Pointer<Utf16> value,
  Uint32 flags,
  Pointer<Uint32> type,
  Pointer<Void> data,
  Pointer<Uint32> size,
);
typedef _RegGetValueDart = int Function(
  int hkey,
  Pointer<Utf16> subKey,
  Pointer<Utf16> value,
  int flags,
  Pointer<Uint32> type,
  Pointer<Void> data,
  Pointer<Uint32> size,
);

/// 一个窗口矩形（物理像素）
class HostRect {
  const HostRect(this.x, this.y, this.width, this.height);

  final int x;
  final int y;
  final int width;
  final int height;

  bool get isUsable => width >= 640 && height >= 480;

  @override
  String toString() => '$x,$y $width×$height';
}

abstract final class WinHost {
  /// Flutter Windows runner 的窗口类名（见 windows/runner/win32_window.cpp）
  static const String _windowClass = 'FLUTTER_RUNNER_WIN32_WINDOW';

  /// 互斥体名：会话内唯一即可，不加 Global\ 前缀（避免要管理员权限）
  static const String _mutexName = 'EgressNest.SingleInstance.v1';

  static const int _errorAlreadyExists = 183;
  static const int _swShow = 5;
  static const int _swRestore = 9;
  static const int _swpNoZOrder = 0x0004;
  static const int _swpNoActivate = 0x0010;
  static const int _smCxScreen = 0;
  static const int _smCyScreen = 1;

  static bool _ready = false;
  static DynamicLibrary? _user32;
  static DynamicLibrary? _kernel32;

  static _CreateMutexWDart? _createMutex;
  static _FindWindowWDart? _findWindow;
  static _HwndIntDart? _showWindow;
  static _HwndDart? _setForegroundWindow;
  static _HwndDart? _isIconic;
  static _GetWindowRectDart? _getWindowRect;
  static _SetWindowPosDart? _setWindowPos;
  static _GetSystemMetricsDart? _getSystemMetrics;
  static _NoArgBoolDart? _getLastError;
  static _EnumWindowsDart? _enumWindows;
  static _GetWindowPidDart? _getWindowPid;
  static _GetClassNameWDart? _getClassName;
  static _OpenProcessDart? _openProcess;
  static _QueryImageDart? _queryImage;
  static _HwndDart? _closeHandle;
  static _SwitchToDart? _switchTo;
  static _AllowSetFgDart? _allowSetForeground;

  /// 进程持有的互斥体句柄，不能释放
  static int _mutex = 0;

  /// 上一次设置过的窗口矩形，避免每秒重复 SetWindowPos
  static HostRect? _appliedRect;

  static void _ensure() {
    if (_ready) return;
    _ready = true;
    if (!Platform.isWindows) return;
    try {
      _user32 = DynamicLibrary.open('user32.dll');
      _kernel32 = DynamicLibrary.open('kernel32.dll');
      _createMutex = _kernel32!
          .lookupFunction<_CreateMutexWNative, _CreateMutexWDart>(
            'CreateMutexW',
          );
      _getLastError = _kernel32!
          .lookupFunction<_NoArgBoolNative, _NoArgBoolDart>('GetLastError');
      _findWindow = _user32!
          .lookupFunction<_FindWindowWNative, _FindWindowWDart>('FindWindowW');
      _showWindow = _user32!.lookupFunction<_HwndIntNative, _HwndIntDart>(
        'ShowWindow',
      );
      _setForegroundWindow = _user32!.lookupFunction<_HwndNative, _HwndDart>(
        'SetForegroundWindow',
      );
      _isIconic = _user32!.lookupFunction<_HwndNative, _HwndDart>('IsIconic');
      _getWindowRect = _user32!
          .lookupFunction<_GetWindowRectNative, _GetWindowRectDart>(
            'GetWindowRect',
          );
      _setWindowPos = _user32!
          .lookupFunction<_SetWindowPosNative, _SetWindowPosDart>(
            'SetWindowPos',
          );
      _getSystemMetrics = _user32!
          .lookupFunction<_GetSystemMetricsNative, _GetSystemMetricsDart>(
            'GetSystemMetrics',
          );
      _enumWindows = _user32!
          .lookupFunction<_EnumWindowsNative, _EnumWindowsDart>('EnumWindows');
      _getWindowPid = _user32!
          .lookupFunction<_GetWindowPidNative, _GetWindowPidDart>(
            'GetWindowThreadProcessId',
          );
      _getClassName = _user32!
          .lookupFunction<_GetClassNameWNative, _GetClassNameWDart>(
            'GetClassNameW',
          );
      _closeHandle = _kernel32!.lookupFunction<_HwndNative, _HwndDart>(
        'CloseHandle',
      );
      _openProcess = _kernel32!
          .lookupFunction<_OpenProcessNative, _OpenProcessDart>('OpenProcess');
      _queryImage = _kernel32!
          .lookupFunction<_QueryImageNative, _QueryImageDart>(
            'QueryFullProcessImageNameW',
          );
      _switchTo = _user32!.lookupFunction<_SwitchToNative, _SwitchToDart>(
        'SwitchToThisWindow',
      );
      _allowSetForeground = _user32!
          .lookupFunction<_AllowSetFgNative, _AllowSetFgDart>(
            'AllowSetForegroundWindow',
          );
    } catch (_) {
      _user32 = null;
      _kernel32 = null;
    }
  }

  /// true：本进程是唯一实例，可以继续启动；
  /// false：已有实例在跑，调用方应唤起它并退出。
  static bool acquireSingleInstance() {
    _ensure();
    if (!Platform.isWindows || _createMutex == null) return true;
    try {
      final name = _mutexName.toNativeUtf16();
      var lastError = 0;
      try {
        _mutex = _createMutex!(nullptr, 0, name);
        // 必须在 calloc.free 之前读：free() 会把 last error 冲成 0（实测）
        lastError = _getLastError?.call() ?? 0;
      } finally {
        calloc.free(name);
      }
      if (_mutex == 0) return true; // 建不出来就不拦，宁可多开也不要打不开
      return lastError != _errorAlreadyExists;
    } catch (_) {
      return true;
    }
  }

  /// 把已有的窗口唤到前台（第二实例调用）
  ///
  /// 判据必须同时满足三条，缺一条都会唤错窗口：
  /// 1. 窗口类名就是 Flutter runner 的窗口类（否则会撞上任何顶层窗口）
  /// 2. 不是本进程（第二实例自己也有窗口，按类名找会先找到自己）
  /// 3. 进程的可执行文件路径与本进程完全一致（排除别的 Flutter 应用）
  ///
  /// 特别注意：**不能**用 IsWindowVisible 过滤。窗口缩到托盘后是隐藏的，
  /// 一过滤就找不到，于是「托盘里已有实例、双击启动却又开出第二个进程」。
  static bool focusExistingWindow() {
    final hwnd = _findOtherWindow();
    final target = hwnd != 0 ? hwnd : windowHandle();
    if (target == 0) return false;
    try {
      // 顺序：先 SHOW（隐藏态 RESTORE 无效），再 RESTORE（最小化态），最后抢前台
      _showWindow?.call(target, _swShow);
      if ((_isIconic?.call(target) ?? 0) != 0)
        _showWindow?.call(target, _swRestore);
      // 本进程（第二次启动的那个）此刻是「用户刚操作」的进程，有抢前台的许可；
      // 把它交给已有实例（ASFW_ANY = -1），再让已有实例自己 SwitchToThisWindow，
      // 否则 Windows 会把 SetForegroundWindow 静默拒掉，用户只看到窗口在任务栏闪。
      _allowSetForeground?.call(-1);
      _setForegroundWindow?.call(target);
      _switchTo?.call(target, 1);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 枚举顶层窗口，找「同类名 + 同 exe + 不是自己」的那个窗口（不看可见性）
  static int _findOtherWindow() {
    _ensure();
    if (!Platform.isWindows || _enumWindows == null || _getWindowPid == null)
      return 0;
    final self = pid;
    final selfExe = Platform.resolvedExecutable.toLowerCase();
    var found = 0;
    final callback = NativeCallable<_EnumProcNative>.isolateLocal(
      (int hwnd, int _) {
        if (hwnd == 0) return 1;
        if (_classNameOf(hwnd) != _windowClass) return 1;
        final pidPtr = calloc<Uint32>();
        try {
          _getWindowPid!(hwnd, pidPtr);
          final owner = pidPtr.value;
          if (owner == self) return 1;
          final exePath = _exePathOfPid(owner).toLowerCase();
          if (exePath.isEmpty || exePath != selfExe) return 1;
          found = hwnd;
          return 0; // 停止枚举
        } catch (_) {
          // 单个窗口查不到就跳过
        } finally {
          calloc.free(pidPtr);
        }
        return 1;
      },
      exceptionalReturn: 1, // 回调抛异常时当作「继续枚举」，别把宿主进程带崩
    );
    try {
      _enumWindows!(callback.nativeFunction, 0);
    } catch (_) {
      return 0;
    } finally {
      callback.close();
    }
    return found;
  }

  static String _classNameOf(int hwnd) {
    final getter = _getClassName;
    if (getter == null) return '';
    final buffer = calloc<Uint16>(256);
    try {
      final length = getter(hwnd, buffer.cast<Utf16>(), 256);
      if (length <= 0) return '';
      return buffer.cast<Utf16>().toDartString();
    } catch (_) {
      return '';
    } finally {
      calloc.free(buffer);
    }
  }

  /// 某个 PID 的可执行文件全路径（拿不到返回空串）
  static String _exePathOfPid(int target) {
    final open = _openProcess;
    final query = _queryImage;
    if (open == null || query == null) return '';
    // PROCESS_QUERY_LIMITED_INFORMATION：Vista 之后查路径的最低权限
    final handle = open(0x1000, 0, target);
    if (handle == 0) return '';
    final size = calloc<Uint32>()..value = 1024;
    final buffer = calloc<Uint16>(1024);
    try {
      final ok = query(handle, 0, buffer.cast<Utf16>(), size);
      if (ok == 0) return '';
      return buffer.cast<Utf16>().toDartString();
    } catch (_) {
      return '';
    } finally {
      _closeHandle?.call(handle);
      calloc.free(buffer);
      calloc.free(size);
    }
  }

  static int windowHandle() {
    _ensure();
    if (!Platform.isWindows || _findWindow == null) return 0;
    try {
      final cls = _windowClass.toNativeUtf16();
      try {
        return _findWindow!(cls, nullptr);
      } finally {
        calloc.free(cls);
      }
    } catch (_) {
      return 0;
    }
  }

  /// 当前窗口矩形；拿不到返回 null
  static HostRect? windowRect() {
    _ensure();
    if (!Platform.isWindows || _getWindowRect == null) return null;
    final hwnd = windowHandle();
    if (hwnd == 0) return null;
    final ptr = calloc<_Rect>();
    try {
      final ok = _getWindowRect!(hwnd, ptr);
      if (ok == 0) return null;
      final rect = ptr.ref;
      return HostRect(
        rect.left,
        rect.top,
        rect.right - rect.left,
        rect.bottom - rect.top,
      );
    } catch (_) {
      return null;
    } finally {
      calloc.free(ptr);
    }
  }

  /// 复原窗口位置；超出屏幕时夹回可见区域
  static bool restoreWindowRect(HostRect rect) {
    _ensure();
    if (!Platform.isWindows || _setWindowPos == null) return false;
    final hwnd = windowHandle();
    if (hwnd == 0 || !rect.isUsable) return false;
    final screenW = _getSystemMetrics?.call(_smCxScreen) ?? 1920;
    final screenH = _getSystemMetrics?.call(_smCyScreen) ?? 1080;
    final width = rect.width.clamp(640, screenW);
    final height = rect.height.clamp(480, screenH);
    final x = rect.x.clamp(-width + 120, screenW - 120);
    final y = rect.y.clamp(0, screenH - 120);
    try {
      final ok = _setWindowPos!(
        hwnd,
        0,
        x,
        y,
        width,
        height,
        _swpNoZOrder | _swpNoActivate,
      );
      if (ok != 0) _appliedRect = HostRect(x, y, width, height);
      return ok != 0;
    } catch (_) {
      return false;
    }
  }

  /// 应用内不需要主动改窗口大小，这里只用来记下"已经放到位"的矩形
  static void remember(HostRect rect) => _appliedRect = rect;

  static HostRect? get appliedRect => _appliedRect;

  // ------------------------------------------------------------ 系统版本

  /// 注册表里 Windows 版本信息的键
  static const String _currentVersionKey =
      r'SOFTWARE\Microsoft\Windows NT\CurrentVersion';

  static const int _hkeyLocalMachine = 0x80000002;
  static const int _rrfRtRegSz = 0x00000002;
  static const int _rrfRtRegDword = 0x00000010;

  static bool _versionLoaded = false;
  static bool _versionReady = false;
  static String _versionText = '';
  static DynamicLibrary? _ntdll;
  static DynamicLibrary? _advapi;
  static _RtlGetVersionDart? _rtlGetVersion;
  static _RegGetValueDart? _regGetValue;

  static void _ensureVersion() {
    if (_versionReady) return;
    _versionReady = true;
    if (!Platform.isWindows) return;
    try {
      _ntdll = DynamicLibrary.open('ntdll.dll');
      _rtlGetVersion = _ntdll!
          .lookupFunction<_RtlGetVersionNative, _RtlGetVersionDart>(
            'RtlGetVersion',
          );
    } catch (_) {
      _rtlGetVersion = null;
    }
    try {
      _advapi = DynamicLibrary.open('advapi32.dll');
      _regGetValue = _advapi!
          .lookupFunction<_RegGetValueNative, _RegGetValueDart>(
            'RegGetValueW',
          );
    } catch (_) {
      _regGetValue = null;
    }
  }

  static String _regText(String value) {
    final get = _regGetValue;
    if (get == null) return '';
    final key = _currentVersionKey.toNativeUtf16();
    final name = value.toNativeUtf16();
    final size = calloc<Uint32>()..value = 512;
    final type = calloc<Uint32>();
    final buffer = calloc<Uint16>(512);
    try {
      final ok = get(
        _hkeyLocalMachine,
        key,
        name,
        _rrfRtRegSz,
        type,
        buffer.cast<Void>(),
        size,
      );
      if (ok != 0) return '';
      return buffer.cast<Utf16>().toDartString().trim();
    } catch (_) {
      return '';
    } finally {
      calloc.free(key);
      calloc.free(name);
      calloc.free(size);
      calloc.free(type);
      calloc.free(buffer);
    }
  }

  static int? _regDword(String value) {
    final get = _regGetValue;
    if (get == null) return null;
    final key = _currentVersionKey.toNativeUtf16();
    final name = value.toNativeUtf16();
    final size = calloc<Uint32>()..value = 4;
    final type = calloc<Uint32>();
    final data = calloc<Uint32>();
    try {
      final ok = get(
        _hkeyLocalMachine,
        key,
        name,
        _rrfRtRegDword,
        type,
        data.cast<Void>(),
        size,
      );
      if (ok != 0) return null;
      return data.value;
    } catch (_) {
      return null;
    } finally {
      calloc.free(key);
      calloc.free(name);
      calloc.free(size);
      calloc.free(type);
      calloc.free(data);
    }
  }

  /// CPU 架构（x64 / arm64 / x86），取系统环境变量，再退回 Dart 自己的 ABI
  static String _arch() {
    final env =
        (Platform.environment['PROCESSOR_ARCHITEW6432'] ??
                Platform.environment['PROCESSOR_ARCHITECTURE'] ??
                '')
            .toUpperCase();
    if (env.contains('ARM64')) return 'arm64';
    if (env.contains('AMD64') || env.contains('X86_64') || env.contains('EM64T'))
      return 'x64';
    if (env.contains('X86')) return 'x86';
    return switch (Abi.current()) {
      Abi.windowsX64 => 'x64',
      Abi.windowsArm64 => 'arm64',
      Abi.windowsIA32 => 'x86',
      _ => '',
    };
  }

  /// 真实 Windows 版本，例如
  /// `Windows 11 Pro for Workstations 26H2 · build 26300.10253 · x64`。
  ///
  /// 为什么不用 `Platform.operatingSystemVersion`：它是 Dart 运行时拼出来的
  /// 字符串，受进程清单里的兼容版本影响，还会把内核版本当成系统名；
  /// 也不能用 `GetVersionEx`（同样被清单骗）。这里用两个真实来源：
  /// - ntdll!RtlGetVersion → 真实主/次/build 号（不受兼容模式影响）
  /// - 注册表 CurrentVersion 的 ProductName / DisplayVersion / UBR
  ///   （ProductName 在 Win11 上仍写着 "Windows 10"，所以按 build≥22000 判 11）
  /// 读不到就返回空串，界面写「未知」——绝不填一个错的。
  static String systemVersion() {
    if (_versionLoaded) return _versionText;
    _versionLoaded = true;
    if (!Platform.isWindows) return _versionText = '';
    _ensureVersion();

    var build = 0;
    if (_rtlGetVersion != null) {
      final info = calloc<_OsVersionInfo>();
      try {
        info.ref.dwOSVersionInfoSize = sizeOf<_OsVersionInfo>();
        if (_rtlGetVersion!(info) == 0) build = info.ref.dwBuildNumber;
      } catch (_) {
        build = 0;
      } finally {
        calloc.free(info);
      }
    }
    final buildText = _regText('CurrentBuildNumber');
    if (build == 0) build = int.tryParse(buildText) ?? 0;
    final ubr = _regDword('UBR');
    final display = _regText('DisplayVersion');
    var edition = _regText('ProductName');
    for (final prefix in const ['Windows 11 ', 'Windows 10 ', 'Windows ']) {
      if (edition.startsWith(prefix)) {
        edition = edition.substring(prefix.length);
        break;
      }
    }

    final name = build >= 22000
        ? 'Windows 11'
        : (build >= 10240 ? 'Windows 10' : (build > 0 ? 'Windows' : ''));
    if (name.isEmpty && edition.isEmpty && display.isEmpty) {
      return _versionText = '';
    }
    final head = [name, edition].where((s) => s.isNotEmpty).join(' ');
    final bits = <String>[];
    if (head.isNotEmpty) bits.add(head);
    if (display.isNotEmpty) bits.add(display);
    final number = build > 0
        ? '${buildText.isNotEmpty ? buildText : build}'
              '${ubr != null && buildText.isNotEmpty ? '.$ubr' : ''}'
        : '';
    if (number.isNotEmpty) bits.add('build $number');
    final arch = _arch();
    if (arch.isNotEmpty) bits.add(arch);
    return _versionText = bits.join(' · ');
  }
}
