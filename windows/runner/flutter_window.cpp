#include "flutter_window.h"

#include <vector>

#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <shlobj.h>

#include <cstdio>
#include <cmath>
#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

// 通知栏图标回调消息与菜单项 ID（都在本进程窗口消息里处理，
// 不起第二个线程、不注册全局钩子）
constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kMenuShow = 1001;
constexpr UINT kMenuStartAll = 1002;
constexpr UINT kMenuStopAll = 1003;
constexpr UINT kMenuExit = 1004;

// 全局热键 ID
constexpr int kHotkeyStartAll = 1;
constexpr int kHotkeyStopAll = 2;
constexpr int kHotkeyShow = 3;

// 托盘图标重试定时器
constexpr UINT_PTR kTrayRetryTimer = 101;
// 退出兜底：Dart 侧 5 秒内没回 quitNow 就自己关，别让「退出」变成卡在那里
constexpr UINT_PTR kQuitTimer = 102;
// 启动/自检中托盘黄色「呼吸」：只改亮度，不换图
constexpr UINT_PTR kTrayBlinkTimer = 103;
// 外部（安装包/脚本/第二个实例）请求真退出：和托盘「退出」同一条路
constexpr UINT kQuitRequestMessage = WM_APP + 12;

// 六态颜色（灰停 / 蓝单 / 绿多 / 紫接管 / 黄启动 / 红异常），
// 只用来给原图标上色和角标，不另画一套图案
COLORREF StateColor(const std::string& state) {
  if (state == "single") return RGB(37, 99, 235);
  if (state == "multi") return RGB(22, 163, 74);
  if (state == "takeover") return RGB(147, 51, 234);
  if (state == "starting") return RGB(234, 179, 8);
  if (state == "error") return RGB(220, 38, 38);
  return RGB(130, 130, 130);
}

int StateIndex(const std::string& state) {
  if (state == "single") return 1;
  if (state == "multi") return 2;
  if (state == "takeover") return 3;
  if (state == "starting") return 4;
  if (state == "error") return 5;
  return 0;
}

// 第二实例（C++ 侧拦下来的那个）请主实例把窗口恢复出来。
// 必须和 main.cpp 里的 kMsgRestore 用同一个数值。
constexpr UINT kRestoreMessage = WM_APP + 9;

}  // namespace

// 托盘状态 → 图标：现在不再读单独的 tray_*.ico，全部由原图标 app_icon 派生
// （停=去色、运行=原色+角标、接管=再加紫环），见 MakeTrayIcon。
HICON FlutterWindow::MakeTrayIcon(const std::string& state, int cx, int cy,
                                  bool dim) {
  if (cx <= 0 || cy <= 0) return nullptr;
  // 用户 2026-12-27 23:56 / 2026-12-28 00:01 定版：托盘就是**原本的世界树图标**
  // （和窗口/关于页同一个 app_icon 图形），只按状态整体换色调，
  // 不叠角标、不另画图案、不双图标；启动/自检时同图黄闪（明暗呼吸）。
  // 像素来源：直接读图标位图的 RGBA（DrawIconEx 不写 alpha，会变灰格子），
  // 再按目标尺寸做盒式平均缩放，边缘透明度完全由原图决定。
  HICON base = static_cast<HICON>(::LoadImage(
      ::GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON), IMAGE_ICON, 256,
      256, LR_DEFAULTCOLOR));
  if (base == nullptr) {
    base = static_cast<HICON>(
        ::LoadImage(::GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON),
                    IMAGE_ICON, 0, 0, LR_DEFAULTSIZE));
  }
  std::vector<unsigned char> src;  // BGRA，行自上而下
  int sw = 0;
  int sh = 0;
  if (base != nullptr) {
    ICONINFO si = {};
    if (::GetIconInfo(base, &si) && si.hbmColor != nullptr) {
      BITMAP bm = {};
      if (::GetObject(si.hbmColor, sizeof(bm), &bm) > 0) {
        sw = static_cast<int>(bm.bmWidth);
        sh = static_cast<int>(bm.bmHeight);
      }
      if (sw > 0 && sh > 0) {
        BITMAPV5HEADER hb = {};
        hb.bV5Size = sizeof(hb);
        hb.bV5Width = sw;
        hb.bV5Height = -sh;
        hb.bV5Planes = 1;
        hb.bV5BitCount = 32;
        hb.bV5Compression = BI_BITFIELDS;
        hb.bV5RedMask = 0x00FF0000;
        hb.bV5GreenMask = 0x0000FF00;
        hb.bV5BlueMask = 0x000000FF;
        hb.bV5AlphaMask = 0xFF000000;
        src.resize(static_cast<size_t>(sw) * sh * 4, 0);
        HDC sdc = ::GetDC(nullptr);
        const int got = ::GetDIBits(sdc, si.hbmColor, 0, sh, src.data(),
                                    reinterpret_cast<BITMAPINFO*>(&hb),
                                    DIB_RGB_COLORS);
        ::ReleaseDC(nullptr, sdc);
        if (got == 0) src.clear();
      }
      if (si.hbmColor != nullptr) ::DeleteObject(si.hbmColor);
      if (si.hbmMask != nullptr) ::DeleteObject(si.hbmMask);
    }
    ::DestroyIcon(base);
  }

  HDC screen = ::GetDC(nullptr);
  BITMAPV5HEADER bi = {};
  bi.bV5Size = sizeof(bi);
  bi.bV5Width = cx;
  bi.bV5Height = -cy;
  bi.bV5Planes = 1;
  bi.bV5BitCount = 32;
  bi.bV5Compression = BI_BITFIELDS;
  bi.bV5RedMask = 0x00FF0000;
  bi.bV5GreenMask = 0x0000FF00;
  bi.bV5BlueMask = 0x000000FF;
  bi.bV5AlphaMask = 0xFF000000;
  void* bits = nullptr;
  HBITMAP color = ::CreateDIBSection(screen, reinterpret_cast<BITMAPINFO*>(&bi),
                                     DIB_RGB_COLORS, &bits, nullptr, 0);
  ::ReleaseDC(nullptr, screen);
  if (color == nullptr || bits == nullptr) {
    if (color != nullptr) ::DeleteObject(color);
    return nullptr;
  }

  // 状态色 → 暗端 32%（轮廓）/ 亮端 +60% 白（高光）的双色渐变
  const COLORREF c = StateColor(state);
  const int br = static_cast<int>(GetRValue(c));
  const int bg = static_cast<int>(GetGValue(c));
  const int bb = static_cast<int>(GetBValue(c));
  const int darkR = br * 32 / 100;
  const int darkG = bg * 32 / 100;
  const int darkB = bb * 32 / 100;
  const int lightR = br + (255 - br) * 60 / 100;
  const int lightG = bg + (255 - bg) * 60 / 100;
  const int lightB = bb + (255 - bb) * 60 / 100;

  auto* px = static_cast<DWORD*>(bits);
  for (int y = 0; y < cy; ++y) {
    const int y0 = src.empty() ? 0 : y * sh / cy;
    int y1 = src.empty() ? 0 : (y + 1) * sh / cy;
    if (!src.empty() && y1 <= y0) y1 = y0 + 1;
    for (int x = 0; x < cx; ++x) {
      int r = 0;
      int g = 0;
      int b = 0;
      int a = 0;
      int n = 0;
      if (!src.empty()) {
        const int x0 = x * sw / cx;
        int x1 = (x + 1) * sw / cx;
        if (x1 <= x0) x1 = x0 + 1;
        for (int sy = y0; sy < y1 && sy < sh; ++sy) {
          const unsigned char* row =
              src.data() + (static_cast<size_t>(sy) * sw * 4);
          for (int sx = x0; sx < x1 && sx < sw; ++sx) {
            const unsigned char* p = row + static_cast<size_t>(sx) * 4;
            const int sa = p[3];
            r += p[2] * sa / 255;
            g += p[1] * sa / 255;
            b += p[0] * sa / 255;
            a += sa;
            ++n;
          }
        }
        if (a > 0) {
          // 反预乘，回到纯色
          r = r * 255 / a;
          g = g * 255 / a;
          b = b * 255 / a;
        } else {
          r = 0;
          g = 0;
          b = 0;
        }
        if (n > 0) a = a / n;
      }
      if (a <= 4) {
        px[y * cx + x] = 0;
        continue;
      }
      int lum = (r * 30 + g * 59 + b * 11) / 100;
      if (lum < 0) lum = 0;
      if (lum > 255) lum = 255;
      int nr = darkR + (lightR - darkR) * lum / 255;
      int ng = darkG + (lightG - darkG) * lum / 255;
      int nb = darkB + (lightB - darkB) * lum / 255;
      if (dim) {
        nr = nr * 55 / 100;
        ng = ng * 55 / 100;
        nb = nb * 55 / 100;
      }
      px[y * cx + x] = (static_cast<DWORD>(a) << 24) |
                       (static_cast<DWORD>(nr) << 16) |
                       (static_cast<DWORD>(ng) << 8) | static_cast<DWORD>(nb);
    }
  }

  HBITMAP mask = ::CreateBitmap(cx, cy, 1, 1, nullptr);
  ICONINFO ii = {};
  ii.fIcon = TRUE;
  ii.hbmMask = mask;
  ii.hbmColor = color;
  HICON out = ::CreateIconIndirect(&ii);
  ::DeleteObject(mask);
  ::DeleteObject(color);
  return out;
}

void FlutterWindow::BeginQuit() {
  if (quitting_) return;
  quitting_ = true;
  LogTray("BeginQuit -> ask Dart beforeQuit");
  // 先请 Dart 停内核、恢复系统代理；它做完会调 quitNow。
  NotifyDart("beforeQuit");
  SetTimer(GetHandle(), kQuitTimer, 5000, nullptr);
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Dart 侧的桌面通道：托盘提示（速率）、隐藏/显示窗口、关闭到托盘开关
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "mph/desktop",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "setTooltip") {
          const auto* text = std::get_if<std::string>(call.arguments());
          if (text != nullptr) {
            std::wstring wide(text->begin(), text->end());
            UpdateTooltip(wide);
          }
          result->Success();
        } else if (method == "setTrayState") {
          const auto* state = std::get_if<std::string>(call.arguments());
          if (state != nullptr) {
            SetTrayState(*state);
          }
          result->Success();
        } else if (method == "setTrayMode") {
          // 单端口 / 多实例：托盘菜单措辞跟着换，别在单口模式还写「启动全部端口」
          const auto* mode = std::get_if<std::string>(call.arguments());
          if (mode != nullptr) {
            tray_mode_ = *mode;
          }
          result->Success();
        } else if (method == "setCloseToTray") {
          const auto* flag = std::get_if<bool>(call.arguments());
          close_to_tray_ = flag != nullptr && *flag;
          result->Success();
        } else if (method == "setDarkMenu") {
          const auto* flag = std::get_if<bool>(call.arguments());
          app_dark_ = flag == nullptr || *flag;
          ApplyMenuTheme();
          result->Success();
        } else if (method == "hide") {
          ShowWindow(GetHandle(), SW_HIDE);
          result->Success();
        } else if (method == "show") {
          RestoreWindow();
          result->Success();
        } else if (method == "isTrayReady") {
          result->Success(flutter::EncodableValue(tray_added_));
        } else if (method == "hotkeys") {
          // 热键到底注册上了没有、实际用的是哪个组合：如实回报，不在界面写死
          auto u8 = [](const std::wstring& w) {
            if (w.empty()) return std::string();
            int n = WideCharToMultiByte(CP_UTF8, 0, w.c_str(),
                                        static_cast<int>(w.size()), nullptr, 0,
                                        nullptr, nullptr);
            std::string out(static_cast<size_t>(n), '\0');
            WideCharToMultiByte(CP_UTF8, 0, w.c_str(),
                                static_cast<int>(w.size()), out.data(), n,
                                nullptr, nullptr);
            return out;
          };
          std::string info = "start=";
          info += hk_start_ok_ ? "ok" : "fail";
          info += ";stop=";
          info += hk_stop_ok_ ? "ok" : "fail";
          info += ";show=";
          info += hk_show_ok_ ? "ok" : "fail";
          info += ";combo=";
          info += u8(hk_show_combo_);
          info += ";note=";
          info += u8(hk_note_);
          result->Success(flutter::EncodableValue(info));
        } else if (method == "quit") {
          // 旧调用点保留：统一走「先让 Dart 收尾再关」
          BeginQuit();
          result->Success();
        } else if (method == "quitNow") {
          // Dart 已经停完内核、恢复了系统代理：真关窗口，进程随之结束
          quitting_ = true;
          KillTimer(GetHandle(), kQuitTimer);
          RemoveTray();
          SetQuitOnClose(true);
          LogTray("quitNow -> DestroyWindow");
          ::DestroyWindow(GetHandle());
          result->Success();
        } else {
          result->NotImplemented();
        }
      });

  InitTray();
  // explorer 重启（或开机时任务栏未就绪）后会广播 TaskbarCreated，收到就重挂图标
  taskbar_created_message_ = RegisterWindowMessageW(L"TaskbarCreated");
  ApplyMenuTheme();
  RegisterHotKeys();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::RestoreWindow() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return;
  }
  // 用户 2026-12-28 01:48：窗口会「置顶」压住浏览器/豆包。这里三件事都改掉：
  // 1) 显式 HWND_NOTOPMOST，任何唤回路径都不许把窗口留在 topmost 组里；
  // 2) 不再用 SwitchToThisWindow 强抢前台，只调一次 SetForegroundWindow，
  //    系统允许才提上来（用户正在别处打字时不会被抢走焦点）；
  // 3) 不再 SetActiveWindow（它会硬把窗口拉成活动窗口，压住正在用的窗口）。
  // 顺序不能反：先 SHOW（隐藏态窗口是「不可见」，RESTORE 对不可见窗口无效），
  // 再 RESTORE（最小化态），最后提到普通 z 序顶层一次。
  ShowWindow(hwnd, SW_SHOW);
  if (IsIconic(hwnd)) {
    ShowWindow(hwnd, SW_RESTORE);
  }
  SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE);
  SetWindowPos(hwnd, HWND_TOP, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
  SetForegroundWindow(hwnd);
  // 隐藏期间 Flutter 会停帧，回来时把画面强制重画一遍，
  // 否则会出现「窗口回来了、里面一片黑/白」。
  ::InvalidateRect(hwnd, nullptr, TRUE);
  ::UpdateWindow(hwnd);
  if (flutter_controller_) {
    flutter_controller_->ForceRedraw();
  }
  LogTray("RestoreWindow ok");
}

void FlutterWindow::LogTray(const std::string& line) {
  wchar_t appdata[MAX_PATH] = {};
  if (FAILED(::SHGetFolderPathW(nullptr, CSIDL_APPDATA, nullptr, 0, appdata))) {
    return;
  }
  const std::wstring dir =
      std::wstring(appdata) + L"\\egress-nest\\data\\logs";
  ::CreateDirectoryW(dir.c_str(), nullptr);
  const std::wstring file = dir + L"\\tray.log";
  // 只在文件过大时截断，别无限长
  WIN32_FILE_ATTRIBUTE_DATA attr = {};
  if (::GetFileAttributesExW(file.c_str(), GetFileExInfoStandard, &attr) &&
      attr.nFileSizeLow > 512 * 1024) {
    ::DeleteFileW(file.c_str());
  }
  HANDLE f = ::CreateFileW(file.c_str(), FILE_APPEND_DATA, FILE_SHARE_READ,
                           nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (f == INVALID_HANDLE_VALUE) {
    return;
  }
  SYSTEMTIME st = {};
  ::GetLocalTime(&st);
  char stamp[64] = {};
  sprintf_s(stamp, sizeof(stamp), "[%02d:%02d:%02d.%03d] ", st.wHour, st.wMinute,
            st.wSecond, st.wMilliseconds);
  const std::string out = std::string(stamp) + line + "\r\n";
  DWORD wrote = 0;
  ::WriteFile(f, out.data(), static_cast<DWORD>(out.size()), &wrote, nullptr);
  ::CloseHandle(f);
}

void FlutterWindow::InitTray() {
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = GetHandle();
  data.uID = 1;
  data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = ApplyTrayIconHandle(false);
  if (data.hIcon == nullptr) {
    data.hIcon = LoadIcon(nullptr, IDI_APPLICATION);
  }
  wcscpy_s(data.szTip, L"EgressNest");
  // 16/32 位小图标一起给，explorer 在 DPI 切换时才能取到清晰的那张
  data.uFlags |= NIF_SHOWTIP;
  tray_added_ = Shell_NotifyIconW(NIM_ADD, &data) != FALSE;
  {
    char line[160] = {};
    sprintf_s(line, sizeof(line), "InitTray add=%d hwnd=%p", tray_added_ ? 1 : 0,
              static_cast<void*>(GetHandle()));
    LogTray(line);
  }
  if (tray_added_) {
    data.uVersion = NOTIFYICON_VERSION_4;
    const BOOL ver_ok = Shell_NotifyIconW(NIM_SETVERSION, &data);
    LogTray(std::string("InitTray setversion=") + (ver_ok ? "1" : "0"));
    KillTimer(GetHandle(), kTrayRetryTimer);
  } else {
    // 开机自启时任务栏可能还没准备好：失败就定时重试，直到图标真的挂上
    SetTimer(GetHandle(), kTrayRetryTimer, 1500, nullptr);
  }
}

HICON FlutterWindow::ApplyTrayIconHandle(bool modify) {
  const int cx = GetSystemMetrics(SM_CXSMICON);
  const int cy = GetSystemMetrics(SM_CYSMICON);
  if (tray_icon_cx_ != cx || tray_icon_cy_ != cy) {
    // 125%/150% 缩放会换小图标尺寸：旧图标按新尺寸重画，避免糊成一团
    for (auto& old : tray_icons_) {
      if (old != nullptr) {
        ::DestroyIcon(old);
        old = nullptr;
      }
    }
    if (tray_icon_dim_ != nullptr) {
      ::DestroyIcon(tray_icon_dim_);
      tray_icon_dim_ = nullptr;
    }
    tray_icon_cx_ = cx;
    tray_icon_cy_ = cy;
  }
  const int idx = StateIndex(tray_state_);
  if (tray_icons_[idx] == nullptr) {
    tray_icons_[idx] = MakeTrayIcon(tray_state_, cx, cy);
  }
  // 启动/自检中：黄色「呼吸」——同图同色，靠明暗交替，闪完自动停
  if (tray_state_ == "starting") {
    if (tray_icon_dim_ == nullptr) {
      tray_icon_dim_ = MakeTrayIcon(tray_state_, cx, cy, true);
    }
    SetTimer(GetHandle(), kTrayBlinkTimer, 420, nullptr);
  } else {
    KillTimer(GetHandle(), kTrayBlinkTimer);
    blink_dim_ = false;
  }
  HICON icon = (tray_state_ == "starting" && blink_dim_)
                   ? tray_icon_dim_
                   : tray_icons_[idx];
  if (icon == nullptr) icon = tray_icons_[idx];
  if (icon == nullptr || !modify || !tray_added_) {
    return icon;
  }
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = GetHandle();
  data.uID = 1;
  data.uFlags = NIF_ICON;
  data.hIcon = icon;
  Shell_NotifyIconW(NIM_MODIFY, &data);
  LogTray(std::string("tray state=") + tray_state_ + " icon=derived");
  return icon;
}

void FlutterWindow::SetTrayState(const std::string& state) {
  if (state == tray_state_) {
    return;
  }
  tray_state_ = state;
  ApplyTrayIcon();
}

void FlutterWindow::ApplyTrayIcon() {
  if (!tray_added_) {
    return;
  }
  ApplyTrayIconHandle(true);
}

void FlutterWindow::RemoveTray() {
  if (!tray_added_) {
    return;
  }
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = GetHandle();
  data.uID = 1;
  Shell_NotifyIconW(NIM_DELETE, &data);
  tray_added_ = false;
}

void FlutterWindow::UpdateTooltip(const std::wstring& text) {
  if (!tray_added_) {
    return;
  }
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = GetHandle();
  data.uID = 1;
  data.uFlags = NIF_TIP;
  wcsncpy_s(data.szTip, text.c_str(), _TRUNCATE);
  Shell_NotifyIconW(NIM_MODIFY, &data);
}

void FlutterWindow::ShowTrayMenu() {
  // Win11 的托盘在右键时会先后发 WM_RBUTTONUP 和 WM_CONTEXTMENU，
  // 两个都响应就会叠出两个菜单（第二个是在第一个的模态循环里递归弹的）。
  // 300ms 内只弹一次。
  const DWORD now = ::GetTickCount();
  if (last_menu_tick_ != 0 && now - last_menu_tick_ < 300) {
    return;
  }
  last_menu_tick_ = now;

  HMENU menu = CreatePopupMenu();
  if (menu == nullptr) {
    return;
  }
  AppendMenuW(menu, MF_STRING, kMenuShow, L"显示主窗口");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  // 单端口模式下「全部」只有那一个端口，措辞要老实写在菜单上
  if (tray_mode_ == "single") {
    AppendMenuW(menu, MF_STRING, kMenuStartAll, L"启动这个端口");
    AppendMenuW(menu, MF_STRING, kMenuStopAll, L"停止这个端口");
  } else {
    AppendMenuW(menu, MF_STRING, kMenuStartAll, L"启动全部端口");
    AppendMenuW(menu, MF_STRING, kMenuStopAll, L"停止全部端口");
  }
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMenuExit, L"退出");

  POINT point = {};
  GetCursorPos(&point);
  // 托盘菜单必须先抢前台，否则点别处菜单不消失；
  // 弹完还要给自己发一个 WM_NULL，这是 TrackPopupMenu 的经典配套，
  // 少了它菜单会在某些系统上直接不显示 / 一闪就没。
  SetForegroundWindow(GetHandle());
  {
    char line[128] = {};
    sprintf_s(line, sizeof(line), "ShowTrayMenu at (%ld,%ld)",
              static_cast<long>(point.x), static_cast<long>(point.y));
    LogTray(line);
  }
  TrackPopupMenu(menu, TPM_RIGHTBUTTON | TPM_BOTTOMALIGN, point.x, point.y, 0,
                 GetHandle(), nullptr);
  PostMessage(GetHandle(), WM_NULL, 0, 0);
  DestroyMenu(menu);
  LogTray("ShowTrayMenu closed");
}

void FlutterWindow::ApplyMenuTheme() {
  // uxtheme.dll 的两个未公开导出（Win10 1903+）：
  //   ordinal 135 = SetPreferredAppMode（0 默认 / 1 允许暗色 / 2 强制暗色 / 3 强制亮色）
  //   ordinal 136 = FlushMenuThemes（让改动能立即作用到已经缓存的菜单主题上）
  // 找不到就静默跳过，只是菜单继续跟随系统主题，不影响功能。
  static int applied = -1;
  const int want = app_dark_ ? 2 : 3;
  if (applied == want) {
    return;
  }
  HMODULE ux = ::GetModuleHandleW(L"uxtheme.dll");
  if (ux == nullptr) {
    ux = ::LoadLibraryW(L"uxtheme.dll");
  }
  if (ux == nullptr) {
    return;
  }
  using SetPreferredAppModeFn = int(WINAPI*)(int);
  using FlushMenuThemesFn = void(WINAPI*)();
  auto set_mode = reinterpret_cast<SetPreferredAppModeFn>(
      ::GetProcAddress(ux, MAKEINTRESOURCEA(135)));
  auto flush = reinterpret_cast<FlushMenuThemesFn>(
      ::GetProcAddress(ux, MAKEINTRESOURCEA(136)));
  if (set_mode == nullptr) {
    return;
  }
  set_mode(want);
  if (flush != nullptr) {
    flush();
  }
  applied = want;
  LogTray(std::string("ApplyMenuTheme dark=") + (app_dark_ ? "1" : "0"));
}

void FlutterWindow::RegisterHotKeys() {
  hk_start_ok_ =
      RegisterHotKey(GetHandle(), kHotkeyStartAll, MOD_CONTROL | MOD_ALT, 'S') !=
      FALSE;
  hk_stop_ok_ =
      RegisterHotKey(GetHandle(), kHotkeyStopAll, MOD_CONTROL | MOD_ALT, 'X') !=
      FALSE;
  hk_show_ok_ =
      RegisterHotKey(GetHandle(), kHotkeyShow, MOD_CONTROL | MOD_ALT, 'M') !=
      FALSE;
  if (hk_show_ok_) {
    return;
  }
  // Ctrl+Alt+M 在真机上被别的软件（截图/录屏/输入法）抢走时，app 静默失败，
  // 用户按了没反应还以为程序坏了：这里换备用组合，并把换用情况记下来给界面。
  if (RegisterHotKey(GetHandle(), kHotkeyShow, MOD_CONTROL | MOD_ALT | MOD_SHIFT,
                     'M') != FALSE) {
    hk_show_ok_ = true;
    hk_show_combo_ = L"Ctrl+Alt+Shift+M";
    hk_note_ = L"Ctrl+Alt+M 被其它程序占用，已改用 Ctrl+Alt+Shift+M";
  } else if (RegisterHotKey(GetHandle(), kHotkeyShow, MOD_CONTROL, VK_F12) !=
             FALSE) {
    hk_show_ok_ = true;
    hk_show_combo_ = L"Ctrl+F12";
    hk_note_ = L"Ctrl+Alt+M / Ctrl+Alt+Shift+M 都被占用，已改用 Ctrl+F12";
  } else {
    hk_note_ = L"三个组合都被占用；托盘图标单击、再次启动程序仍可唤回窗口";
  }
}

void FlutterWindow::NotifyDart(const std::string& action) {
  if (!channel_) {
    return;
  }
  channel_->InvokeMethod(
      "action", std::make_unique<flutter::EncodableValue>(action));
}

void FlutterWindow::OnDestroy() {
  RemoveTray();
  KillTimer(GetHandle(), kQuitTimer);
  KillTimer(GetHandle(), kTrayBlinkTimer);
  for (auto& icon : tray_icons_) {
    if (icon != nullptr) {
      ::DestroyIcon(icon);
      icon = nullptr;
    }
  }
  if (tray_icon_dim_ != nullptr) {
    ::DestroyIcon(tray_icon_dim_);
    tray_icon_dim_ = nullptr;
  }
  channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // 托盘重试定时器
  if (message == WM_TIMER && wparam == kTrayRetryTimer) {
    InitTray();
    return 0;
  }

  // 退出兜底：Dart 侧 5 秒没回 quitNow（卡死/通道断），直接关，不留半死进程
  if (message == WM_TIMER && wparam == kQuitTimer) {
    KillTimer(hwnd, kQuitTimer);
    LogTray("quit timer fired -> force DestroyWindow");
    RemoveTray();
    ::DestroyWindow(hwnd);
    return 0;
  }

  // 启动/自检中的呼吸帧：暗一档 → 标准 → 暗一档…
  if (message == WM_TIMER && wparam == kTrayBlinkTimer) {
    blink_dim_ = !blink_dim_;
    ApplyTrayIconHandle(true);
    return 0;
  }

  // 又启动了一次程序：第二实例在建窗口之前就被 main.cpp 拦下，
  // 这里只负责在自己线程里把窗口显示出来（跨进程调会被 UIPI 挡）。
  if (message == kRestoreMessage) {
    RestoreWindow();
    return 0;
  }

  // 安装包/外部工具请求「真退出」：走和托盘菜单同一条 BeginQuit 路，
  // 保证内核子进程一起停、图标移除、单实例锁由进程退出释放
  if (message == kQuitRequestMessage) {
    BeginQuit();
    return 0;
  }

  // explorer 重启：图标没了就重挂
  if (taskbar_created_message_ != 0 && message == taskbar_created_message_) {
    tray_added_ = false;
    InitTray();
    return 0;
  }

  // 托盘图标事件。
  // 注意：注册时用了 NOTIFYICON_VERSION_4，explorer 发的是 NIN_SELECT(WM_USER+0)
  // 和 WM_CONTEXTMENU，不再是旧版的 WM_LBUTTONUP / WM_RBUTTONUP。
  // 以前只判 DBLCLK/RBUTTONUP，所以在 Win11 上「单击没反应、右键不弹菜单」。
  if (message == kTrayMessage) {
    // 真机实测（Win11 的新托盘 SystemTray.NormalButton）：lParam 的高 16 位会带标志，
    // 单击拿到的是 0x10201 / 0x10202 / 0x10400，而不是干净的 0x201 / 0x202 / 0x400。
    // 按整值比较永远不命中，表现就是「点图标没反应、右键不弹菜单」，所以这里只取低 16 位。
    const UINT raw_event = static_cast<UINT>(static_cast<UINT_PTR>(lparam));
    const UINT event = raw_event & 0xFFFFu;
    {
      char line[192] = {};
      sprintf_s(line, sizeof(line),
                "kTrayMessage wparam=0x%llX raw=0x%X event=0x%X",
                static_cast<unsigned long long>(wparam), raw_event, event);
      LogTray(line);
    }
    // 左键：按下/抬起/双击、以及 v4 的 NIN_SELECT 都算「要打开界面」。
    // 只认 UP 是不行的——真机上有时候只来 DOWN（0x201），窗口就永远不回来。
    if (event == WM_LBUTTONDOWN || event == WM_LBUTTONUP ||
        event == NIN_SELECT || event == NIN_KEYSELECT ||
        event == WM_LBUTTONDBLCLK) {
      RestoreWindow();
    } else if (event == WM_RBUTTONDOWN || event == WM_RBUTTONUP ||
               event == WM_CONTEXTMENU) {
      // 右键同理：DOWN 也可能单独到达。ShowTrayMenu 内部有 300ms 防抖，
      // 不会因为 DOWN+UP+CONTEXTMENU 三个都来而叠菜单。
      ShowTrayMenu();
    }
    return 0;
  }

  // 托盘菜单命令
  if (message == WM_COMMAND) {
    switch (LOWORD(wparam)) {
      case kMenuShow:
        RestoreWindow();
        return 0;
      case kMenuStartAll:
        NotifyDart("startAll");
        return 0;
      case kMenuStopAll:
        NotifyDart("stopAll");
        return 0;
      case kMenuExit:
        BeginQuit();
        return 0;
      default:
        break;
    }
  }

  // 全局热键
  if (message == WM_HOTKEY) {
    switch (static_cast<int>(wparam)) {
      case kHotkeyStartAll:
        NotifyDart("startAll");
        return 0;
      case kHotkeyStopAll:
        NotifyDart("stopAll");
        return 0;
      case kHotkeyShow:
        RestoreWindow();
        return 0;
      default:
        break;
    }
  }

  // 关窗口：开了「最小化到托盘」就藏起来，否则照常退出；
  // 但用户明确点了「退出」（quitting_）时，任何情况下都真关。
  if (message == WM_CLOSE && close_to_tray_ && !quitting_) {
    ShowWindow(hwnd, SW_HIDE);
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
