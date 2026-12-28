#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <shlobj.h>

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

// 单实例：互斥体名要跟 Dart 侧（win_host.dart）区分开，各管一段。
// v1 是上一版 Dart 用的名字，这里升到 v2，免得旧进程的锁把新版挡住。
constexpr wchar_t kSingleMutex[] = L"EgressNest.SingleInstance.v2";

// Flutter runner 的窗口类是模板固定的；同类名的别的 Flutter 应用靠标题区分。
constexpr wchar_t kWindowClass[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
constexpr wchar_t kWindowTitle[] = L"EgressNest";

// 第二实例请主实例把窗口恢复出来（在主实例自己的线程里执行，才不会被 UIPI 拦）
constexpr UINT kMsgRestore = WM_APP + 9;
// 安装包用 --quit 触发：请求主实例走「真退出」（停内核、移图标、释放单实例锁）
constexpr UINT kMsgQuitRequest = WM_APP + 12;

struct FindCtx {
  HWND found;
  DWORD self_pid;
};

BOOL CALLBACK FindPrimaryProc(HWND hwnd, LPARAM lparam) {
  auto* ctx = reinterpret_cast<FindCtx*>(lparam);
  wchar_t cls[64] = {};
  if (::GetClassNameW(hwnd, cls, 64) == 0) {
    return TRUE;
  }
  if (::wcscmp(cls, kWindowClass) != 0) {
    return TRUE;
  }
  DWORD pid = 0;
  ::GetWindowThreadProcessId(hwnd, &pid);
  if (pid == ctx->self_pid) {
    return TRUE;
  }
  wchar_t title[256] = {};
  ::GetWindowTextW(hwnd, title, 256);
  if (::wcsstr(title, kWindowTitle) == nullptr) {
    return TRUE;
  }
  ctx->found = hwnd;
  return FALSE;
}

}  // namespace

// 窗口位置/大小记忆：以前是 Dart 首帧后 WinHost.restoreWindowRect 调 SetWindowPos 复原，
// 实测在真机上会把 Flutter 的交换链弄成整窗白屏（只有再拖一下窗口才回来）。
// 改成在创建窗口、出首帧之前就按 ui.json 摆好，引擎从一开始就在正确尺寸上渲染。
// ui.json 结构固定（Dart 侧写的），这里只做宽松的键值提取，读失败就用默认尺寸。
static bool ReadSavedWindowRect(int *x, int *y, int *w, int *h) {
  wchar_t appdata[MAX_PATH] = {};
  if (FAILED(::SHGetFolderPathW(nullptr, CSIDL_APPDATA, nullptr, 0, appdata))) {
    return false;
  }
  const std::wstring file =
      std::wstring(appdata) + L"\\egress-nest\\data\\ui.json";
  HANDLE f = ::CreateFileW(file.c_str(), GENERIC_READ,
                           FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                           OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (f == INVALID_HANDLE_VALUE) {
    // 改名前的旧数据目录：首次用新版本启动时 Dart 侧才做迁移，
    // 这里先借旧 ui.json 把窗口位置恢复出来。
    const std::wstring legacy =
        std::wstring(appdata) + L"\\mihomo-port-hub\\data\\ui.json";
    f = ::CreateFileW(legacy.c_str(), GENERIC_READ,
                      FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
                      FILE_ATTRIBUTE_NORMAL, nullptr);
  }
  if (f == INVALID_HANDLE_VALUE) {
    return false;
  }
  char buf[16384] = {};
  DWORD read = 0;
  const BOOL ok = ::ReadFile(f, buf, sizeof(buf) - 1, &read, nullptr);
  ::CloseHandle(f);
  if (!ok || read == 0) {
    return false;
  }
  buf[read] = 0;

  const char *win = std::strstr(buf, "\"window\"");
  if (win == nullptr) {
    return false;
  }
  auto pick = [&](const char *key, int *out) -> bool {
    const char *p = std::strstr(win, key);
    if (p == nullptr) {
      return false;
    }
    p += std::strlen(key);
    while (*p != 0 && *p != ':') {
      ++p;
    }
    if (*p == ':') {
      ++p;
    }
    while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r') {
      ++p;
    }
    char *end = nullptr;
    const long v = std::strtol(p, &end, 10);
    if (end == p) {
      return false;
    }
    *out = static_cast<int>(v);
    return true;
  };

  int vx = 0;
  int vy = 0;
  int vw = 0;
  int vh = 0;
  if (!pick("\"x\"", &vx) || !pick("\"y\"", &vy) || !pick("\"w\"", &vw) ||
      !pick("\"h\"", &vh)) {
    return false;
  }
  if (vw < 640 || vh < 480) {
    return false;
  }
  *x = vx;
  *y = vy;
  *w = vw;
  *h = vh;
  return true;
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  // ---- 单实例：一定要在建窗口、挂托盘图标**之前**判 ----
  // 上一版把这段放在 Dart 的 main() 里，第二个进程那时已经建好（还不可见的）窗口、
  // 也已经往托盘加了图标；判定失败走 exit(0) 不经过 WM_DESTROY，
  // 托盘图标永远删不掉 —— 真机上的表现就是「托盘越点越多、点了没反应」。
  HANDLE single_mutex = ::CreateMutexW(nullptr, FALSE, kSingleMutex);
  const bool is_primary =
      single_mutex != nullptr && ::GetLastError() != ERROR_ALREADY_EXISTS;
  if (!is_primary) {
    FindCtx ctx{nullptr, ::GetCurrentProcessId()};
    ::EnumWindows(FindPrimaryProc, reinterpret_cast<LPARAM>(&ctx));
    // 安装包升级前要「先让旧进程正常退出」：带 --quit 启动第二实例时
    // 不恢复窗口，而是把退出请求交给主实例走同一条真退出路径
    const bool want_quit =
        command_line != nullptr && ::wcsstr(command_line, L"--quit") != nullptr;
    if (ctx.found != nullptr) {
      DWORD_PTR ignored = 0;
      if (want_quit) {
        ::SendMessageTimeout(ctx.found, kMsgQuitRequest, 0, 0, SMTO_ABORTIFHUNG,
                             3000, &ignored);
      } else {
        // 让主实例在自己的线程里 ShowWindow/RESTORE（跨进程直接调会被系统拦）
        ::SendMessageTimeout(ctx.found, kMsgRestore, 0, 0, SMTO_ABORTIFHUNG, 3000,
                             &ignored);
        // 本进程是用户刚启动的，有抢前台的许可；把它让给主实例
        DWORD owner_pid = 0;
        ::GetWindowThreadProcessId(ctx.found, &owner_pid);
        if (owner_pid != 0) {
          ::AllowSetForegroundWindow(owner_pid);
        }
        // 再补一次：主实例处理完消息后把窗口提到最前
        // 用户 2026-12-28 01:48：这里不再自己 SetForegroundWindow 一次，
        // 只把前台许可让给主实例，由 RestoreWindow 正常提一次，
        // 避免「双实例唤回连抢两次前台、压住用户正在用的窗口」。
      }
    }
    if (single_mutex != nullptr) {
      ::CloseHandle(single_mutex);
    }
    return EXIT_SUCCESS;  // 不建窗口、不加托盘、不进 Dart
  }
  // 告诉 Dart 侧「单实例已经由 C++ 拿下了」，别再用 v1 的锁把自己判成第二实例
  ::SetEnvironmentVariableW(L"MPH_PRIMARY", L"1");

  // 安装包升级前会用 --quit 请旧进程退出；若此刻没有旧进程，这一进程就是主实例，
  // 直接退出，不建窗口、不进 Dart —— 否则安装包的 nsExec 会一直等这个「新开」的界面。
  if (command_line != nullptr && ::wcsstr(command_line, L"--quit") != nullptr) {
    if (single_mutex != nullptr) {
      ::CloseHandle(single_mutex);
    }
    return EXIT_SUCCESS;
  }

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(60, 40);
  Win32Window::Size size(1340, 880);

  int wx = 0;
  int wy = 0;
  int ww = 0;
  int wh = 0;
  if (ReadSavedWindowRect(&wx, &wy, &ww, &wh)) {
    // 夹进工作区，别让记忆里的坐标把窗口放到屏幕外
    RECT work = {};
    ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
    const int wl = static_cast<int>(work.left);
    const int wt = static_cast<int>(work.top);
    const int wr = static_cast<int>(work.right);
    const int wb = static_cast<int>(work.bottom);
    const int scr_w = wr - wl;
    const int scr_h = wb - wt;
    ww = std::max(640, std::min(ww, scr_w));
    wh = std::max(480, std::min(wh, scr_h));
    wx = std::max(wl - ww + 120, std::min(wx, wr - 120));
    wy = std::max(wt, std::min(wy, wb - 120));
    origin = Win32Window::Point(wx, wy);
    size = Win32Window::Size(static_cast<unsigned int>(ww),
                             static_cast<unsigned int>(wh));
  }

  if (!window.Create(L"EgressNest", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
