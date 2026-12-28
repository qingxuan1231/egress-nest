# 托盘三连验收：最小化 → 单击 / 双击 / 右键菜单「显示窗口」 → 窗口必须回来。
# 只操作本程序自己的窗口，不按进程名做任何击杀。
param([string]$Name = 'EgressNest')

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class TrayV {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowTextW(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint d, IntPtr e);
  public static IntPtr FindByTitle(string title) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((h,l) => {
      var sb = new StringBuilder(256); GetWindowTextW(h, sb, 256);
      if (sb.ToString() == title && IsWindowVisible(h)) { found = h; return false; }
      return true;
    }, IntPtr.Zero);
    return found;
  }
  public static void Click(int x, int y, string kind) {
    SetCursorPos(x, y);
    System.Threading.Thread.Sleep(200);
    if (kind == "left") { mouse_event(0x0002,0,0,0,IntPtr.Zero); mouse_event(0x0004,0,0,0,IntPtr.Zero); }
    else if (kind == "double") {
      mouse_event(0x0002,0,0,0,IntPtr.Zero); mouse_event(0x0004,0,0,0,IntPtr.Zero);
      System.Threading.Thread.Sleep(70);
      mouse_event(0x0002,0,0,0,IntPtr.Zero); mouse_event(0x0004,0,0,0,IntPtr.Zero);
    } else { mouse_event(0x0008,0,0,0,IntPtr.Zero); mouse_event(0x0010,0,0,0,IntPtr.Zero); }
  }
}
"@

$win = [TrayV]::FindByTitle($Name)
if ($win -eq [IntPtr]::Zero) { 'window not found'; exit 1 }

# 托盘图标坐标（UIA 取，按名字匹配）
$root = [System.Windows.Automation.AutomationElement]::RootElement
$tray = $root.FindFirst([System.Windows.Automation.TreeScope]::Children,
  (New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'Shell_TrayWnd')))
$nameCond = New-Object System.Windows.Automation.PropertyCondition(
  [System.Windows.Automation.AutomationElement]::NameProperty, $Name)
$el = $tray.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $nameCond)
if ($null -eq $el) { 'tray icon not found'; exit 2 }
$r = $el.Current.BoundingRectangle
$cx = [int]($r.X + $r.Width / 2); $cy = [int]($r.Y + $r.Height / 2)
"tray icon at $cx,$cy"

function Minimize { [void][TrayV]::ShowWindow($win, 6); Start-Sleep -Milliseconds 700 }
function State { "iconic=$([TrayV]::IsIconic($win)) visible=$([TrayV]::IsWindowVisible($win))" }

for ($round = 1; $round -le 3; $round++) {
    Minimize
    "round $round minimized -> $(State)"
    if ($round -eq 3) {
        [TrayV]::Click($cx, $cy, 'right')
        Start-Sleep -Milliseconds 1000
        # 右键菜单里点「显示窗口 / 显示主界面」
        $menu = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants,
          (New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
            [System.Windows.Automation.ControlType]::MenuItem)))
        $hit = $null
        if ($null -ne $menu) {
            foreach ($m in $menu.FindAll([System.Windows.Automation.TreeScope]::Element,
                     [System.Windows.Automation.Condition]::TrueCondition)) {
                if ($m.Current.Name -match '显示|Show') { $hit = $m; break }
            }
        }
        if ($null -eq $hit) {
            $all = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants,
              (New-Object System.Windows.Automation.PropertyCondition(
                [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
                [System.Windows.Automation.ControlType]::MenuItem)))
            foreach ($m in $all) { if ($m.Current.Name -match '显示窗口|显示主界面') { $hit = $m; break } }
        }
        if ($null -eq $hit) {
            "round ${round}: right-click menu item not found"
        } else {
            $p = $hit.GetClickablePoint()
            [TrayV]::Click([int]$p.X, [int]$p.Y, 'left')
            Start-Sleep -Milliseconds 900
            "round $round right-click -> 点了「$($hit.Current.Name)」 -> $(State)"
        }
    } else {
        $kind = if ($round -eq 1) { 'left' } else { 'double' }
        [TrayV]::Click($cx, $cy, $kind)
        Start-Sleep -Milliseconds 900
        "round $round $kind-click -> $(State)"
    }
    Start-Sleep -Milliseconds 400
}
