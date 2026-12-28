# Drive the running EgressNest window: move/resize, click at image coords, shoot.
# Usage:
#   pwsh -File tool\gui.ps1 -Place 0,0,1600,1000
#   pwsh -File tool\gui.ps1 -Click 278,57
#   pwsh -File tool\gui.ps1 -Shot docs\screenshots\live-1.png
param(
    [string]$Place = '',
    [string]$Click = '',
    [string]$Shot = '',
    [int]$Wait = 700,
    [string]$Title = 'EgressNest'
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class MPHGui {
  [DllImport("user32.dll")] public static extern IntPtr FindWindow(string c, string t);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint d, IntPtr e);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
}
"@
$h = [MPHGui]::FindWindow('FLUTTER_RUNNER_WIN32_WINDOW', $Title)
if ($h -eq [IntPtr]::Zero) { throw "window not found: $Title" }

if ($Place -ne '') {
    $a = $Place.Split(',') | ForEach-Object { [int]$_ }
    # SWP_NOZORDER(4)
    [MPHGui]::SetWindowPos($h, [IntPtr]::Zero, $a[0], $a[1], $a[2], $a[3], 4) | Out-Null
    Start-Sleep -Milliseconds 400
}

if ($Click -ne '') {
    $r = New-Object MPHGui+RECT
    [MPHGui]::GetWindowRect($h, [ref]$r) | Out-Null
    $c = $Click.Split(',') | ForEach-Object { [int]$_ }
    $x = $r.Left + $c[0]
    $y = $r.Top + $c[1]
    [MPHGui]::ShowWindow($h, 9) | Out-Null   # SW_RESTORE
    [MPHGui]::SetForegroundWindow($h) | Out-Null
    Start-Sleep -Milliseconds 200
    [MPHGui]::SetCursorPos($x, $y) | Out-Null
    Start-Sleep -Milliseconds 120
    [MPHGui]::mouse_event(0x0002, 0, 0, 0, [IntPtr]::Zero)   # LEFTDOWN
    Start-Sleep -Milliseconds 60
    [MPHGui]::mouse_event(0x0004, 0, 0, 0, [IntPtr]::Zero)   # LEFTUP
    Start-Sleep -Milliseconds $Wait
    "clicked ($x,$y)"
}

if ($Shot -ne '') {
    $r = New-Object MPHGui+RECT
    [MPHGui]::GetWindowRect($h, [ref]$r) | Out-Null
    $w = $r.Right - $r.Left
    $hh = $r.Bottom - $r.Top
    $bmp = New-Object System.Drawing.Bitmap($w, $hh)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $hdc = $g.GetHdc()
    [MPHGui]::PrintWindow($h, $hdc, 2) | Out-Null
    $g.ReleaseHdc($hdc)
    $g.Dispose()
    $bmp.Save($Shot, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    "shot -> $Shot ($w x $hh)"
}
