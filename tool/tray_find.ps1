# 在任务栏通知区域里按名字找本程序的托盘图标（只读，不杀进程）。
param([string]$Name = 'EgressNest', [int]$TimeoutSec = 25)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

$root = [System.Windows.Automation.AutomationElement]::RootElement
$cls = New-Object System.Windows.Automation.PropertyCondition(
  [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'Shell_TrayWnd')
$tray = $root.FindFirst([System.Windows.Automation.TreeScope]::Children, $cls)
if ($null -eq $tray) { 'no shell tray'; exit 1 }

# 托盘图标可能被折叠进「隐藏的图标」浮出层：两处都找
$nameCond = New-Object System.Windows.Automation.PropertyCondition(
  [System.Windows.Automation.AutomationElement]::NameProperty, $Name)
$scope = [System.Windows.Automation.TreeScope]::Descendants
$el = $tray.FindFirst($scope, $nameCond)
if ($null -eq $el) {
  # 打开折叠浮层再找
  $btn = $tray.FindFirst($scope, (New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::NameProperty, 'Notification Chevron')))
  if ($null -ne $btn) {
    $p = $btn.GetClickablePoint()
    Add-Type @"
using System;
using System.Runtime.InteropServices;
public class MPHTrayClick {
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint d, IntPtr e);
  public static void Left(int x, int y) {
    SetCursorPos(x, y);
    System.Threading.Thread.Sleep(220);
    mouse_event(0x0002, 0, 0, 0, IntPtr.Zero);
    mouse_event(0x0004, 0, 0, 0, IntPtr.Zero);
  }
}
"@
    [MPHTrayClick]::Left([int]$p.X, [int]$p.Y)
    Start-Sleep -Milliseconds 900
    $fly = $root.FindFirst($scope, (New-Object System.Windows.Automation.PropertyCondition(
      [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'TopLevelWindowForOverflowXamlIsland')))
    if ($null -ne $fly) { $el = $fly.FindFirst($scope, $nameCond) }
  }
}
if ($null -eq $el) { 'icon not found'; exit 2 }
$r = $el.Current.BoundingRectangle
"found rect=$([int]$r.X),$([int]$r.Y) $([int]$r.Width)x$([int]$r.Height) offscreen=$($el.Current.IsOffscreen)"
