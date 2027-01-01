# Cross-platform feature parity matrix

Feature status across the Flutter client (`app/`), macOS helper (`Sources/NoXrayHelper/`), Android service (`app/android/`), and OpenWrt router client (`openwrt/`).

Status meanings:
- Implemented: works in the current codebase for that platform.
- Partial: core path works, with platform limits noted in parentheses.
- Planned: UI or config groundwork exists, or the feature is on the roadmap, without a finished platform backend.
- N/A: does not apply to that platform's form factor (such as desktop tray icons on a router).

## Core networking and proxy capture

| Feature | macOS (13+) | Windows (x64/arm64) | Linux (x64/arm64) | Android (7+) | iOS | OpenWrt (arm64/armv7/amd64) |
|---|---|---|---|---|---|---|
| Embedded NoDelay Xray core | Implemented (universal arm64 + x86_64) | Implemented | Implemented | Implemented (`libxray.so` JNI: arm64-v8a, armeabi-v7a, x86_64) | Partial (arm64 packet tunnel, device verification pending) | Implemented (embedded Go binary) |
| Proxy protocols (VLESS, VMess, Trojan, Shadowsocks, SOCKS5, HTTP, Hysteria2, WireGuard, Custom JSON) | Implemented | Implemented | Implemented | Implemented | Partial (Xray packet tunnel, device verification pending) | Implemented |
| Built-in Tailscale outbound (`tsnet`) and exit nodes | Implemented | Implemented | Implemented | Implemented | Planned | Implemented (LAN and router routing via relay) |
| Tailscale as final hop in a proxy chain | Implemented | Implemented | Implemented | Implemented | Planned | Implemented |
| System proxy mode | Implemented (`networksetup` / helper) | Implemented (WinINet registry) | Partial (GNOME `gsettings` and KDE `kioslaverc`) | N/A | N/A | N/A |
| Manual local proxy ports (SOCKS5, HTTP, pinned mixed ports) | Implemented | Implemented | Implemented | Partial (internal Unix sockets `http.sock` and `metrics.sock` only) | Planned | Implemented (mixed proxy and pinned ports) |
| Transparent / TUN / VPN capture | Implemented (`NoXrayHelper` + `utun`, IPv4 + IPv6) | Implemented (Wintun + elevated Xray TUN, IPv4 + IPv6) | Implemented (`pkexec` + Xray TUN + `systemd-resolved`, IPv4 + IPv6) | Implemented (`VpnService` + Xray TUN, IPv4 + IPv6) | Partial (`NEPacketTunnelProvider`, IPv4 + IPv6, needs signing) | Implemented (`fw4` / `nftables` TPROXY, IPv4 + IPv6) |
| Per-app routing / split apps | Implemented (`.app` bundle via TUN) | Implemented (`.exe` path via Wintun TUN) | Planned | Implemented (All apps, Only selected, or Bypass selected via `VpnService`) | Planned | N/A (router-wide / LAN source rules) |
| Kill switch | Implemented (`pf` rules via `NoXrayHelper`) | Partial (TUN mode only via `autoSystemWfpBlockLeak`; ends when NoXray exits) | Planned | Partial (in-app blocking tunnel while service runs; OS Always-On lockdown is separate) | Planned | Implemented (`nftables` boot/idle guard and keep blocking when disconnected) |
| Direct rules active during kill-switch disconnect | Planned | Planned | Planned | Planned | Planned | Implemented ("Direct rules only" minimal Xray instance) |

## Routing, DNS, and failover

| Feature | macOS (13+) | Windows | Linux | Android | iOS | OpenWrt |
|---|---|---|---|---|---|---|
| Routing modes (Rules, Global, Direct) | Implemented | Implemented | Implemented | Implemented | Partial (tunnel config, device verification pending) | Implemented |
| Smart Iran bypass, LAN bypass, ad block, QUIC block | Implemented | Implemented | Implemented | Implemented | Partial (tunnel config, device verification pending) | Implemented |
| Routing rule presets (AI, Gaming, Streaming, Work) | Implemented | Implemented | Implemented | Implemented | Partial (tunnel config, device verification pending) | Implemented |
| Auto mode (32-server cap, `leastPing` failover) | Implemented | Implemented | Implemented | Implemented | Partial (config only) | Implemented |
| Failover groups (`leastPing`, `leastLoad`, `roundRobin`, `random`) | Implemented | Implemented | Implemented | Implemented | Partial (config only) | Implemented |
| Multi-hop sequential proxy chains | Implemented | Implemented | Implemented | Implemented | Partial (config only) | Implemented |
| Split DNS for direct rules | Implemented | Implemented | Implemented | Implemented | Partial (config only) | Implemented |
| Opt-in FakeDNS / Forward DNS to proxy | Implemented | Implemented | Implemented | Implemented | Partial (tunnel config, device verification pending) | Implemented |
| REALITY preconnect (`testpre: 8`) | Implemented | Implemented | Implemented | Implemented | Partial (config only) | Implemented |
| Desktop hot swap (switch servers/rules without disconnect) | Implemented (optional in Settings) | Implemented (optional in Settings) | Implemented (optional in Settings) | N/A | N/A | Partial (daemon reload) |
| GeoIP/GeoSite updates and custom geo URLs | Implemented | Implemented | Implemented | Implemented | Partial (geo files copied at VPN setup) | Implemented |

## Diagnostics, imports, and system integration

| Feature | macOS (13+) | Windows | Linux | Android | iOS | OpenWrt |
|---|---|---|---|---|---|---|
| Direct TCP ping and end-to-end real delay tests | Implemented | Implemented | Implemented | Implemented | Planned | Implemented |
| Post-connect traffic check (`generate_204`) | Implemented | Implemented | Implemented | Implemented | Partial (system tunnel probe) | Implemented |
| Built-in IP and DNS leak test with IP cleanliness score | Implemented | Implemented | Implemented | Implemented | Planned | Implemented |
| Live Connections view and quick routing rules | Implemented (includes local app lookup via `libproc`) | Partial (no local process lookup yet) | Partial (no local process lookup yet) | Implemented (no per-socket app lookup) | Planned | Implemented (optional toggle) |
| Daily and per-server traffic history | Implemented | Implemented | Implemented | Implemented | Partial (UI only) | Partial (60-second live graph) |
| Subscriptions (usage/expiry, direct vs. proxy refresh toggle) | Implemented | Implemented | Implemented | Implemented | Partial (UI and import only) | Implemented (plus Passwall2 UCI import) |
| Import via clipboard, file, URL, and `noxray://` deep links | Implemented | Implemented | Implemented | Implemented | Partial (`noxray://` + UI import) | Partial (paste/file/URL/Passwall2 in Web UI) |
| QR code import | Implemented (screen capture + image file) | Implemented (screen capture + image file) | Partial (needs `grim`, `gnome-screenshot`, `spectacle`, `import`, or `scrot`; image file works) | Implemented (camera + image file) | Implemented (camera + image file) | Planned |
| Menu bar / system tray and open at login | Implemented (menu bar popover + LaunchAgent) | Implemented (tray + HKCU Run key) | Implemented (AppIndicator tray + XDG autostart) | N/A | N/A | Implemented (procd init service + LuCI menu) |
| Quick Settings tile, home widget, boot start, Tasker intents | N/A | N/A | N/A | Implemented | N/A | N/A |
| In-app update check / installer | Planned (manual download) | Implemented (GitHub release check + Inno Setup silent install) | Planned (manual download) | Planned (manual APK install) | Planned | Implemented (GitHub release check and SHA-256 verified self-update) |
| English and Persian (RTL) interface | Implemented | Implemented | Implemented | Implemented | Implemented | Implemented |

## Release packaging notes

- The [iOS 15+ VPN](../app/README.md#ios-vpn) is experimental. The unsigned arm64 IPA requires provisioning for Runner and PacketTunnel with a shared App Group. The simulator tests profile imports only.
- macOS: Flutter builds `NoXray.app` as a universal binary (`arm64` + `x86_64`), `build_core.sh` builds a universal `xray` binary, and `build_macos.sh --universal` (used by release CI) builds a universal `NoXrayHelper`. `NoXrayHelper` and `xray` require macOS 13.0 or newer.
- Windows: release builds ship a portable zip (`NoXray-windows-x64.zip`) and an Inno Setup installer (`NoXray-windows-x64-setup.exe`) containing `xray.exe`, `wxray.exe`, and `wintun.dll`.
- Linux: release builds ship `NoXray-linux-x64.tar.gz` built on Ubuntu 24.04 (`glibc` baseline).
- Android: release builds ship a universal APK (`NoXray-android.apk`) with `arm64-v8a`, `armeabi-v7a`, and `x86_64` libraries aligned for 16 KB pages.
- OpenWrt: release builds ship `arm64`, `armv7`, and `amd64` tarballs (`noxray-openwrt-<arch>.tar.gz`) and OpenWrt packages (`noxray-<version>-<arch>.ipk`, plus `.apk` when `apk mkpkg` is available) built by `openwrt/build.sh`.
