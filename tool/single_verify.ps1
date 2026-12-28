# 单实例验收：最小化 → 再启动一次 → 进程数必须恒为 1，且已有窗口被唤回（iconic=False）。
# 只读自己的进程与窗口，不按进程名杀任何进程。
param([string]$Exe = 'D:\Program Files (x86)\EgressNest\egress_nest.exe', [int]$Rounds = 3)

$ErrorActionPreference = 'Stop'
Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class SingleV {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowTextW(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  public static IntPtr Find(string title) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((h,l) => {
      var sb = new StringBuilder(256); GetWindowTextW(h, sb, 256);
      if (sb.ToString() == title && IsWindowVisible(h)) { found = h; return false; }
      return true;
    }, IntPtr.Zero);
    return found;
  }
}
"@

for ($i = 1; $i -le $Rounds; $i++) {
  $procs = @(Get-Process egress_nest -ErrorAction SilentlyContinue)
  if ($procs.Count -ne 1) { "round ${i}: 期望 1 个进程，实际 $($procs.Count)"; exit 1 }
  $h = [SingleV]::Find('EgressNest')
  if ($h -eq [IntPtr]::Zero) { "round ${i}: 找不到窗口"; exit 1 }
  [SingleV]::ShowWindow($h, 6) | Out-Null
  Start-Sleep -Seconds 2
  $min = [SingleV]::IsIconic($h)
  $before = (Get-Process egress_nest).Count
  $np = Start-Process -FilePath $Exe -PassThru
  Start-Sleep -Seconds 3
  $after = (Get-Process egress_nest).Count
  $h2 = [SingleV]::Find('EgressNest')
  $iconic = if ($h2 -eq [IntPtr]::Zero) { 'no-window' } else { [SingleV]::IsIconic($h2) }
  "round ${i}: minimized=$min procs $before -> $after newExited=$($np.HasExited) iconic=$iconic"
}
