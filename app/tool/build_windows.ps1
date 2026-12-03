# Builds NoXray for Windows with NoDelay's Xray core next to noxray.exe (Release\core\).
# Usage: powershell -ExecutionPolicy Bypass -File tool\build_windows.ps1 [-Arch x64|arm64]
# Needs Flutter (with Visual Studio's C++ workload), Git and Go: the core is compiled from source,
# see tool\build_core.ps1 and tool\xray_core.env.
param([ValidateSet("", "x64", "arm64")] [string]$Arch = "")
$ErrorActionPreference = "Stop"
$AppDir = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path

if (-not (Test-Path (Join-Path $AppDir "windows"))) {
    Write-Host "Run tool\bootstrap.ps1 first." -ForegroundColor Red
    exit 1
}
if (-not $Arch) { $Arch = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" } }

Write-Host "> Building NoDelay's Xray core..."
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "build_core.ps1") -Arch $Arch
if ($LASTEXITCODE -ne 0) { exit 1 }
$Core = Join-Path $AppDir "build\core\windows-$Arch"

Write-Host "> Building the Flutter app..."
Set-Location $AppDir
& flutter build windows --release
if ($LASTEXITCODE -ne 0) { exit 1 }
$Release = Join-Path $AppDir "build\windows\$Arch\runner\Release"
if (-not (Test-Path $Release)) { Write-Host "Flutter's output isn't in $Release." -ForegroundColor Red; exit 1 }

Write-Host "> Adding the core..."
$Dest = Join-Path $Release "core"
if (Test-Path $Dest) { Remove-Item -Recurse -Force $Dest }
New-Item -ItemType Directory -Force -Path $Dest | Out-Null
foreach ($file in @("xray.exe", "wxray.exe", "geoip.dat", "geosite.dat", "LICENSE", "SOURCE.txt")) {
    $source = Join-Path $Core $file
    if (Test-Path $source) { Copy-Item -Force $source (Join-Path $Dest $file) }
}

Write-Host "Built: $Release (run noxray.exe there; copy the whole folder to install it)"
