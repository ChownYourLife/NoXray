# Builds NoDelay's Xray core for Windows from source: the fork and commit pinned in
# tool\xray_core.env, compiled the same way as on the NoDelay servers, plus NoXray's own Tailscale
# outbound (core\). NoXray ships only this core.
#
# Usage: powershell -ExecutionPolicy Bypass -File tool\build_core.ps1 [-Arch x64|arm64] [-Force]
#   -Arch   default: this computer's
#   -Force  rebuild even when the output already matches the pinned commit, and download the geo
#           files again
#
# Output: build\core\windows-<arch>\ with xray.exe, wxray.exe (no console window), geoip.dat,
# geosite.dat, LICENSE and SOURCE.txt. tool\build_windows.ps1 puts it next to noxray.exe;
# `flutter run` finds it there by itself.
#
# Environment: XRAY_SRC (build a local checkout as it is), XRAY_REPO / XRAY_COMMIT (override
# tool\xray_core.env), GOTOOLCHAIN, GOPROXY.
param(
    [ValidateSet("", "x64", "arm64")] [string]$Arch = "",
    [switch]$Force
)
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
$AppDir = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path

function Fail([string]$Message) {
    Write-Host "build_core: $Message" -ForegroundColor Red
    exit 1
}

# Runs a program; stops the script if it fails.
function Run([string]$Exe, [string[]]$Arguments) {
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) { Fail "$Exe $($Arguments -join ' ') failed (exit code $LASTEXITCODE)." }
}

# Runs a program that may fail; returns its exit code and output.
function Try-Run([string]$Exe, [string[]]$Arguments) {
    $previous = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try { $output = & $Exe @Arguments 2>&1 } finally { $ErrorActionPreference = $previous }
    return @{ Code = $LASTEXITCODE; Output = (($output | Out-String).Trim()) }
}

if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Fail "Git isn't installed: winget install Git.Git (then open a new terminal)." }
if (-not (Get-Command go -ErrorAction SilentlyContinue)) { Fail "Go isn't installed. It compiles the core: winget install GoLang.Go (then open a new terminal)." }

if (-not $Arch) { $Arch = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" } }
$GoArch = if ($Arch -eq "arm64") { "arm64" } else { "amd64" }
$Target = "windows-$Arch"
$OutRoot = Join-Path $AppDir "build\core"
$Dir = Join-Path $OutRoot $Target

# --- Source -------------------------------------------------------------------------------------

$pin = @{}
foreach ($line in Get-Content (Join-Path $PSScriptRoot "xray_core.env")) {
    if ($line -match '^\s*([A-Z_]+)\s*=\s*(\S+)\s*$') { $pin[$Matches[1]] = $Matches[2] }
}
$Repo = if ($env:XRAY_REPO) { $env:XRAY_REPO } else { $pin["XRAY_REPO"] }
$Commit = if ($env:XRAY_COMMIT) { $env:XRAY_COMMIT } else { $pin["XRAY_COMMIT"] }

if ($env:XRAY_SRC) {
    $Src = (Resolve-Path $env:XRAY_SRC).Path
    if (-not (Test-Path (Join-Path $Src "go.mod"))) { Fail "$Src doesn't look like an Xray-core checkout." }
    $head = Try-Run git @("-C", $Src, "rev-parse", "HEAD")
    $Commit = if ($head.Code -eq 0) { $head.Output } else { "unknown" }
    $Build = $Commit.Substring(0, [Math]::Min(7, $Commit.Length))
    $status = Try-Run git @("-C", $Src, "status", "--porcelain")
    if ($status.Code -eq 0 -and $status.Output) { $Build = "$Build-dirty" }
    $Stamp = ""
    Write-Host "> Using the local core source in $Src ($Build)"
} else {
    if ($Commit -notmatch '^[0-9a-f]{40}$') { Fail "XRAY_COMMIT has to be a full 40-character commit hash (got '$Commit')." }
    $Src = Join-Path $AppDir "build\xray-src"
    $Build = $Commit.Substring(0, 7)
    if (-not (Test-Path (Join-Path $Src ".git"))) {
        New-Item -ItemType Directory -Force -Path $Src | Out-Null
        Run git @("init", "-q", $Src)
        Run git @("-C", $Src, "remote", "add", "origin", $Repo)
    }
    Run git @("-C", $Src, "remote", "set-url", "origin", $Repo)
    $have = Try-Run git @("-C", $Src, "cat-file", "-e", "$Commit^{commit}")
    if ($have.Code -ne 0) {
        Write-Host "> Fetching NoDelay's Xray core at $Build from $Repo..."
        Run git @("-C", $Src, "fetch", "-q", "--depth", "1", "origin", $Commit)
    }
    Run git @("-C", $Src, "-c", "advice.detachedHead=false", "checkout", "-q", "--force", $Commit)
    Run git @("-C", $Src, "clean", "-qfdx")
    $head = Try-Run git @("-C", $Src, "rev-parse", "HEAD")
    if ($head.Output -ne $Commit) { Fail "The checkout isn't at $Commit." }
}

$env:CGO_ENABLED = "0"
$env:GOWORK = "off"
$needGo = (Select-String -Path (Join-Path $Src "go.mod") -Pattern '^go\s+([0-9.]+)' | Select-Object -First 1).Matches.Groups[1].Value
function Download-Hint {
    Write-Host "This core needs Go $needGo or newer, which Go downloads by itself when yours is older." -ForegroundColor Yellow
    Write-Host "If that or the module downloads failed: install a newer Go (winget upgrade GoLang.Go), set GOPROXY" -ForegroundColor Yellow
    Write-Host "(for example `$env:GOPROXY = 'https://goproxy.io,direct'), or connect through a proxy first." -ForegroundColor Yellow
}

# NoXray's own outbounds (core\) and the modules they need go over the checkout only while Go builds:
# the checkout, which can be yours (XRAY_SRC), stays as it is.
$Tailscale = "tailscale.com@" + $pin["TAILSCALE_VERSION"]
$Overlay = Join-Path $OutRoot "overlay"
New-Item -ItemType Directory -Force -Path $Overlay | Out-Null
Copy-Item -Force (Join-Path $Src "go.mod"), (Join-Path $Src "go.sum") $Overlay
$Own = Join-Path $AppDir "core"
$replace = [ordered]@{}
$ownHash = ""
foreach ($file in Get-ChildItem -Recurse -File -Filter *.go $Own | Where-Object { $_.Name -notlike "*_test.go" } | Sort-Object FullName) {
    $replace[(Join-Path $Src $file.FullName.Substring($Own.Length + 1))] = $file.FullName
    $ownHash += (Get-FileHash -Algorithm SHA256 $file.FullName).Hash.Substring(0, 12)
}
# Without a BOM, which Go's JSON reader refuses.
[IO.File]::WriteAllText((Join-Path $Overlay "overlay.json"), (@{ Replace = $replace } | ConvertTo-Json))

Push-Location $Src
try {
    $get = Try-Run go @("get", "-modfile=$Overlay\go.mod", $Tailscale)
    if ($get.Code -ne 0) { Write-Host $get.Output; Download-Hint; Fail "Go couldn't download $Tailscale." }
    # Go picks its version by the checkout's go.mod, and Tailscale may need a newer one.
    if (-not $env:GOTOOLCHAIN) {
        $env:GOTOOLCHAIN = "go" + (Select-String -Path "$Overlay\go.mod" -Pattern '^go\s+([0-9.]+)' | Select-Object -First 1).Matches.Groups[1].Value + "+auto"
    }
    # ts_omit_logtail: leaves out Tailscale's log upload.
    $env:GOFLAGS = "$env:GOFLAGS -mod=mod '-modfile=$Overlay\go.mod' '-overlay=$Overlay\overlay.json' -tags=ts_omit_logtail".Trim()
    $Module = (& go list -m)
    if ($LASTEXITCODE -ne 0) { Download-Hint; Fail "Go couldn't prepare the build." }
    $GoVersion = (& go env GOVERSION)
    $TailscaleDir = (& go list -m -f "{{.Dir}}" tailscale.com)
} finally { Pop-Location }
if (-not $env:XRAY_SRC) { $Stamp = "$Repo@$Commit $GoVersion $Tailscale own:$ownHash" }

# --- Geo files ----------------------------------------------------------------------------------

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$GeoDir = Join-Path $OutRoot "geo"
$GeoBase = "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download"
New-Item -ItemType Directory -Force -Path $GeoDir | Out-Null
foreach ($file in @("geoip.dat", "geosite.dat")) {
    $target = Join-Path $GeoDir $file
    $fresh = (Test-Path $target) -and ((Get-Item $target).LastWriteTime -gt (Get-Date).AddDays(-7))
    if ($fresh -and -not $Force) { continue }
    Write-Host "> Downloading $file (Loyalsoldier)..."
    try {
        Invoke-WebRequest -UseBasicParsing -Uri "$GeoBase/$file" -OutFile "$target.new"
    } catch {
        Remove-Item -Force -ErrorAction SilentlyContinue "$target.new"
        Write-Host "  Couldn't download $file. The app can download it later (Settings > Xray core > Geo files)." -ForegroundColor Yellow
        continue
    }
    try {
        $published = (Invoke-WebRequest -UseBasicParsing -Uri "$GeoBase/$file.sha256sum").Content
        if ($published -is [byte[]]) { $published = [Text.Encoding]::ASCII.GetString($published) }
        $expected = ($published -split '\s+')[0].ToLower()
        $actual = (Get-FileHash -Algorithm SHA256 "$target.new").Hash.ToLower()
        if ($expected -ne $actual) {
            Remove-Item -Force "$target.new"
            Fail "$file doesn't match its published SHA-256."
        }
    } catch {
        # No published checksum to compare with (a mismatch has already stopped the script).
    }
    Move-Item -Force "$target.new" $target
}

# --- Build --------------------------------------------------------------------------------------

function Go-Build([string]$Out, [string]$Extra) {
    Write-Host "  windows/$GoArch -> $($Out.Substring($AppDir.Length + 1))"
    $env:GOOS = "windows"
    $env:GOARCH = $GoArch
    Push-Location $Src
    try {
        & go build -trimpath -buildvcs=false "-ldflags=-s -w -buildid= $Extra -X $Module/core.build=$Build" -o $Out ./main
        $code = $LASTEXITCODE
    } finally { Pop-Location }
    if ($code -ne 0) { Download-Hint; Fail "The build for windows/$GoArch failed." }
}

$stampFile = Join-Path $Dir ".stamp"
$upToDate = (-not $Force) -and $Stamp -and (Test-Path (Join-Path $Dir "xray.exe")) -and (Test-Path $stampFile) -and
    ((Get-Content $stampFile -Raw).Trim() -eq $Stamp)
if ($upToDate) {
    Write-Host "> ${Target}: already built from $Build"
} else {
    Write-Host "> Building the core for $Target..."
    New-Item -ItemType Directory -Force -Path $Dir | Out-Null
    Go-Build (Join-Path $Dir "xray.exe") ""
    Go-Build (Join-Path $Dir "wxray.exe") "-H windowsgui"
}

Copy-Item -Force (Join-Path $Src "LICENSE") (Join-Path $Dir "LICENSE")
$repoUrl = $Repo -replace '\.git$', ''
@(
    "NoDelay's Xray core, licensed under the Mozilla Public License 2.0 (see LICENSE).",
    "Source code: $repoUrl at commit $Commit",
    "Built with ${GoVersion}: CGO_ENABLED=0 go build -trimpath -buildvcs=false -tags=ts_omit_logtail -ldflags=`"-s -w -buildid= -X $Module/core.build=$Build`" ./main",
    "It also contains NoXray's Tailscale outbound (https://github.com/ChownYourLife/NoXray, app/core) and $Tailscale, under this license:",
    ""
) + (Get-Content (Join-Path $TailscaleDir "LICENSE")) | Set-Content -Encoding ASCII (Join-Path $Dir "SOURCE.txt")
foreach ($file in @("geoip.dat", "geosite.dat")) {
    $geo = Join-Path $GeoDir $file
    if (Test-Path $geo) { Copy-Item -Force $geo (Join-Path $Dir $file) }
}
if ($Stamp) { [IO.File]::WriteAllText($stampFile, $Stamp) } else { Remove-Item -Force -ErrorAction SilentlyContinue $stampFile }

$hostArch = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" }
if ($Arch -eq $hostArch) {
    $line = (& (Join-Path $Dir "xray.exe") version | Select-Object -First 1)
    if (-not "$line".StartsWith("Xray")) { Fail "The new core doesn't run: $line" }
    Write-Host "  $line"
}
Write-Host "Core ready in build\core\$Target."
exit 0
