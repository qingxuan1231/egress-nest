#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // 通知栏图标 + 全局热键（都走这个窗口的消息循环，不额外起线程）
  void InitTray();
  void RemoveTray();
  void UpdateTooltip(const std::wstring& text);
  // 托盘图标按状态换色：stopped/single/multi/takeover/starting/error
  void SetTrayState(const std::string& state);
  void ApplyTrayIcon();
  void ShowTrayMenu();
  // 让系统菜单（托盘右键）跟随应用深浅色
  void ApplyMenuTheme();
  void RegisterHotKeys();
  void NotifyDart(const std::string& action);
  // 真退出：先请 Dart 停内核/恢复系统代理，回不来就超时硬退。
  // 以前「退出」走 WM_CLOSE，被 close_to_tray_ 拦成隐藏 —— 进程还在、
  // 图标却删了，再点图标等于没进程可唤，用户看到的就是「退出没退出」。
  void BeginQuit();
  // 从原图标本体派生托盘图标（只变色/描边/角标，不另生成图案）
  HICON MakeTrayIcon(const std::string& state, int cx, int cy, bool dim = false);
  // 取（按需现画）当前状态的图标；modify=true 时顺便 NIM_MODIFY 换上去
  HICON ApplyTrayIconHandle(bool modify);

  // 把窗口真正带回前台：SW_SHOW 只处理「隐藏」，最小化过还得 SW_RESTORE，
  // 且必须先抢前台，否则只会任务栏闪一下。托盘菜单、热键、重复启动唤起都走这里。
  void RestoreWindow();

  // 托盘疑难杂症的现场记录：图标有没有挂上、explorer 到底发了哪个事件、
  // 菜单有没有弹。写到 data/logs/tray.log，真机复测后能直接看是谁没动。
  void LogTray(const std::string& line);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  bool tray_added_ = false;
  bool close_to_tray_ = false;
  // 用户点了「退出」：后续 WM_CLOSE 一律真关，不再被 close_to_tray_ 藏起来
  bool quitting_ = false;
  // 每个状态一份按当前 DPI 现画的图标，状态/DPI 变了才重画
  HICON tray_icons_[6] = {nullptr, nullptr, nullptr, nullptr, nullptr, nullptr};
  // 启动/自检中：黄色「呼吸」用的暗一档版本（本体变色，不叠加、不换图）
  HICON tray_icon_dim_ = nullptr;
  bool blink_dim_ = false;
  int tray_icon_cx_ = 0;
  int tray_icon_cy_ = 0;
  UINT taskbar_created_message_ = 0;

  // 当前托盘状态（停/单/多/接管/启动中/异常），图标颜色跟着它走
  std::string tray_state_ = "stopped";
  // 当前运行模式（single / multi）：托盘菜单措辞按它切换
  std::string tray_mode_ = "multi";

  // 应用当前是不是深色（Dart 侧同步过来），决定托盘菜单用暗色还是亮色，
  // 也用于「右键同时收到 RBUTTONUP 和 CONTEXTMENU 时不要弹两次」的防抖。
  bool app_dark_ = true;
  DWORD last_menu_tick_ = 0;

  // 全局热键的真实注册结果：Ctrl+Alt+M 常被截图/录屏工具占走，
  // 注册失败要能换备用组合，并把「到底哪个组合生效」如实报给界面。
  bool hk_start_ok_ = false;
  bool hk_stop_ok_ = false;
  bool hk_show_ok_ = false;
  std::wstring hk_show_combo_ = L"Ctrl+Alt+M";
  std::wstring hk_note_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
