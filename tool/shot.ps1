# Shoot the CURRENT window of a running EgressNest process (no launching).
# Usage: pwsh -File tool\shot.ps1 -Out <png> [-Pid <pid>]
param(
    [string]$Out = '',
    [int]$Pid = 0,
    [string]$Title = 'EgressNest'
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($Out)) { $Out = 'shot.png' }
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class MPHShot {
  [DllImport("user32.dll")] public static extern IntPtr FindWindow(string c, string t);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
}
"@
$h = [MPHShot]::FindWindow('FLUTTER_RUNNER_WIN32_WINDOW', $Title)
if ($h -eq [IntPtr]::Zero) { throw "window not found: $Title" }
$r = New-Object MPHShot+RECT
[MPHShot]::GetWindowRect($h, [ref]$r) | Out-Null
$w = $r.Right - $r.Left
$hh = $r.Bottom - $r.Top
$bmp = New-Object System.Drawing.Bitmap($w, $hh)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$hdc = $g.GetHdc()
[MPHShot]::PrintWindow($h, $hdc, 2) | Out-Null
$g.ReleaseHdc($hdc)
$g.Dispose()
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()
"shot -> $Out ($w x $hh)"
