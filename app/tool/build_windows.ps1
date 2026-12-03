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

# Per-app mode's TUN needs the Wintun driver next to the core (https://www.wintun.net, prebuilt
# binaries may be shipped with an app). The hash pins the exact download.
Write-Host "> Fetching Wintun..."
$WintunZip = Join-Path $AppDir "build\wintun-0.14.1.zip"
$WintunSha256 = "07c256185d6ee3652e09fa55c0b673e2624b565e02c4b9091c79ca7d2f24ef51"
if (-not (Test-Path $WintunZip)) {
    Invoke-WebRequest -UseBasicParsing -Uri "https://www.wintun.net/builds/wintun-0.14.1.zip" -OutFile $WintunZip
}
$Actual = (Get-FileHash -Algorithm SHA256 $WintunZip).Hash.ToLower()
if ($Actual -ne $WintunSha256) {
    Remove-Item -Force $WintunZip
    Write-Host "wintun-0.14.1.zip has SHA-256 $Actual, expected $WintunSha256." -ForegroundColor Red
    exit 1
}
$WintunDir = Join-Path $AppDir "build\wintun"
if (Test-Path $WintunDir) { Remove-Item -Recurse -Force $WintunDir }
Expand-Archive -Path $WintunZip -DestinationPath $WintunDir
$WintunArch = if ($Arch -eq "arm64") { "arm64" } else { "amd64" }
Copy-Item -Force (Join-Path $WintunDir "wintun\bin\$WintunArch\wintun.dll") (Join-Path $Core "wintun.dll")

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
foreach ($file in @("xray.exe", "wxray.exe", "wintun.dll", "geoip.dat", "geosite.dat", "LICENSE", "SOURCE.txt")) {
    $source = Join-Path $Core $file
    if (Test-Path $source) { Copy-Item -Force $source (Join-Path $Dest $file) }
}

Write-Host "Built: $Release (run noxray.exe there; copy the whole folder to install it)"
