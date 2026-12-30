# Stamp build info before build.
# Usage: pwsh -File tool\stamp_build.ps1
# Writes lib/build_info.dart with pubspec version + current local time.
param(
    [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot),
    # 可选版本后缀（如 0.5.70 的修订版 => -Suffix B，写出 0.5.70B）
    [string]$Suffix = ''
)

$ErrorActionPreference = 'Stop'
$yamlPath = Join-Path $ProjectRoot 'pubspec.yaml'
$yaml = Get-Content -LiteralPath $yamlPath -Raw
$m = [regex]::Match($yaml, '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)(?:\+([0-9]+))?')
if (-not $m.Success) { throw 'cannot read version from pubspec.yaml' }
$ver = $m.Groups[1].Value
$build = $m.Groups[2].Value
$stamp = (Get-Date).ToString('yyyy-MM-dd HH:mm')

$lines = @(
    '/// Build info stamped by tool/stamp_build.ps1 right before flutter build.',
    '///',
    '/// Why a generated file: the About page used to read the exe mtime, but the',
    '/// exe is not relinked when only Dart code changes (code lives in data/app.so),',
    '/// so the shown build time was older than the code actually running.',
    'library;',
    '',
    "const String kBuildVersion = '$ver$Suffix';",
    '',
    '/// Local build timestamp, empty when the source tree was never stamped.',
    "const String kBuildTime = '$stamp';",
    '',
    "const String kBuildNumber = '$build';",
    ''
)

$outPath = Join-Path $ProjectRoot 'lib\build_info.dart'
Set-Content -LiteralPath $outPath -Value $lines -Encoding utf8
Write-Output "build_info.dart -> v$ver$Suffix+$build @ $stamp"
