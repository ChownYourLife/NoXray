<div align="center">

<img src="app/assets/icon/app_icon.png" width="120" alt="NoXray icon">

# NoXray 🦊

**Fast, private internet, one tap away.**
A lightweight Xray client by **NoDelay**, powered by our own custom-tuned Xray core.

[![Telegram channel](https://img.shields.io/badge/Telegram-@NodelayVPN-26A5E4?logo=telegram&logoColor=white)](https://t.me/NodelayVPN)
![Platforms](https://img.shields.io/badge/macOS%20·%20Windows%20·%20Linux-supported-3B5BDB)
![Languages](https://img.shields.io/badge/languages-English%20·%20Persian-F08C00)

📣 **News, updates and support: [t.me/NodelayVPN](https://t.me/NodelayVPN)**

</div>

---

## 📸 A quick look

<p align="center">
  <img src="docs/screenshots/dashboard-en.png" width="860" alt="NoXray dashboard">
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/routing-en.png" alt="Routing"></td>
    <td width="50%"><img src="docs/screenshots/dashboard-fa.png" alt="NoXray in Persian, right to left"></td>
  </tr>
  <tr>
    <td align="center">🧭 Smart routing in a few switches</td>
    <td align="center">🇮🇷 Fully in Persian, right to left</td>
  </tr>
</table>

## ✨ Why NoXray

- ⚡ **One-tap connect.** Pick a server, press the fox, you're protected. The menu bar (or tray) keeps everything a click away.
- 🚀 **NoDelay's custom-tuned core.** NoXray ships the same tuned Xray build that runs on NoDelay's servers, built from source and bundled in the app. Nothing to download, nothing to set up.
- 🛡️ **Kill switch.** If the connection drops, your traffic stops instead of leaking out unprotected.
- 🌐 **Covers every app.** System proxy for everyday apps, TUN mode for games, terminals and stubborn apps that ignore proxies.
- 🇮🇷 **Iran-ready routing.** Iranian sites go direct, everything else goes through the proxy. Block ads, bypass your local network and add your own rules with a few switches.
- 📥 **Import anything.** Paste a link, a subscription or a config and you're done. Subscriptions show remaining traffic and expiry, and keep themselves up to date.
- 🏎️ **Find the fastest server.** Real delay tests across all your servers, then *Use fastest* in one click.
- 🔗 **Proxy chains.** Route through two or more servers for an extra layer of privacy.
- 🧩 **All the major protocols.** VLESS (REALITY, Vision), VMess, Trojan, Shadowsocks, Hysteria2, WireGuard, SOCKS and HTTP.
- 🗣️ **English and فارسی.** Switch languages any time in Settings; Persian flips the whole app to right-to-left.
- 🪶 **Light and native-fast.** No browser engine inside, just a small, quick app.

## 💻 Platforms

| | Platform | Status |
|---|---|---|
| 🍎 | **macOS** 12+ | ✅ Everything: system proxy, TUN mode, kill switch, menu bar, open at login |
| 🪟 | **Windows** | ✅ System proxy, tray, open at login · 🔜 TUN and kill switch |
| 🐧 | **Linux** (GNOME, KDE) | ✅ System proxy, tray, open at login · 🔜 TUN and kill switch |
| 🤖 | **Android** | 🔜 Coming soon |
| 📱 | **iOS** | 🔜 Coming soon |

## 🚀 Get started

1. 📋 Copy your NoDelay link or subscription.
2. 🦊 Open NoXray and press **Import** (or **⇧⌘V**).
3. ⚡ Pick a server (or **Use fastest**) and connect.

No subscription yet? Get one from our bot, [@NodelayVpNBot](https://t.me/NodelayVpNBot).

## 🛠️ Build it yourself

You'll need [Flutter](https://flutter.dev), [Go](https://go.dev) and Xcode (on macOS):

```bash
cd app
bash tool/bootstrap.sh        # once
bash tool/build_macos.sh --install
```

That builds NoDelay's Xray core from source, packs it into `NoXray.app` and installs it to `/Applications`. Windows, Linux and the details of the core build are in [app/README.md](app/README.md).

<sub>The repository root also holds the original SwiftUI macOS app (`Sources/`, built with `scripts/build-app.sh`), which the Flutter app replaces.</sub>

## 💬 FAQ

<details>
<summary>🔒 Is the kill switch safe to turn on?</summary>

Yes. On macOS it installs a small helper once (you'll be asked for your password). While it's on, only NoXray's connection can reach the internet. Disconnecting, turning it off or restarting your Mac puts everything back to normal (with *Lockdown* on, it keeps blocking until you turn the kill switch off).

If you're ever stuck offline while NoXray isn't running, this clears it:

```bash
sudo pfctl -a com.apple/400.NoXray -F rules
```
</details>

<details>
<summary>🌐 Websites stopped loading after NoXray quit unexpectedly in TUN mode</summary>

Restarting your Mac fixes it, or run:

```bash
sudo /Library/PrivilegedHelperTools/io.github.chownyourlife.noxray.helper tun-stop
```
</details>

<details>
<summary>⚠️ A server says "needs cert pin"</summary>

Its link asks to skip certificate checks, which our core doesn't allow for your safety. Open the server, fetch its certificate, and you're good to go.
</details>

<details>
<summary>🖥️ Can other apps or devices use NoXray?</summary>

Yes. NoXray runs a local proxy (SOCKS `127.0.0.1:10808`, HTTP `127.0.0.1:10809`). *Dashboard › Copy terminal exports* sets up command-line tools, and *Allow other devices on the network* lets phones and TVs use your computer as a proxy.
</details>

---

<div align="center">

Made with 🧡 by **NoDelay** · Join us on Telegram: **[@NodelayVPN](https://t.me/NodelayVPN)**

<sub>NoXray's Xray core is licensed under the MPL-2.0; the exact source it was built from is named in `SOURCE.txt` next to the core inside the app.</sub>

</div>
