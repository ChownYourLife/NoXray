# Changelog

All notable changes to NoXray are listed here, organized by release tag and version in `app/pubspec.yaml` (note: the legacy root Swift package keeps its own `VERSION` file at `1.1.0`).

## Unreleased

### Added
- An experimental Xray packet tunnel for iOS 15+ with IPv4, IPv6 and DNS routing. GitHub Actions builds an unsigned IPA containing both the app and its Network Extension. Testing VPN traffic requires a signed device build.
- OpenWrt users can check for updates in Settings and install a SHA-256 verified release from GitHub.
- Built-in Tailscale outbound in NoDelay's Xray core (`app/core/proxy/tailscale`), including chaining Tailscale as the final hop and OpenWrt router Tailscale support.
- OpenWrt router client (`openwrt/`) with embedded Xray core, `fw4`/`nftables` TPROXY, web UI on `:9090`, LuCI entry, and CI builds.
- Routing presets for common services (AI, gaming, streaming, work tools, and Meta AI / Muse).
- Split DNS for direct rules and opt-in FakeDNS ("Forward DNS to proxy") so upstream Xray resolves proxied domains.
- REALITY preconnect (`testpre: 8`) to keep connections ready and cut initial handshake latency.
- Direct TCP ping times in server and chain rows.
- Subscription proxy/direct update toggle on Android and in TUN mode.
- Persian README (`README.fa.md`), project changelog, contributing guide, third-party notices, bilingual troubleshooting guides, and cross-platform feature parity matrix.
- Pull request CI workflow covering Flutter, Swift, OpenWrt Go, and Tailscale Go suites, plus OpenWrt artifacts in the official release workflow.

### Changed
- The dashboard now has a collapsible toolbar for Import, Test all, and Servers. On OpenWrt, cards and navigation keep a fixed finish so buttons no longer appear as blurred reflections while you scroll.
- OpenWrt binaries and packages now use the version in `app/pubspec.yaml`. The app and router client both report `1.1.3`.
- Subscription refreshes preserve existing servers when a refresh fails or returns changes.
- Rules mode checks IP rules before falling back to the proxy.
- TUN mode prevents DNS loops and restores system resolvers reliably.
- Aligned macOS minimum supported OS documentation with `Package.swift` / `NoXrayHelper` (macOS 13.0+) and added universal helper build + Mach-O architecture verification to `app/tool/build_macos.sh`.

## [1.1.2] - 2026-12-15

### Changed
- Bumped Flutter app version to `1.1.2+9` (`app/pubspec.yaml` and `appVersion`).

## [1.1.1] - 2026-12-15

### Added
- Windows TUN mode kill switch (`autoSystemWfpBlockLeak`).
- Routing page flow map, rule search, and richer rule rows.

### Fixed
- Kill-switch leaks and stuck block states across desktop and mobile.
- Restored Android/Flutter build number (`1.1.1+8`) and synced `appVersion`.

### Changed
- Updated README screenshots for v1.1.

## [1.1.0] - 2026-12-13

### Added
- Automatic failover groups using Xray balancers and observatory health probes (`leastPing`, `leastLoad`, `roundRobin`, `random`).
- Full TUN mode on Windows (Wintun) and Linux (`pkexec` + `systemd-resolved`).
- Post-connect traffic check (`https://www.gstatic.com/generate_204`) and automatic plain-look fallback for slow GPUs.
- Connections view, quick routing rules from active connections, weekly geo-file updates, custom geo URLs, and custom Xray config template support.
- Import from file, web URL, screen QR capture (desktop), and camera QR scan (mobile).
- Drag-to-reorder server list and daily per-server traffic history.
- Android Quick Settings tile, home screen widget, launcher shortcuts, start on boot, automation intents (Tasker), and network-aware VPN restarts.
- Android private Unix sockets for local HTTP proxy and metrics.
- Release workflow with optional macOS signing/notarization, `SHA256SUMS.txt` checksums, GPG release signing key (`noxray-release-key.asc`), and weekly Xray core bump PR workflow.

### Changed
- Updated pinned NoDelay Xray core to `d89f51b`.
- Published project under the MIT License.
- Simplified dashboard hero and skipped provider notice entries during auto-selection.
- Improved phone text stability and added active VPN app summary on the mobile dashboard.

### Fixed
- macOS TUN helper SOCKS panic.
- Access log `CONNECT` parsing and grace period before the post-connect traffic check on failover groups.

## [1.0.2] - 2026-12-12

### Changed
- Bumped version to `1.0.2` and removed SignPath Windows signing from CI.

## [1.0.1] - 2026-12-08

### Added
- Linux x64 build workflow and release tarball (`NoXray-linux-x64.tar.gz`).

### Changed
- Updated Xray core pin to `cacc050` and switched outbound generation to the flat settings format required by upstream Xray-core v26.11.9-dev.2+.
- Removed live screen readbacks on Android and Windows to maintain smooth high-refresh-rate frames.

## [1.0.0] - 2026-12-08

### Added
- First Flutter cross-platform release (`1.0.0+4`) targeting macOS, Windows, Linux, and Android.
- Windows Inno Setup installer (`NoXray-windows-x64-setup.exe`) and in-app GitHub release update check.
- IPv6 routing into `utun` in macOS TUN mode.
- `noxray://` deep-link handling on every platform.
- Cancellable connections and lazy-loaded server lists.
- Android VPN mode running embedded `libxray.so` inside `VpnService`, with per-app VPN selection, kill switch, delay tests, and leak test through Xray.
- Per-app routing on macOS and Windows via TUN.
- Built-in IP and DNS leak test with IP cleanliness scoring.
- Liquid Glass interface with Persian RTL layout and Vazirmatn font.
- Initial native macOS Swift app (`Sources/NoXray`), `NoXrayCore`, and privileged helper (`Sources/NoXrayHelper`).
