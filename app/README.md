# NoXray (Flutter)

One codebase for macOS, Windows, Linux, Android and iOS, in the NoDelay design: the calm navy
interface, the fox connect button with its split ring, and the fox in the menu bar.

This replaces the SwiftUI app in the repository root. The Swift helper (`Sources/NoXrayHelper`)
stays: on macOS it powers the kill switch and TUN mode, exactly as before.

NoXray runs one core: NoDelay's own Xray build (see [NoDelay's Xray core](#nodelays-xray-core)),
compiled from source and shipped inside the app. It never downloads another core.

## Where each platform stands

| Platform | Works now | Next |
|---|---|---|
| macOS | System proxy, TUN mode, kill switch (through the helper), menu bar, open at login | — |
| Windows | System proxy, manual mode, TUN mode (Wintun), kill switch in TUN mode, tray, open at login | Kill switch that outlives NoXray |
| Linux | System proxy (GNOME, KDE), manual mode, TUN mode (through polkit), tray, open at login | Kill switch, per-app routing |
| Android | VPN for every app or only the picked ones (Xray runs inside `VpnService`), kill switch, delay tests, traffic counters, Quick Settings tile, widget | — |
| iOS 15+ | [Experimental Xray packet tunnel](#ios-vpn) and profile imports | Signed device validation |

The desktop and Android builds share servers and share links (VLESS, VMess, Trojan, Shadowsocks, SOCKS,
Hysteria2, WireGuard, raw Xray JSON), Tailscale, subscriptions with usage and expiry, proxy chains, routing
rules, real-delay tests, the generated Xray config, logs.

## Build on macOS

1. Install Flutter, Xcode and Go (Go compiles the core):
   ```sh
   brew install --cask flutter
   brew install go
   # Xcode from the App Store, then:
   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
   flutter doctor
   ```
2. Generate the platform folders, fetch packages and write the icons (once):
   ```sh
   cd app
   bash tool/bootstrap.sh
   ```
3. Build NoXray.app with the core and the helper inside, and install it:
   ```sh
   bash tool/build_macos.sh --install
   ```
   This replaces `/Applications/NoXray.app` (the Swift build). Quit the Swift NoXray first.

While developing, run `bash tool/build_core.sh` once, then `flutter run -d macos`: the app finds
the core in `build/core/macos/`. The kill switch and TUN mode need the helper, which is installed
from a built app (Settings › Kill switch › Install), or point `NOXRAY_HELPER` at
`../.build/release/NoXrayHelper`.

Your servers, subscriptions and settings carry over: on macOS the app uses the same folder
(`~/Library/Application Support/NoXray`) and the same `state.json` format as the Swift build, and
the same helper.

## Build on Windows and Linux

Install Flutter, Git and Go first (Windows: `winget install GoLang.Go Git.Git`).

Windows (PowerShell, in `app`):

```powershell
powershell -ExecutionPolicy Bypass -File tool\bootstrap.ps1        # once
powershell -ExecutionPolicy Bypass -File tool\build_windows.ps1    # core + app
```

The app ends up in `build\windows\x64\runner\Release\` with the core in its `core\` folder;
copy the whole folder to install it.

Linux (in `app`; the tray needs `libayatana-appindicator3-dev`):

```sh
bash tool/bootstrap.sh       # once
bash tool/build_linux.sh     # core + app, into build/linux/x64/release/bundle/
```

For `flutter run -d windows` or `-d linux`, build the core once with `tool/build_core.ps1` or
`tool/build_core.sh`; the app finds it in `build/core/`.

## Build for Android

You need Go, the Android SDK and the Android NDK (Android Studio › SDK Manager › NDK, or
`brew install --cask android-ndk`; set `ANDROID_NDK_HOME` if the script can't find it). In `app`:

```sh
bash tool/build_core.sh android
flutter build apk --release
```

The first command compiles the core, with `android/xray/bridge.go`, into `libxray.so` for
arm64-v8a, armeabi-v7a and x86_64, and puts the geo files, `LICENSE` and `SOURCE.txt` next to it
in `build/core/android/`. Gradle packs all of it into the APK. The app runs Xray inside its own
process and hands it the VPN's file descriptor through Xray's tun inbound. NoXray itself is left
out of the VPN, so the core's own connections go straight to the network.

## iOS VPN

The iPhone and iPad build includes a Packet Tunnel Network Extension. The extension runs
the pinned Xray core in its own process. It passes IPv4 and IPv6 packets between
`NEPacketTunnelFlow` and Xray using a datagram socket pair. The VPN's DNS address is
`198.18.0.2`. Xray handles DNS requests according to the active routing settings.

The app keeps the last started configuration, including server credentials, in a protected
App Group file excluded from backups. This allows the system VPN profile to start again
while the app is closed. Changes take effect when you reconnect from NoXray. Changing
servers restarts the tunnel and can briefly leave traffic outside the VPN. This build
does not provide a kill switch, per-app VPN, Tailscale, local proxy ports, live traffic
counters or server delay tests on iOS.

### Build and sign

**Actions → iOS IPA** builds an unsigned arm64 archive. Download the
`NoXray-ios-unsigned` artifact from the device job and unzip it. To build from source
on macOS with Flutter 3.50.1, Xcode and Go 1.27.4, run these commands from `app/`.

```sh
bash tool/build_ios.sh  # build/ios/ipa/NoXray-ios-unsigned.ipa
bash tool/test_ios.sh   # optional simulator test, needs jq and an iPhone runtime
```

The device job tests the Swift packet bridge and sends a UDP request through Xray's
Darwin TUN to a local echo server. It checks that the app embeds the arm64 extension,
its metadata and both geo files. The simulator build tests warm and cold profile imports
and cannot run the device tunnel.

To test on a physical iPhone or iPad, use an Apple developer team with access to
[Network Extensions](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.networkextension)
and [App Groups](https://developer.apple.com/documentation/xcode/configuring-app-groups).

1. Build the core with `bash tool/build_core.sh ios` if you have not already built the IPA.
   Run `flutter pub get` and open `ios/Runner.xcworkspace`.
2. In the Runner **project** build settings, set `NOXRAY_BUNDLE_ID` to a unique identifier
   registered to your team for all configurations. The extension adds `.PacketTunnel`.
3. In **Signing & Capabilities**, select the same team for both targets. Enable
   **Network Extensions → Packet Tunnel** and the same **App Groups** entry
   (`group.<your app bundle ID>`) for both. Each target needs its own matching provisioning
   profile. If signing the downloaded IPA, preserve the extension, use matching identifiers
   and entitlements, and sign the nested extension before the app.
4. Select the Runner scheme and your device. Build and run, import a known working profile,
   tap Connect and allow the VPN configuration. Verify the VPN status in Settings.

### Device verification

Use Global routing and check the expected exit address in Safari over IPv4 and IPv6.
Verify DNS resolution and compare the observed resolver with the profile's DNS settings.
Repeat after switching from Wi-Fi to cellular. Background and reopen NoXray, disconnect
from Settings, then reconnect in the app and confirm that disconnect restores normal
network access. Also test denial of the initial VPN prompt. An unsigned archive or a
simulator launch cannot establish these results.

## Release secrets

`.github/workflows/release.yml` builds the desktop, Android and OpenWrt releases when you push a `v*` tag. Set these in the
repository's Actions secrets. Apart from the Android keystore, each one is
optional: without it that step is skipped and the build comes out as before (ad hoc signed on
macOS, unsigned on Windows).

| Secret | Used for |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD` | The APK's release key (a PKCS#12 keystore, base64). A release fails without it. |
| `MACOS_CERT_P12`, `MACOS_CERT_PASSWORD` | A Developer ID Application certificate with its private key, exported as .p12 and base64 encoded, and its password. |
| `MACOS_SIGN_IDENTITY` | The certificate's name, for example `Developer ID Application: Name (TEAMID)`. Passed to `tool/build_macos.sh` as `NOXRAY_SIGN_IDENTITY`. |
| `APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_APP_PASSWORD` | Notarization: the Apple ID, its team ID and an app-specific password for it. Needs the certificate above. |
| `GPG_PRIVATE_KEY`, `GPG_PASSPHRASE` | An armored private key (and its passphrase, if it has one) that signs `SHA256SUMS.txt` as `SHA256SUMS.txt.asc`. |

Every release also gets `SHA256SUMS.txt` with the SHA-256 of each file. To check a download:
`sha256sum -c --ignore-missing SHA256SUMS.txt`, and with the public key imported,
`gpg --verify SHA256SUMS.txt.asc SHA256SUMS.txt`.

## NoDelay's Xray core

The core is the NoDelay fork of Xray-core, the fork the NoDelay servers run
(`pasarguard-node-custom-xray`, which pins its own commit):

- Source: https://github.com/T3ST3ST3R0N/Xray-core
- Pinned commit: in `tool/xray_core.env` (currently `cacc050`, tag `v26.11.9-dev.3`, the latest
  on its `dev` branch)

`tool/build_core.sh` (and `tool/build_core.ps1` on Windows) fetches exactly that commit, checks
it out and compiles it the way the server image does:

```sh
CGO_ENABLED=0 go build -trimpath -buildvcs=false \
  -ldflags="-s -w -buildid= -X github.com/xtls/xray-core/core.build=<commit>" ./main
```

On macOS it builds arm64 and x86_64 and joins them into one universal binary. Next to the core it
puts `geoip.dat` and `geosite.dat` (Loyalsoldier, checked against their published SHA-256), the
MPL-2.0 `LICENSE` and a `SOURCE.txt` naming the source and commit, which is what the license asks
for when the binary is shipped. `SOURCE.txt` also holds Tailscale's BSD license.
The build scripts copy all of it into the app: `NoXray.app/Contents/Resources/core/` on macOS, `core/` next to the executable on Windows and
Linux. Settings › Xray core shows the version line, with the commit, of the core the app found.

- **Move to a newer core:** put the new full commit hash in `tool/xray_core.env`, then rebuild
  the app. `flutter test test/core_config_test.dart` then runs every kind of config NoXray writes
  through the new core (`xray run -test`) and fails on any it refuses. On macOS, TUN mode notices
  that its protected copy of the core is a different build and replaces it the next time it
  starts (one administrator prompt). Every Monday `.github/workflows/core-update.yml` checks the
  head of the fork's `dev` branch. If it moved, the workflow builds it for Linux, runs that test
  and opens a pull request with the new pin, as a draft if the test fails. It needs "Allow GitHub Actions to create and approve pull
  requests" turned on in the repository's Actions settings.
- **Work on the core itself:** `XRAY_SRC=/path/to/your/Xray-core bash tool/build_core.sh` builds
  your checkout as it is (the version line then shows its commit, with `-dirty` for uncommitted
  changes). Debug builds of the app (`flutter run`) also take `NOXRAY_CORE=/path/to/xray`; release
  builds only ever run the core inside them.
- **Go version:** Tailscale asks for Go 1.27.4; an older Go 1.21+ downloads that version by itself.
  If Go can't download modules from where you are, set `GOPROXY` (for example
  `https://goproxy.io,direct`) or build through a proxy.
- Go 1.25 and later make binaries that need macOS 12 or newer, so NoXray's core does too.

NoXray writes standard Xray configs. Three things changed with this core: links that ask for
`allowInsecure` need a pinned certificate instead (the core refuses `allowInsecure`), Hysteria2
port hopping is written as a `udphop` mask, and outbounds use the flat form, with `address`,
`port` and the user's fields directly in `settings`. The core stopped reading the nested `vnext`
and `servers` lists in v26.11.9-dev.2 (upstream XTLS/Xray-core#7505). Custom servers from
subscriptions often still use them, so NoXray moves the first entry up into `settings` when it
builds the config.

### Tailscale

The fork has no Tailscale support. NoXray's own outbound for it is in `core/`, and the build scripts
lay those files over the fork's source with Go's `-overlay` and `-modfile`, so the checkout itself
stays as it is. It adds about 14 MB to each core binary.

- `core/proxy/tailscale/tailscale.go` runs a Tailscale device inside the core (Tailscale's `tsnet`)
  and starts it with the first connection. A `status.json` in the device's folder tells the app
  whether it has to open a sign-in page. Without an exit node the outbound refuses internet
  addresses, because `tsnet` would otherwise send them out directly.
- `TAILSCALE_VERSION` in `tool/xray_core.env` pins the library. Change it and rebuild to update.
- The core is built with `ts_omit_logtail`, which removes Tailscale's log upload.
- A Tailscale server can be the last server of a chain, through `dialerProxy` like the others.
  `chain.go` then sends its sign-in, name lookups and relay traffic through the servers before it, and
  turns off Tailscale's UDP and pings, which would leave from the user's own network. A chained
  device therefore always uses a relay, and can't use Mullvad exit nodes, which have none.
- It can't be part of a group or Auto, and has no delay test: one device can't run in two cores at
  once.
- With Headscale, devices are found by name only if their names end in `ts.net`. Their addresses
  always work.

`tailscale_test.go` runs the outbound against Tailscale's own test control server. Run it in a copy
of the fork that has the files from `core/` and the Tailscale module in its `go.mod`.

## Display font

Titles use Space Grotesk when it's bundled: put the `.ttf` files in `assets/fonts/` and uncomment
the `fonts:` block in `pubspec.yaml`. Without them the platform font is used.

## Layout

- `lib/core`: plain Dart, no Flutter. Models (state.json), share links, subscriptions, custom
  configs, geo-file lookups and the Xray config builder. `flutter test` covers it.
- `lib/platform`: the Xray process, finding the bundled core, geo downloads, the system proxy per OS (macOS
  networksetup, Windows registry + WinINet, GNOME/KDE), the macOS helper bridge, delay tests,
  traffic counters, open at login, and the shared Android and iOS VPN channel (`noxray/vpn`).
- `lib/state`: `AppState` (connect lifecycle, kill switch, TUN, network changes, subscriptions,
  persistence) and the log buffer.
- `lib/ui`: the design system (`theme.dart`, `fox.dart`, `widgets.dart`) and the screens.
- `tool/`: setup and build scripts, and `xray_core.env` (the core's source and commit).
  `macos/Runner/` holds the few files that differ from Flutter's
  template (no sandbox, keep running when the window closes, bundle name and identifier).

The mobile VPN contract (methods and events) is documented in `lib/platform/mobile_vpn.dart`.
