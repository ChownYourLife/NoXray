<div align="center">

<img src="app/assets/icon/app_icon.png" width="120" alt="NoXray icon">

# NoXray 🦊

[فارسی](README.fa.md)

Connect to your NoDelay servers in one tap.
NoXray is a small Xray client made by NoDelay, and it ships with NoDelay's own tuned build of the Xray core.

[![Latest release](https://img.shields.io/github/v/release/ChownYourLife/NoXray?color=1E6BFF)](https://github.com/ChownYourLife/NoXray/releases/latest)
[![Telegram channel](https://img.shields.io/badge/Telegram-@NodelayVPN-26A5E4?logo=telegram&logoColor=white)](https://t.me/NodelayVPN)
![Platforms](https://img.shields.io/badge/macOS%20·%20Windows%20·%20Linux%20·%20Android-supported-3B5BDB)
![Languages](https://img.shields.io/badge/languages-English%20·%20Persian-F08C00)

📣 News, updates and support are on our Telegram channel, [@NodelayVPN](https://t.me/NodelayVPN).

</div>

## 📸 Screenshots

<p align="center">
  <img src="docs/screenshots/dashboard-en.png" width="860" alt="NoXray dashboard">
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/routing-en.png" alt="Routing"></td>
    <td width="50%"><img src="docs/screenshots/dashboard-fa.png" alt="NoXray in Persian, right to left"></td>
  </tr>
  <tr>
    <td align="center">🧭 Routing: Iranian sites direct, ads blocked</td>
    <td align="center">The same dashboard in Persian</td>
  </tr>
</table>

## ✨ What it does

- 🚀 NoDelay's custom tuned Xray core
- 🛡️ Kill switch
- 🌐 System proxy and TUN on desktop, VPN on Android, transparent TPROXY on OpenWrt routers
- 🎯 Per-app routing on macOS, Windows and Android
- 🔍 Built-in IP and DNS leak test with IP cleanliness score
- <img src="docs/flag-of-iran.png" height="18" alt="Flag of Iran"> Smart Iran routing and service presets
- 🚫 Built-in ad blocking
- 📊 Subscription usage and expiry
- 🔗 Multi-server proxy chains, Auto mode, and automatic failover groups
- 🧩 All major protocols
- 🖧 Built-in Tailscale: reach your devices with any server, or browse through an exit node

## 💻 Platforms

| | Platform | Status |
|---|---|---|
| 🍎 | macOS 13 (Ventura) or newer (Apple Silicon & Intel universal builds) | ✅ System proxy, TUN mode, per-app routing, kill switch, menu bar and open at login |
| 🪟 | Windows (x64, arm64) | ✅ System proxy, TUN mode and per-app routing (Wintun), kill switch in TUN mode, tray and open at login |
| 🐧 | Linux (GNOME, KDE) | ✅ System proxy, TUN mode, tray and open at login · 🔜 Kill switch, per-app routing |
| 🤖 | Android 7 or newer | ✅ VPN for all apps or only the ones you pick, kill switch, Quick Settings tile and home screen widget |
| 📡 | OpenWrt routers (`arm64`, `armv7`, `amd64`) | ✅ Single-binary router client with embedded Xray core, `fw4`/`nftables` TPROXY, web UI (`:9090`), LuCI entry, kill switch, Tailscale, and `.tar.gz` / OpenWrt package builds (see [openwrt/README.md](openwrt/README.md)) |
| 📱 | iOS | 🔜 Interface built; Network Extension tunnel coming soon |

See the full [Platform Feature Parity Matrix](docs/PLATFORM_PARITY.md) for a breakdown of what is implemented, partial, or planned on each platform.

### Automatic failover and Auto mode

NoXray supports automatic server failover using Xray's built-in balancers:

- **Auto mode** selects the fastest working server with `leastPing` across up to the **first 32 eligible servers** from your subscriptions and manual entries (excluding Tailscale servers, provider notice entries, and servers with unsupported transports). If you have more than 32 servers, drag your preferred servers toward the top of the list or create a custom group.
- **Failover groups** (in **Chains → New group**) monitor their member servers with `leastPing`, `leastLoad`, `roundRobin`, or `random` and switch automatically when a server stops responding, without disconnecting active sessions.

### OpenWrt routers

NoXray ships a standalone OpenWrt router client in [`openwrt/`](openwrt/README.md) with NoDelay's Xray core compiled in. It runs transparent LAN and router proxying through `fw4`/`nftables` TPROXY, includes a bilingual web UI on port `9090` and a LuCI menu entry, supports router kill-switch lockdown, direct rules during disconnects, and built-in Tailscale, and ships architecture tarballs (`noxray-openwrt-arm64.tar.gz`, `armv7`, `amd64`) alongside `.ipk` (and `.apk` where supported) packages in official releases.

## 🚀 Get started

1. ⬇️ Download the latest build for macOS, Windows, Linux, Android or OpenWrt from [Releases](https://github.com/ChownYourLife/NoXray/releases/latest). On Linux, unpack `NoXray-linux-x64.tar.gz` and run `./noxray` in the `NoXray` folder. It needs `libayatana-appindicator3-1` (`sudo apt install libayatana-appindicator3-1` on Debian and Ubuntu). TUN mode also needs polkit (`pkexec`), and Linux asks for your password each time you connect with it. On Android, open `NoXray-android.apk` and allow installs from that source if your phone asks. On OpenWrt, follow the installation steps in [openwrt/README.md](openwrt/README.md).
2. 📋 Copy your NoDelay link or subscription.
3. 🦊 Open NoXray and press *Import*, or ⇧⌘V (Ctrl+Shift+V on Windows and Linux).
4. ⚡ Pick a server, choose *Auto*, or press *Use fastest*, and connect. The first time on Android, accept the VPN request.

On Android and iOS, use **Import → Scan a QR code** for a code on another screen. For a saved photo or screenshot, use **Import → Choose QR code from photos** or tap the photo button in the scanner. Picking a photo works without camera access. Both options accept share links and `noxray://` links.

If you don't have a subscription yet, our bot [@NodelayVpNBot](https://t.me/NodelayVpNBot) can set you up. If something fails to connect or behaves unexpectedly, check the [Troubleshooting guide](docs/TROUBLESHOOTING.md).

**First launch on macOS:** NoXray requires macOS 13 or newer. Builds without Apple notarization trigger Gatekeeper the first time you open them. Open System Settings → Privacy & Security, scroll down and click **Open Anyway** next to NoXray. You only do this once. You can also clear the warning in Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/NoXray.app
```

## 🔏 Check a download

If you got NoXray from somewhere other than this page, check it before you run it. Every release has
`SHA256SUMS.txt`, signed with NoXray's release key as `SHA256SUMS.txt.asc`. The key is
[`noxray-release-key.asc`](noxray-release-key.asc) and its fingerprint is:

```
BBFE 09CA C5C9 0BE3 5AE4  37D1 7EE2 CD3D 4DD2 DA6D
```

Download both files from the release into the folder with your download, then:

```bash
gpg --import noxray-release-key.asc
gpg --verify SHA256SUMS.txt.asc SHA256SUMS.txt
sha256sum -c --ignore-missing SHA256SUMS.txt
```

`gpg` should say `Good signature from "NoXray releases"` and show the fingerprint above. Its warning
that the key isn't certified is normal. `sha256sum` should print `OK` next to your file; on macOS,
use `shasum -a 256 -c --ignore-missing SHA256SUMS.txt`. Anything else means the file was changed:
don't run it.

## 🛠️ Build it yourself

You'll need [Flutter](https://flutter.dev), [Go](https://go.dev) and, on macOS, Xcode:

```bash
cd app
bash tool/bootstrap.sh        # once
bash tool/build_macos.sh --install
```

This compiles NoDelay's Xray core from source, builds `NoXrayHelper` (from `Sources/NoXrayHelper`, targeting macOS 13+), puts both inside `NoXray.app`, and installs the app in `/Applications`. Pass `--universal` (or set `NOXRAY_UNIVERSAL=1`) to build a universal (`arm64` + `x86_64`) helper matching the universal app and core binaries.

The primary cross-platform client lives in `app/` (Flutter). The root Swift package (`Package.swift`) actively provides `NoXrayHelper` for macOS; the earlier SwiftUI app (`Sources/NoXray` and `Sources/NoXrayCore`) is legacy/archived. See [app/README.md](app/README.md) for Windows, Linux, and Android builds, and [CONTRIBUTING.md](CONTRIBUTING.md) for tests, repository ownership, and PR guidelines.

## 🔒 Privacy

This program will not transfer any information to other networked systems unless specifically
requested by the user or the person installing or operating it. In practice it connects only to:

- the servers and subscription addresses you add;
- Tailscale's servers (or your own control server), only if you add a Tailscale server. Tailscale then
  sees this device the way it sees any device in your account. The logs its own app uploads are left
  out of NoXray;
- GitHub, on Windows at startup, to see whether a newer NoXray release exists;
- GitHub, once a week by default, to update the geo files (you can change their addresses or turn
  the updates off in Settings);
- your configured latency test URL (default `https://www.gstatic.com/generate_204`), through your
  server, right after you connect to check that traffic loads, and **every 1 minute** while connected
  to **Auto** or a **failover group** (Xray's `observatory` sends one probe per candidate server each
  minute; `leastLoad` groups use `burstObservatory` with 3 samples per minute). Change the test URL in
  Settings if you prefer another endpoint;
- bash.ws, stat.ripe.net, check.torproject.org, proxycheck.io, and DNS blocklists, only when you run
  the leak test.

None of these get anything about you beyond what any web request carries, such as your IP address.

## 📚 Documentation

- [Platform Feature Parity Matrix](docs/PLATFORM_PARITY.md)
- [Troubleshooting Guide](docs/TROUBLESHOOTING.md) ([فارسی](docs/TROUBLESHOOTING.fa.md))
- [OpenWrt Router Client](openwrt/README.md)
- [Changelog](CHANGELOG.md)
- [Contributing](CONTRIBUTING.md)
- [Third-Party Notices](THIRD_PARTY_NOTICES.md)

## 📄 License

NoXray is under the [MIT License](LICENSE). The Xray core it ships is under the Mozilla Public
License 2.0 (its `LICENSE` file is next to it). The Tailscale library inside the core is under the
BSD 3-Clause License, Vazirmatn is under the SIL Open Font License 1.1, and Wintun is under its own
license. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for full attributions.

<div align="center">

Made with 🧡 by NoDelay · Join us on Telegram: [@NodelayVPN](https://t.me/NodelayVPN)

</div>
