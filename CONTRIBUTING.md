# Contributing to NoXray

This guide covers local setup, how the repository is divided between Flutter, Swift, Go, and OpenWrt, and the checks to run before opening a pull request.

## Repository layout and Swift vs. Flutter ownership

NoXray started as a native SwiftUI app for macOS and moved to a cross-platform Flutter client. Both remain in the repository with a clear boundary:

| Path | Role | Status |
|---|---|---|
| `app/` | Primary cross-platform client (macOS, Windows, Linux, Android, iOS) in Flutter and Dart | Active (shipped product) |
| `app/core/` | Go overlay on top of Xray-core (built-in Tailscale outbound and chaining) | Active |
| `Sources/NoXrayHelper/` | Privileged macOS helper binary (`NoXrayHelper`) used by the Flutter macOS app for the `pf` kill switch, TUN mode, and DNS takeover | Active (bundled into `NoXray.app`) |
| `openwrt/` | Standalone OpenWrt router client (Go daemon, embedded Xray core, web UI, LuCI menu, packaging) | Active |
| `Sources/NoXray/` and `Sources/NoXrayCore/` | Original SwiftUI/AppKit macOS client and its Swift config/link models | Legacy / archived |
| `Tests/NoXrayCoreTests/` | Unit tests for the legacy `NoXrayCore` Swift library | Maintained as regression checks (`swift test`) |
| `scripts/build-app.sh` and `VERSION` | Build script and version file for the root SwiftUI app | Legacy (not used for Flutter releases) |

Working across this boundary:
- Put new client features, protocol changes, routing presets, and bug fixes in `app/` (Flutter) and, where relevant, `openwrt/`.
- Keep `Sources/NoXrayHelper/` compatible with `app/lib/platform/mac_helper.dart` and `app/tool/build_macos.sh`. Its deployment target in `Package.swift` is macOS 13.0+.
- Do not copy new Flutter features into `Sources/NoXray/` or `Sources/NoXrayCore/`. Those targets stay in place only during the transition window so `Package.swift` and `swift test` continue to build and pass. Do not delete `Sources/NoXrayHelper/` or break `swift test`.
- Preserve `state.json` compatibility when editing serialized models in `app/lib/core/models.dart`.

## Development prerequisites

Use the tool versions pinned in CI:

- Flutter `3.50.1` (stable channel, Dart `>=3.6.0`)
- Go `1.26.x` or newer (Xray-core plus Tailscale currently requests `go1.27.4` via `GOTOOLCHAIN`; Go 1.21+ downloads it automatically)
- macOS builds and Swift tests: Xcode with Swift 5.9+ (macOS 13.0+ deployment target)
- Linux builds: `clang`, `cmake`, `ninja-build`, `pkg-config`, `libgtk-3-dev`, `liblzma-dev`, `libayatana-appindicator3-dev`
- Windows builds: Visual Studio with the Desktop development with C++ workload, Git, and Inno Setup 6 (optional, for the installer)
- Android builds: Java 21, Android SDK, and Android NDK (`ANDROID_NDK_HOME`)

## Local setup

1. Bootstrap the Flutter workspace once:
   ```bash
   cd app
   bash tool/bootstrap.sh
   ```
   On Windows PowerShell:
   ```powershell
   cd app
   powershell -ExecutionPolicy Bypass -File tool\bootstrap.ps1
   ```
2. Build NoDelay's pinned Xray core (`app/tool/xray_core.env`) for your platform:
   ```bash
   cd app
   bash tool/build_core.sh
   ```
   This fetches the pinned Xray-core commit, overlays `app/core/` (Tailscale), compiles the binary, and downloads `geoip.dat` and `geosite.dat` into `app/build/core/<platform>/`.
3. Launch the app in debug mode:
   ```bash
   cd app
   flutter run -d macos   # or windows, linux, android
   ```
   To build a release `NoXray.app` on macOS (including universal `arm64` + `x86_64` binaries):
   ```bash
   cd app
   bash tool/build_macos.sh --universal
   ```
   Add `--install` to copy `NoXray.app` to `/Applications` and launch it.

## Running tests and checks

Run every suite that covers your changes before opening a pull request.

### Flutter

```bash
cd app
flutter pub get
flutter analyze
flutter test
```

When a local Xray binary exists in `app/build/core/<platform>/xray`, `test/core_config_test.dart` runs generated JSON configs through `xray run -test` automatically. Set `NOXRAY_CORE=/path/to/xray` to test against a specific binary.

### Swift (macOS helper and legacy core tests)

```bash
swift test
swift build -c release --product NoXrayHelper
```

On macOS, verify the universal helper build whenever you edit `Package.swift` or `Sources/NoXrayHelper/`:

```bash
swift build -c release --arch arm64 --arch x86_64 --product NoXrayHelper
```

### OpenWrt (Go vet and race tests)

OpenWrt Go code imports `github.com/xtls/xray-core` and compiles inside the Xray checkout via `openwrt/build.sh`:

```bash
bash openwrt/build.sh --test
```

This runs `go vet ./noxray_openwrt/...` and `CGO_ENABLED=1 go test -race -v ./noxray_openwrt/...`. Pass `XRAY_SRC=/path/to/Xray-core` to reuse a local checkout.

### Tailscale Go outbound (`app/core/proxy/tailscale`)

`app/core/proxy/tailscale/tailscale_test.go` and `reliability_test.go` test the outbound against Tailscale's local `testcontrol` server inside the overlaid Xray-core tree. Run them whenever you edit `app/core/` or `app/tool/overlay.sh`:

```bash
bash app/tool/overlay.sh --test -count=1
```

This runs `go vet` and `CGO_ENABLED=1 go test -race -v ./proxy/tailscale`. Pass `XRAY_SRC=/path/to/Xray-core` to reuse a local checkout.

## Localization and documentation

- Add Persian translations in `app/lib/l10n/` (`fa.dart`, `fa_routing.dart`, `fa_servers.dart`, `fa_settings.dart`, `fa_state.dart`) for any new Flutter UI strings. `app/test/l10n_test.dart` verifies coverage.
- Update `openwrt/src/ui/i18n.js` for new OpenWrt UI strings (English and Persian).
- Keep `README.md`, `README.fa.md`, `docs/TROUBLESHOOTING.md`, `docs/TROUBLESHOOTING.fa.md`, and `docs/PLATFORM_PARITY.md` in sync with actual behavior.

## Pull request checklist

- [ ] Scope is limited to one issue or feature.
- [ ] `flutter analyze` and `flutter test` pass (for `app/` changes).
- [ ] `swift test` passes (for `Package.swift`, `Sources/`, or `Tests/` changes).
- [ ] OpenWrt `go vet` and `go test -race` pass (for `openwrt/` or `app/core/` changes).
- [ ] Tailscale Go race tests pass (for `app/core/proxy/tailscale/` or `app/tool/overlay.sh` changes).
- [ ] New UI strings include Persian translations and work in RTL layout.
- [ ] User-facing docs and the `Unreleased` section of `CHANGELOG.md` reflect any behavior changes.
- [ ] Modified `.github/workflows/*.yml` files are valid YAML, and modified shell scripts pass `bash -n`.
