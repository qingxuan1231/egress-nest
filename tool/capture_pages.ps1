# Capture one screenshot per page from the installed build.
# Usage: pwsh -File tool\capture_pages.ps1 [-Exe <path>] [-OutDir <dir>] [-Width 1600] [-Height 1000]
param(
    [string]$Exe = (Join-Path $env:LOCALAPPDATA 'Programs\EgressNest\egress_nest.exe'),
    [string]$OutDir = '',
    [int]$Width = 1600,
    [int]$Height = 1000,
    [string[]]$Pages = @('overview', 'traffic', 'speed', 'subs', 'routing', 'connections', 'settings', 'about')
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($OutDir)) {
    $OutDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'docs\screenshots'
}
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class MPHCap {
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  public static IntPtr FindByPid(uint pid) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((h, l) => {
      uint p; GetWindowThreadProcessId(h, out p);
      if (p == pid && IsWindowVisible(h)) { found = h; return false; }
      return true;
    }, IntPtr.Zero);
    return found;
  }
}
"@

foreach ($page in $Pages) {
    $env:MPH_START_PAGE = $page
    $proc = Start-Process -FilePath $Exe -PassThru
    Start-Sleep -Seconds 6
    $hwnd = [MPHCap]::FindByPid([uint32]$proc.Id)
    if ($hwnd -eq [IntPtr]::Zero) {
        Write-Output "$page : NO WINDOW (pid $($proc.Id))"
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        continue
    }
    # 0x0040 = SWP_SHOWWINDOW, 0x0004 = SWP_NOZORDER
    [void][MPHCap]::SetWindowPos($hwnd, [IntPtr]::Zero, 40, 40, $Width, $Height, 0x0044)
    [void][MPHCap]::ShowWindow($hwnd, 9)
    [void][MPHCap]::SetForegroundWindow($hwnd)
    Start-Sleep -Milliseconds 1500
    $rect = New-Object MPHCap+RECT
    [void][MPHCap]::GetWindowRect($hwnd, [ref]$rect)
    $w = $rect.Right - $rect.Left
    $h = $rect.Bottom - $rect.Top
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    # PrintWindow(PW_RENDERFULLCONTENT) 直接让窗口把自己画进 DC：
    # 不要求窗口在最前面，桌面其它程序挡着也不会拍到别人的界面。
    $hdc = $g.GetHdc()
    $ok = [MPHCap]::PrintWindow($hwnd, $hdc, 2)
    $g.ReleaseHdc($hdc)
    if (-not $ok) {
        $g.CopyFromScreen($rect.Left, $rect.Top, 0, 0, $bmp.Size)
    }
    $out = Join-Path $OutDir ("page-{0}.png" -f $page)
    $bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 800
    Write-Output "$page -> $out (${w}x${h})"
}
Remove-Item Env:\MPH_START_PAGE -ErrorAction SilentlyContinue
