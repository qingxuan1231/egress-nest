# 找托盘图标并模拟单击 / 双击 / 右键，用来验收「托盘能把窗口叫回来」。
# 用法：
#   pwsh -File tool\tray.ps1 -Action list
#   pwsh -File tool\tray.ps1 -Action left|double|right -Index 0
# 说明：只按本进程自己的窗口判断，不按进程名杀任何东西。
param(
    [string]$Action = 'list',
    [int]$Index = 0,
    [string]$Title = 'EgressNest'
)

$ErrorActionPreference = 'Stop'
Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class MPHTray {
  [DllImport("user32.dll", CharSet = CharSet.Auto)] public static extern IntPtr FindWindow(string c, string t);
  [DllImport("user32.dll", CharSet = CharSet.Auto)] public static extern IntPtr FindWindowEx(IntPtr p, IntPtr c, string cls, string t);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint d, IntPtr e);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  public static IntPtr Toolbar() {
    IntPtr tray = FindWindow("Shell_TrayWnd", null);
    IntPtr notify = FindWindowEx(tray, IntPtr.Zero, "TrayNotifyWnd", null);
    return FindWindowEx(notify, IntPtr.Zero, "ToolbarWindow32", null);
  }
  // 取托盘工具条里第 i 个按钮的屏幕坐标（每项宽 24、高 22，按行优先排列）
  public static int[] IconPoint(int index, out int count) {
    IntPtr tb = Toolbar();
    var r = new RECT();
    GetWindowRect(tb, out r);
    // TB_BUTTONCOUNT = 0x0418
    count = (int)SendMessage(tb, 0x0418, IntPtr.Zero, IntPtr.Zero);
    int perRow = Math.Max(1, (r.Right - r.Left) / 24);
    int col = index % perRow;
    int row = index / perRow;
    return new int[] { r.Left + col * 24 + 12, r.Top + row * 22 + 11 };
  }
}
"@

$win = [MPHTray]::FindWindow($null, $Title)
if ($win -eq [IntPtr]::Zero) { 'window not found'; exit 1 }

switch ($Action) {
    'list' {
        $count = 0
        $pt = [MPHTray]::IconPoint(0, [ref]$count)
        "tray buttons: $count"
        "window minimized: $([MPHTray]::IsIconic($win))"
    }
    'minimize' {
        [void][MPHTray]::ShowWindow($win, 6)
        Start-Sleep -Milliseconds 600
        "minimized, iconic=$([MPHTray]::IsIconic($win))"
    }
    { $_ -in 'left', 'double', 'right' } {
        $count = 0
        $pt = [MPHTray]::IconPoint($Index, [ref]$count)
        "click $Action at $($pt[0]),$($pt[1]) (buttons=$count)"
        [void][MPHTray]::SetCursorPos($pt[0], $pt[1])
        Start-Sleep -Milliseconds 200
        if ($Action -eq 'left') {
            [MPHTray]::mouse_event(0x0002, 0, 0, 0, [IntPtr]::Zero)
            [MPHTray]::mouse_event(0x0004, 0, 0, 0, [IntPtr]::Zero)
        } elseif ($Action -eq 'double') {
            [MPHTray]::mouse_event(0x0002, 0, 0, 0, [IntPtr]::Zero)
            [MPHTray]::mouse_event(0x0004, 0, 0, 0, [IntPtr]::Zero)
            Start-Sleep -Milliseconds 80
            [MPHTray]::mouse_event(0x0002, 0, 0, 0, [IntPtr]::Zero)
            [MPHTray]::mouse_event(0x0004, 0, 0, 0, [IntPtr]::Zero)
        } else {
            [MPHTray]::mouse_event(0x0008, 0, 0, 0, [IntPtr]::Zero)
            [MPHTray]::mouse_event(0x0010, 0, 0, 0, [IntPtr]::Zero)
        }
        Start-Sleep -Milliseconds 900
        "after: iconic=$([MPHTray]::IsIconic($win)) visible=$([MPHTray]::IsWindowVisible($win))"
    }
}
