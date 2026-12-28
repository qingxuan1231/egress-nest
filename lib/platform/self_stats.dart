import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// 本进程的 CPU 占用与内存占用（侧边栏用）。
///
/// 为什么自己算：Flutter 桌面没有现成的「本进程 CPU% / 工作集」接口，
/// CPU 占用必须靠 GetProcessTimes 两次采样差值算；内存用 psapi 的
/// GetProcessMemoryInfo 取 WorkingSetSize（任务管理器「内存」那一列同口径）。
/// 拿不到就返回 null，界面显示「—」，不猜。
class SelfStats {
  SelfStats._();

  static bool _ready = false;
  static bool _ok = false;

  static _GetCurrentProcessDart? _getCurrentProcess;
  static _GetProcessTimesDart? _getProcessTimes;
  static _GetProcessMemoryInfoDart? _getProcessMemoryInfo;

  static int _cores = 1;
  static int _lastCpu100ns = 0;
  static int _lastWallUs = 0;
  static double? _cpuPercent;

  static void _ensure() {
    if (_ready) return;
    _ready = true;
    if (!Platform.isWindows) return;
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final psapi = DynamicLibrary.open('psapi.dll');
      _getCurrentProcess = kernel32
          .lookupFunction<_GetCurrentProcessNative, _GetCurrentProcessDart>(
            'GetCurrentProcess',
          );
      _getProcessTimes = kernel32
          .lookupFunction<_GetProcessTimesNative, _GetProcessTimesDart>(
            'GetProcessTimes',
          );
      _getProcessMemoryInfo = psapi
          .lookupFunction<
            _GetProcessMemoryInfoNative,
            _GetProcessMemoryInfoDart
          >('GetProcessMemoryInfo');
      _cores = Platform.numberOfProcessors < 1
          ? 1
          : Platform.numberOfProcessors;
      _ok = true;
    } catch (_) {
      _ok = false;
    }
  }

  /// 采一次样，返回 (CPU 百分比, 内存字节)。第一次采样只建基线，CPU 返回 null。
  static ({double? cpu, int? memory}) sample() {
    _ensure();
    if (!_ok || !Platform.isWindows) return (cpu: null, memory: null);
    final handle = _getCurrentProcess!();
    // 内存：PROCESS_MEMORY_COUNTERS 共 10 个字段，第一个 cb 必须先写对
    int? memory;
    try {
      final pmc = calloc<_ProcessMemoryCounters>();
      try {
        pmc.ref.cb = sizeOf<_ProcessMemoryCounters>();
        final ok = _getProcessMemoryInfo!(handle, pmc, pmc.ref.cb);
        if (ok != 0) memory = pmc.ref.workingSetSize;
      } finally {
        calloc.free(pmc);
      }
    } catch (_) {}
    // CPU：kernel + user 时间（100ns）除以墙钟差值，再除核数
    try {
      final created = calloc<_FileTime>();
      final exited = calloc<_FileTime>();
      final kernel = calloc<_FileTime>();
      final user = calloc<_FileTime>();
      try {
        final ok = _getProcessTimes!(
          handle,
          created,
          exited,
          kernel,
          user,
        );
        if (ok != 0) {
          int ticks(_FileTime t) =>
              t.dwLowDateTime | (t.dwHighDateTime << 32);
          final cpu100ns = ticks(kernel.ref) + ticks(user.ref);
          final wallUs = DateTime.now().microsecondsSinceEpoch;
          if (_lastWallUs > 0 && wallUs > _lastWallUs) {
            final cpuUs = (cpu100ns - _lastCpu100ns) ~/ 10;
            final wall = wallUs - _lastWallUs;
            final pct = cpuUs * 100.0 / wall / _cores;
            _cpuPercent = pct < 0 ? 0 : pct;
          }
          _lastCpu100ns = cpu100ns;
          _lastWallUs = wallUs;
        }
      } finally {
        calloc
          ..free(created)
          ..free(exited)
          ..free(kernel)
          ..free(user);
      }
    } catch (_) {}
    return (cpu: _cpuPercent, memory: memory);
  }
}

final class _FileTime extends Struct {
  @Uint32()
  external int dwLowDateTime;

  @Uint32()
  external int dwHighDateTime;
}

/// psapi.h 的 PROCESS_MEMORY_COUNTERS（x64：cb + 2×DWORD + 8×SIZE_T）
final class _ProcessMemoryCounters extends Struct {
  @Uint32()
  external int cb;

  @Uint32()
  external int pageFaultCount;

  @UintPtr()
  external int peakWorkingSetSize;

  @UintPtr()
  external int workingSetSize;

  @UintPtr()
  external int quotaPeakPagedPoolUsage;

  @UintPtr()
  external int quotaPagedPoolUsage;

  @UintPtr()
  external int quotaPeakNonPagedPoolUsage;

  @UintPtr()
  external int quotaNonPagedPoolUsage;

  @UintPtr()
  external int pagefileUsage;

  @UintPtr()
  external int peakPagefileUsage;
}

typedef _GetCurrentProcessNative = IntPtr Function();
typedef _GetCurrentProcessDart = int Function();

typedef _GetProcessTimesNative =
    Int32 Function(
      IntPtr hProcess,
      Pointer<_FileTime> creation,
      Pointer<_FileTime> exit,
      Pointer<_FileTime> kernel,
      Pointer<_FileTime> user,
    );
typedef _GetProcessTimesDart =
    int Function(
      int hProcess,
      Pointer<_FileTime> creation,
      Pointer<_FileTime> exit,
      Pointer<_FileTime> kernel,
      Pointer<_FileTime> user,
    );

typedef _GetProcessMemoryInfoNative =
    Int32 Function(
      IntPtr process,
      Pointer<_ProcessMemoryCounters> counters,
      Uint32 cb,
    );
typedef _GetProcessMemoryInfoDart =
    int Function(
      int process,
      Pointer<_ProcessMemoryCounters> counters,
      int cb,
    );
