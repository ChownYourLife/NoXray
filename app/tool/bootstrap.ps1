# One-time setup on Windows: generates the platform runners around lib/, then fetches packages
# and writes the app icons. Safe to run again; files that already exist are kept.
$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Write-Error "Flutter isn't installed. See https://docs.flutter.dev/get-started/install/windows"
}

Write-Host "> Generating platform folders..."
flutter create --org io.github.chownyourlife --project-name noxray --platforms=windows,android .

Write-Host "> Fetching packages..."
flutter pub get

Write-Host "> Writing app icons..."
dart run flutter_launcher_icons

Write-Host ""
Write-Host "Done. Build (needs Go for NoDelay's Xray core): powershell -ExecutionPolicy Bypass -File tool\build_windows.ps1"
Write-Host "While developing: tool\build_core.ps1 once, then flutter run -d windows"
