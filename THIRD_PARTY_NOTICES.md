# Third-Party Notices

NoXray is licensed under the [MIT License](LICENSE). Release bundles and source builds include or depend on the third-party software, routing data, drivers, and fonts below.

## Bundled core, networking, and runtime components

### Xray-core (NoDelay fork)

- Source: https://github.com/T3ST3ST3R0N/Xray-core (fork of https://github.com/XTLS/Xray-core)
- Pinned commit: defined in `app/tool/xray_core.env` (currently `8d03f92a63b6ca8fa75c5452d226b687f489a538`)
- License: Mozilla Public License 2.0 (MPL-2.0)
- Compiled from source and shipped inside desktop, Android, and OpenWrt builds alongside its `LICENSE` and `SOURCE.txt` files.

### Tailscale (`tailscale.com` / `tsnet`)

- Source: https://github.com/tailscale/tailscale
- Pinned version: defined in `app/tool/xray_core.env` (currently `v1.106.6`)
- License: BSD 3-Clause License, Copyright (c) 2020 Tailscale Inc & contributors
- Embedded into NoXray's Xray core build via `app/core/proxy/tailscale` with `-tags=ts_omit_logtail`. The full BSD 3-Clause license text is appended to `SOURCE.txt` next to every built core binary.

### Liquid Glass engine (`@moerat/liquid-glass`)

- The OpenWrt renderer uses [unzoid/liquid-glass at 34a4e2a](https://github.com/unzoid/liquid-glass/tree/34a4e2a8af3003874159ad4a80c8674e771f8ef0). The source build includes the tapered merge used by the Morph demo.
- The [MIT license and copyright notices](openwrt/src/ui/vendor/liquid-glass/LICENSE) cover Glass HQ, unzoid and ktiays.
- The OpenWrt dashboard uses the vendored renderer for the toolbar only. The Flutter implementation adapts the material, motion, and shader in `app/lib/ui/liquid_glass.dart` and `app/shaders/liquid_glass.frag`.

### Wintun (Windows builds only)

- Source: https://www.wintun.net/ (WireGuard LLC)
- Pinned version: `wintun-0.14.1.zip` (`app/tool/build_windows.ps1`, SHA-256 `07c256185d6ee3652e09fa55c0b673e2624b565e02c4b9091c79ca7d2f24ef51`)
- License: GPLv2 for driver source; prebuilt signed binaries are distributed by WireGuard LLC under the Wintun prebuilt binary terms at https://www.wintun.net/.
- Bundled as `wintun.dll` next to `xray.exe` in Windows builds to provide the virtual network adapter for TUN and per-app modes.

## Bundled and downloadable routing data

### GeoIP and GeoSite databases (`geoip.dat`, `geosite.dat`)

- Default source (bundled in builds): Loyalsoldier `v2ray-rules-dat` (https://github.com/Loyalsoldier/v2ray-rules-dat), licensed under GNU General Public License v3.0 (GPL-3.0). It incorporates upstream data from MaxMind GeoLite2 (CC BY-SA 4.0) and v2fly `domain-list-community` (MIT License).
- Optional user-selectable sources in Settings:
  - Chocolate4U `Iran-v2ray-rules` (https://github.com/Chocolate4U/Iran-v2ray-rules), GPL-3.0
  - v2fly `geoip` (https://github.com/v2fly/geoip), CC BY-SA 4.0 / GPL-3.0, and v2fly `domain-list-community` (https://github.com/v2fly/domain-list-community), MIT License

## Fonts

### Vazirmatn

- File: `app/assets/fonts/Vazirmatn.ttf` (Version `33.003`)
- Source: https://github.com/rastikerdar/vazirmatn
- Copyright: Copyright 2015 The Vazirmatn Project Authors (Saber Rastikerdar)
- License: SIL Open Font License, Version 1.1 (OFL-1.1), https://scripts.sil.org/OFL

`app/pubspec.yaml` also leaves a commented-out slot for Space Grotesk, which is not bundled in this repository.

## Flutter SDK and Dart packages

Direct dependencies from `app/pubspec.yaml` with their locked versions in `app/pubspec.lock`:

| Package | Version | License | Copyright / Author |
|---|---|---|---|
| Flutter SDK & `flutter_localizations` | `3.50.1` | BSD 3-Clause | The Flutter Authors |
| `crypto` | `3.0.8` | BSD 3-Clause | The Dart project authors |
| `ffi` | `2.2.0` | BSD 3-Clause | The Dart project authors |
| `file_selector` (and platform plugins) | `1.1.0` | BSD 3-Clause | The Flutter Authors |
| `image` | `4.13.1` | MIT | Brendan Duncan |
| `image_picker` (and platform plugins) | `1.2.4` | BSD 3-Clause | The Flutter Authors |
| `mobile_scanner` | `7.5.0` | BSD 3-Clause | Julian Steenbakker |
| `path` | `1.9.1` | BSD 3-Clause | The Dart project authors |
| `path_provider` (and platform plugins) | `2.1.6` | BSD 3-Clause | The Flutter Authors |
| `qr_flutter` | `4.1.0` | BSD 3-Clause | Luke Freeman |
| `tray_manager` | `0.5.3` | MIT | LiJianying |
| `url_launcher` (and platform plugins) | `6.3.3` | BSD 3-Clause | The Flutter Authors |
| `window_manager` | `0.5.2` | MIT | LiJianying |
| `zxing2` | `0.2.4` | BSD 3-Clause | zxing-dart |

Development and test packages (`dev_dependencies` in `app/pubspec.yaml`):

| Package | Version | License | Copyright / Author |
|---|---|---|---|
| `flutter_lints` | `5.0.0` | BSD 3-Clause | The Flutter Authors |
| `flutter_launcher_icons` | `0.14.4` | MIT | Mark O'Sullivan |
| `qr` | `3.0.3` | BSD 3-Clause | The Dart QR project authors |

Transitive Go dependencies are compiled into the Xray core from `github.com/xtls/xray-core` and `tailscale.com` (see each module's `go.mod` and `LICENSE`). Transitive Dart packages are pinned in `app/pubspec.lock`.

## Linux runtime library (not bundled)

- `libayatana-appindicator3-1` (LGPL-2.1 / LGPL-3.0), dynamically linked at runtime on Linux for system tray support.

## OpenWrt runtime packages (not bundled)

- `kmod-nft-tproxy`, `kmod-nft-socket`, `ip-full`, `ca-bundle`, and `nftables-json`, installed from OpenWrt package feeds under their upstream licenses.
