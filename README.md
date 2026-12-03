# NoXray

A lightweight, native macOS client for [Xray-core](https://github.com/XTLS/Xray-core).
Swift + SwiftUI + AppKit, no Electron, no web views. It lives in the menu bar, idles at a few MB of RAM, and runs Xray as a child process.

## Features

- **Menu bar first**: connect, switch server, change the routing mode, pick how traffic is captured (system proxy, TUN or manual) and toggle the kill switch from the menu bar. A main window handles everything else.
- **TUN mode**: a virtual network interface captures every app's IPv4 traffic, including apps that ignore the system proxy (games, Terminal tools, updaters), and the Mac's DNS queries are answered through Xray. The root side is a protected, root-owned copy of Xray with a fixed config, so nothing your account can change runs as root.
- **Kill switch** using the macOS packet filter (pf). While it's on, only Xray itself may reach the internet, so apps can't leak around the proxy, even if Xray crashes. Direct-routed traffic (for example Iranian sites) keeps working because Xray sends it. LAN and system DNS can be allowed or blocked. An optional *lockdown* keeps blocking after you disconnect.
- **Multiple subscriptions**: base64 or plain links, or Xray JSON (single config or an array). Auto-update intervals, a per-subscription User-Agent and include/exclude name filters. Shows remaining traffic and expiry from `subscription-userinfo`. Server IDs stay stable across refreshes, so selections, chains and rules keep working.
- **Proxy chains**: build Mac → A → B → … → Internet from any servers, each hop with its own transport/TLS (`sockopt.dialerProxy`). Chains can also be the target of a single routing rule.
- **Easy routing**: Rules / Global / Direct modes, one-click *Bypass LAN*, *Bypass Iran* (`.ir`, Iranian geosite, `geoip:ir`), *Block ads* and *Block QUIC*. Custom rules send domains, IPs, ports, sniffed protocols or apps to Proxy, Direct, Block, a specific server or a chain. Rules can be reordered, toggled, and imported/exported as JSON. Bare domains become `domain:` matchers automatically, and NoXray checks that every `geosite:`/`geoip:` tag exists in your .dat files before starting Xray.
- **Protocols**: VLESS (REALITY, Vision, VLESS Encryption), VMess, Trojan, Shadowsocks (incl. 2022), SOCKS5, HTTP, Hysteria2 (Salamander, port hopping), WireGuard and raw Xray JSON (outbounds that use dialerProxy/fragment chains are kept intact).
- **Transports**: RAW/TCP (+HTTP header), WebSocket, gRPC, HTTPUpgrade, XHTTP (with `extra`), mKCP (legacy header/seed mapped to FinalMask), plus `fm=` FinalMask, ECH, `pcs` certificate pinning and `vcn`.
- **Real delay test**: a temporary Xray instance measures every server in parallel. *Use fastest* and *Sort by delay* work per group.
- **Live traffic** (proxy/direct speed, session total) from Xray's metrics endpoint, plus a log viewer with level filter and the generated config.
- **Anti-censorship**: TLS ClientHello fragmentation (FinalMask `fragment`), Mux, and certificate pinning (fetches the server's certificate SHA-256), which replaces the removed `allowInsecure`.
- **Core management**: downloads the latest Xray-core from GitHub and verifies its SHA-256 digest. Updates geo files from Loyalsoldier, Chocolate4U (Iran-optimized) or v2fly. While you're connected, downloads go through the proxy.
- Import anything from the clipboard (⇧⌘V): links, base64, JSON or a subscription URL. Export links and QR codes.
- Launch at login, auto-connect, auto-reconnect after a crash, and the system proxy re-applied when the network changes or the Mac wakes.

## Requirements

- macOS 13 Ventura or newer (Apple Silicon or Intel)
- Swift 5.9+: Xcode 15+ **or** just the Command Line Tools (`xcode-select --install`)

## Build and install

```bash
cd ~/NoXray
bash scripts/build-app.sh --install
```

This compiles a release build, assembles `NoXray.app`, bundles the latest Xray core (checksum-verified), signs everything ad hoc and copies it to `/Applications`. Other options:

```bash
bash scripts/build-app.sh              # just build into ./build/NoXray.app
UNIVERSAL=1 bash scripts/build-app.sh  # arm64 + x86_64 (needs full Xcode)
SKIP_XRAY=1 bash scripts/build-app.sh  # don't bundle Xray; download it in Settings › Core
bash scripts/build-app.sh --zip        # also make build/NoXray-1.1.0.zip
```

If GitHub is filtered where you are, give `curl` a proxy first (`export https_proxy=http://127.0.0.1:10809`) or use `SKIP_XRAY=1`. If you already have Xray from Homebrew (`/opt/homebrew/bin/xray`), NoXray finds it automatically.

To work on the code, open `Package.swift` in Xcode and run the **NoXray** scheme. The core library has unit tests (`swift test`, needs Xcode).

## First run

1. Copy a share link, a base64 list, an Xray JSON config or your subscription URL, then press **⇧⌘V** (or *Import* on the Servers page). Subscriptions are best added on the **Subscriptions** page.
2. Pick a server (click the circle, or double-click the row) and press the power button. NoXray starts Xray, sets the system proxy (HTTP/HTTPS/SOCKS → `127.0.0.1:10809/10808`) and starts showing traffic. Switch to **TUN** if you want every app covered.
3. For command-line tools, *Dashboard › Copy terminal exports* gives you the `export https_proxy=…` line.

## Kill switch

Turn it on in the menu bar or in *Settings › Kill Switch*. The first time, macOS asks for your administrator password to install a small helper:

- `/Library/PrivilegedHelperTools/io.github.chownyourlife.noxray.helper` (root-owned, built from `Sources/NoXrayHelper`)
- `/etc/sudoers.d/noxray`, which lets **only your user** run that exact binary without a password
- a `_noxray` group, used to launch Xray
- `/Library/LaunchDaemons/io.github.chownyourlife.noxray.cleanup.plist`, a one-shot job that runs at startup and puts your DNS settings back if the Mac went down while TUN mode was on (macOS may show a "background item added" notice for it)

While connected, NoXray loads these pf rules into the `com.apple/400.NoXray` anchor:

```
pass quick on lo0 all
pass quick on utun217 all                    # TUN mode only: traffic into NoXray's TUN
pass out (DHCP, link-local, multicast)
pass out proto {tcp, udp} group _noxray      # Xray itself
pass out to <private ranges>                 # if "Allow local network"
pass out to any port 53                      # if "Allow system DNS"
block return out quick all
```

Xray runs as **you** (not root), with `_noxray` as its group, so only its sockets match the pass rule. If Xray dies, everything except LAN/DNS is blocked until you reconnect or turn the kill switch off. Disconnecting normally removes the rules, unless *lockdown* is on. Restarting the Mac always clears them.

**Emergency reset:** if you're ever stuck without internet while NoXray isn't running:

```bash
sudo pfctl -a com.apple/400.NoXray -F rules
```

To remove the helper completely, use *Settings › Kill Switch › Remove Helper*, or run:

```bash
sudo /Library/PrivilegedHelperTools/io.github.chownyourlife.noxray.helper uninstall
```

Notes:
- In system-proxy mode, apps that ignore the system proxy (some games, CLI tools without `https_proxy`) get no connection while the kill switch is on. That's by design; TUN mode routes them through Xray instead.
- With *Allow system DNS* off, use an IP for *Direct DNS* (Settings › DNS). Server addresses that are domains then need *Allow system DNS* on (not needed in TUN mode).

## TUN mode

Pick **TUN** under *Dashboard › Protection*, in the menu bar or in *Settings › TUN*. The first time, macOS asks for your administrator password once: it installs the helper (if needed) and a protected copy of Xray.

```
apps ─► utun217 ─► Xray as root (TUN front end) ─► SOCKS 127.0.0.1:<port> ─► your Xray ─► server / direct
                                                                                ▲
system DNS = 198.18.0.2 ─► routed into the TUN ─► port 53 ─► your Xray's DNS ───┘
```

- **Two Xray processes.** Creating the interface and routes needs root, so the helper runs a root-owned copy of Xray (`/Library/Application Support/NoXrayHelper/xray`) with a config it generates itself: TUN in, SOCKS to your Xray out, nothing else. Nothing your user account can modify ever runs as root. Your Xray, with your servers, rules and DNS, still runs as you. *Settings › TUN › TUN core* shows the protected copy's version and updates it from the app's core (admin password).
- **No loops.** In TUN mode your Xray binds its own connections to the physical interface (`sockopt.interface`, e.g. `en0`), so they bypass the TUN's routes. When you switch between Wi-Fi and Ethernet, NoXray rebinds automatically.
- **DNS.** While TUN mode runs, every network service's DNS points at `198.18.0.2`, which lives inside the TUN. Your Xray answers those queries with its own DNS settings (remote DoH through the proxy, direct DNS for bypassed sites), so nothing is resolved by your ISP. Your previous DNS settings are saved and put back when you disconnect, when NoXray starts after a crash, or by the startup job after a reboot.
- **Server addresses** are looked up with your network's own DNS (the *bootstrap DNS*, configurable in *Settings › TUN*), outside the tunnel, the same as in system-proxy mode.
- **Routing rules** apply as usual; TUN traffic is sniffed for domain names. **App (process) rules don't**, because the traffic reaches Xray from the TUN front end, not from the app.
- **IPv6 isn't captured.** In TUN mode Xray's DNS only hands out IPv4 addresses, so apps use IPv4. Turn on the kill switch to block whatever IPv6 is left (for example hard-coded IPv6 addresses).
- **Kill switch + TUN** is the tightest setup: traffic into the TUN interface is allowed, everything else stays blocked as before.
- **Delay tests** connect around the TUN, so they measure each server rather than your current connection.

**Emergency reset:** if websites stop resolving after NoXray quit unexpectedly and you can't open it again (a restart of the Mac also fixes it):

```bash
sudo /Library/PrivilegedHelperTools/io.github.chownyourlife.noxray.helper tun-stop
```

## Routing tips

- **Rules mode** checks your custom rules first, then the built-ins: Block ads → Block QUIC → Bypass LAN → Bypass Iran. Anything left over goes through the selected server.
- One rule can list both domains and IPs; either one matching is enough. Ports, network, protocol and apps are extra conditions on top.
- `geosite:`/`geoip:` tags depend on your geo files. Chocolate4U's files (Settings › Core) are tuned for Iran. If a rule uses a tag that isn't in the file, NoXray tells you which one before Xray even starts.
- *Domain strategy* `IPIfNonMatch` (the default) resolves domains that match no domain rule, so `geoip:ir` applies to them too. `AsIs` is a bit faster but only matches IP rules against raw IPs.

## Proxy chains

*Proxy Chains › New Chain*: add servers from entry to exit. Traffic goes Mac → entry → … → exit → internet. Typical uses:
- reach a server that's blocked in your country through one that isn't (entry inside or near your country, exit abroad)
- hide your real IP from the exit, or get a clean exit IP (for example your own VPS, then a commercial WireGuard)

Fragmenting (if enabled) applies only to the entry hop. Delay tests measure the whole chain.

## Project layout

```
Package.swift
Sources/
  NoXrayCore/        Foundation-only: models, share-link parser/exporter, subscription decoder,
                     Xray config builder (chains, routing, DNS, FinalMask), JSON, geo-tag index
  NoXray/            The app: AppState (orchestration), services (process, system proxy, helper,
                     subscriptions, delay test, traffic, updater, cert pinning) and SwiftUI views
  NoXrayHelper/      The root helper (pf kill switch, Xray launcher, TUN front end and DNS
                     takeover, startup cleanup, system proxy fallback)
Tests/NoXrayCoreTests
scripts/build-app.sh
Resources/AppIcon.png
```

App data lives in `~/Library/Application Support/NoXray/` (`state.json`, downloaded `core/xray`, `assets/*.dat`, and `run/config.json`, which is private to your user).

## Troubleshooting

- **"Xray rejected the configuration"**: the last lines of `xray run -test` are shown. *Logs › Config* shows the generated JSON.
- **"Port 10808 is already in use"**: another proxy client is running. Quit it or change the ports in *Settings › Proxy*.
- **A server shows "needs cert pin"**: its link has `allowInsecure=1`, which current Xray removed. Edit the server and click *Fetch from server* to pin the certificate. If you run an old core, you can enable legacy allowInsecure in *Settings › Anti-censorship* instead.
- **Subscription shows a Clash error**: ask your panel for the v2ray/base64 format (many panels serve it to the default `v2rayN` User-Agent).
- **Nothing happens with the kill switch**: check *Settings › Kill Switch › Helper*. *Reinstall Helper* fixes most problems.
- **TUN mode doesn't start or has no internet**: look for `[tun]` lines in *Logs*. Another VPN or TUN app (Clash, Surge, a full-tunnel WireGuard…) may be holding the routes; quit it. If the interface name is taken, NoXray picks the next free `utunN`, or set one in *Settings › TUN*. The front end's own log is `/private/var/run/noxray/tun.log`.
- **After updating NoXray, TUN mode asks for the password again**: the helper got a new version (1.1 adds TUN mode) and has to be reinstalled once.
