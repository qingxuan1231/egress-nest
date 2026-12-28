#requires -Version 5.1
<#
EgressNest 安装注册表检查 / 清理（给已经被 0.5.7 及更早版本污染过的机器用）

背景：0.5.7 及更早的安装器把「已装在同名 EgressNest 目录（可能是你自己选的路径）」误判成
「改名前的旧版本」，于是把安装位置强制改成 %LOCALAPPDATA%\Programs\EgressNest，并删掉原目录。
结果在别的机器上可能留下：
  - HKCU\Software\EgressNest\InstallDir 指向一个已经不存在的目录；
  - 卸载项里的 UninstallString / InstallLocation / DisplayIcon 指向不存在的文件；
  - Run 自启值指向不存在的 exe；
  - 改名前的旧名键值（Software\MihomoPortHub 等）与旧快捷方式残留；
  - 同时存在两套真实安装目录（默认用户目录 + 你原来选的目录）。

本脚本只做「检查 + 清理注册表/快捷方式」，不删任何程序目录、不碰 %APPDATA% 里的订阅与配置。
默认只报告，加 -Fix 才真正修改。

用法（Windows PowerShell 5.1 或 PowerShell 7 均可）：
  powershell -ExecutionPolicy Bypass -File .\repair-install-registry.ps1        # 只检查
  powershell -ExecutionPolicy Bypass -File .\repair-install-registry.ps1 -Fix   # 实际清理
#>
param(
  [switch]$Fix
)

$ErrorActionPreference = 'Stop'

$APP        = 'EgressNest'
$EXE        = 'egress_nest.exe'
$UNINST     = 'uninstall.exe'
$OLD_APP    = 'Mihomo Port Hub'
$OLD_EXE    = 'mihomo_port_hub.exe'
$REG_INST   = 'HKCU:\Software\EgressNest'
$REG_UNINST = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\EgressNest'
$OLD_REG_INST   = 'HKCU:\Software\MihomoPortHub'
$OLD_REG_UNINST = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\MihomoPortHub'
$RUN_KEY    = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$DEFAULT_DIR = Join-Path $env:LOCALAPPDATA 'Programs\EgressNest'

$changed = 0
function Say([string]$color, [string]$text) {
  Write-Host $text -ForegroundColor $color
}
function Plan([string]$what, [string]$detail) {
  if ($Fix) { Say Yellow "[清理] $what`n        $detail"; $script:changed++ }
  else      { Say Cyan   "[将清理] $what`n          $detail" }
}
function Info([string]$text) { Say Gray "  · $text" }
function Alive([string]$dir) {
  return ([bool]$dir) -and (Test-Path -LiteralPath (Join-Path $dir $EXE))
}

Say White "EgressNest 安装注册表检查（$(if($Fix){'清理模式'}else{'只检查，不改任何东西'})）"
Say White "------------------------------------------------------------"

# 1) 收集候选安装目录
$cands = New-Object System.Collections.Generic.List[string]
function AddCand([string]$d) {
  if ([string]::IsNullOrWhiteSpace($d)) { return }
  $d = $d.TrimEnd('\')
  if (-not $cands.Contains($d)) { $cands.Add($d) }
}
$regDir = $null
if (Test-Path -LiteralPath $REG_INST) {
  $regDir = (Get-ItemProperty -LiteralPath $REG_INST -Name InstallDir -ErrorAction SilentlyContinue).InstallDir
}
if (Test-Path -LiteralPath $REG_UNINST) {
  $u = Get-ItemProperty -LiteralPath $REG_UNINST -ErrorAction SilentlyContinue
  if ($u.InstallLocation) { AddCand $u.InstallLocation }
}
AddCand $regDir
AddCand $DEFAULT_DIR
if ($env:ProgramFiles)    { AddCand (Join-Path $env:ProgramFiles 'EgressNest') }
if (${env:ProgramFiles(x86)}) { AddCand (Join-Path ${env:ProgramFiles(x86)} 'EgressNest') }

$alive = @($cands | Where-Object { Alive $_ })
$stale = @($cands | Where-Object { -not (Alive $_) })

Say White "[1] 找到的安装目录"
foreach ($c in $cands) {
  if (Alive $c) { Info "存在且可用：$c" } else { Info "不存在/没有 $EXE：$c" }
}
if ($alive.Count -gt 1) {
  Say Yellow "  ! 同时有两套可用安装，请手动保留一套并删掉另一套（脚本不动程序目录）："
  $alive | ForEach-Object { Say Yellow "      $_" }
}
if ($alive.Count -eq 0) {
  Say Red "  ! 这台机器上没找到任何可用的 $EXE；下面的清理只针对注册表残留。"
}
$live = if ($alive.Count -ge 1) { $alive[0] } else { $null }

# 2) HKCU\Software\EgressNest\InstallDir
Say White "[2] 安装位置记录 HKCU\Software\EgressNest\InstallDir"
if (-not $regDir) {
  if (Test-Path -LiteralPath $REG_INST) { Info "键存在但没有 InstallDir 值，跳过" }
  else { Info "没有这个键，说明没装过新版（或已被卸载）" }
} elseif (Alive $regDir) {
  Info "指向可用的安装目录，正常：$regDir"
} elseif ($live) {
  Plan "把 InstallDir 指向真正可用的安装：$live" "原值 $regDir 里的 $EXE 已不存在"
  if ($Fix) { Set-ItemProperty -LiteralPath $REG_INST -Name InstallDir -Value $live }
} else {
  Plan "删除 InstallDir 值（指向的目录已不存在）" "原值 $regDir"
  if ($Fix) { Remove-ItemProperty -LiteralPath $REG_INST -Name InstallDir -ErrorAction SilentlyContinue }
}

# 3) 卸载项
Say White "[3] 卸载项 HKCU\...\Uninstall\EgressNest"
if (-not (Test-Path -LiteralPath $REG_UNINST)) {
  Info "没有卸载项"
} else {
  $u = Get-ItemProperty -LiteralPath $REG_UNINST -ErrorAction SilentlyContinue
  $un = $u.UninstallString
  $unPath = $null
  if ($un) { $unPath = ($un -replace '^"','' -replace '"\s*$','') }
  $unOk = $unPath -and (Test-Path -LiteralPath $unPath)
  if ($unOk) {
    Info "卸载程序存在：$unPath"
  } elseif ($live) {
    Plan "修正卸载项指向真正可用的安装：$live" "原 UninstallString：$un"
    if ($Fix) {
      Set-ItemProperty -LiteralPath $REG_UNINST -Name UninstallString -Value ('"' + (Join-Path $live $UNINST) + '"')
      Set-ItemProperty -LiteralPath $REG_UNINST -Name InstallLocation -Value $live
      Set-ItemProperty -LiteralPath $REG_UNINST -Name DisplayIcon     -Value (Join-Path $live $EXE)
    }
  } else {
    Plan "删除整个卸载项（卸载程序已不存在）" "原 UninstallString：$un"
    if ($Fix) { Remove-Item -LiteralPath $REG_UNINST -Recurse -Force }
  }
}

# 4) 自启值
Say White "[4] 开机自启 HKCU\...\Run"
$runVal = (Get-ItemProperty -LiteralPath $RUN_KEY -Name $APP -ErrorAction SilentlyContinue).$APP
if (-not $runVal) {
  Info "没有 $APP 自启值"
} else {
  $runPath = ($runVal -replace '^\s*"','' -replace '".*$','' -replace '\s+--.*$','')
  if (Test-Path -LiteralPath $runPath) {
    Info "自启指向存在：$runPath"
  } elseif ($live) {
    Plan "改指真正可用的 exe：$live\$EXE" "原值 $runVal"
    if ($Fix) { Set-ItemProperty -LiteralPath $RUN_KEY -Name $APP -Value ('"' + (Join-Path $live $EXE) + '" --silent') }
  } else {
    Plan "删除自启值（目标 exe 已不存在）" "原值 $runVal"
    if ($Fix) { Remove-ItemProperty -LiteralPath $RUN_KEY -Name $APP -ErrorAction SilentlyContinue }
  }
}
$oldRun = (Get-ItemProperty -LiteralPath $RUN_KEY -Name 'MihomoPortHub' -ErrorAction SilentlyContinue).MihomoPortHub
if ($oldRun) {
  Plan "删除改名前的自启值 MihomoPortHub" "原值 $oldRun"
  if ($Fix) { Remove-ItemProperty -LiteralPath $RUN_KEY -Name 'MihomoPortHub' -ErrorAction SilentlyContinue }
}

# 5) 改名前的旧名键
Say White "[5] 改名前的旧名注册表"
foreach ($k in @($OLD_REG_INST, $OLD_REG_UNINST)) {
  if (Test-Path -LiteralPath $k) {
    $v = (Get-ItemProperty -LiteralPath $k -ErrorAction SilentlyContinue).InstallDir
    Plan "删除旧名键 $k" "内容：$v（旧名程序早已不再使用）"
    if ($Fix) { Remove-Item -LiteralPath $k -Recurse -Force }
  } else {
    Info "没有 $k"
  }
}

# 6) 旧快捷方式（指向不存在的旧 exe 才删）
Say White "[6] 改名前的快捷方式"
$targets = @()
if ($env:USERPROFILE) {
  $targets += (Join-Path $env:USERPROFILE 'Desktop')
  $targets += (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs')
}
$foundOldLnk = $false
foreach ($t in $targets) {
  if (-not (Test-Path -LiteralPath $t)) { continue }
  Get-ChildItem -LiteralPath $t -Filter '*Mihomo Port Hub*' -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
    $foundOldLnk = $true
    Plan "删除旧快捷方式" $_.FullName
    if ($Fix) { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
  }
}
if (-not $foundOldLnk) { Info "没有旧名快捷方式" }

# 7) 收尾
Say White "------------------------------------------------------------"
if ($Fix) {
  Say Green "完成：执行了 $changed 处清理。"
  Say Gray  "程序目录与 %APPDATA%\egress-nest 下的数据未做任何改动。"
  if ($alive.Count -gt 1) { Say Yellow "记得手动删掉多余的那套程序目录（见上面 [1]）。" }
} else {
  Say Cyan "以上只是检查结果，没有修改注册表。确认没问题后加 -Fix 再跑一次："
  Say White "  powershell -ExecutionPolicy Bypass -File .\repair-install-registry.ps1 -Fix"
}
