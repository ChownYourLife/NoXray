<div align="center">

<img src="app/assets/icon/app_icon.png" width="120" alt="NoXray icon">

# NoXray 🦊

Connect to your NoDelay servers in one tap.
NoXray is a small Xray client made by NoDelay, and it ships with NoDelay's own tuned build of the Xray core.

[![Telegram channel](https://img.shields.io/badge/Telegram-@NodelayVPN-26A5E4?logo=telegram&logoColor=white)](https://t.me/NodelayVPN)
![Platforms](https://img.shields.io/badge/macOS%20·%20Windows%20·%20Linux-supported-3B5BDB)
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
    <td align="center">🇮🇷 The same dashboard in Persian</td>
  </tr>
</table>

## ✨ What it does

- ⚡ Pick a server and press the fox to connect. The menu bar (the tray on Windows and Linux) has the same controls, so you rarely need to open the window.
- 🚀 The Xray core comes from NoDelay's fork, the one our servers run, and it's built into the app. There's nothing else to download or set up.
- 🛡️ With the kill switch on, your traffic stops if the connection drops, so nothing leaves your computer outside the tunnel.
- 🌐 System proxy mode covers apps that follow your proxy settings. TUN mode also catches games, terminal tools and apps that ignore them.
- 🇮🇷 In Rules mode, Iranian sites go direct and everything else goes through the proxy. Switches block ads and keep your local network direct, and you can add your own rules on top.
- 📥 Paste a share link, a subscription or an Xray config to import it. Subscriptions show how much traffic you have left and when they expire, and they update on their own.
- 🏎️ Delay tests measure all your servers at once through Xray itself, and *Use fastest* picks the quickest one.
- 🔗 Proxy chains send your traffic through two or more servers in a row, so the last server never sees your real IP.
- 🧩 It supports VLESS (REALITY, Vision), VMess, Trojan, Shadowsocks, Hysteria2, WireGuard, SOCKS and HTTP.
- 🗣️ The app speaks English and فارسی. You can switch in Settings at any time, and Persian turns the whole layout right to left.
- 🪶 NoXray is built with Flutter, not a web view, so there's no browser engine running in the background.

## 💻 Platforms

| | Platform | Status |
|---|---|---|
| 🍎 | macOS 12 or newer | ✅ System proxy, TUN mode, kill switch, menu bar and open at login |
| 🪟 | Windows | ✅ System proxy, tray and open at login · 🔜 TUN and kill switch |
| 🐧 | Linux (GNOME, KDE) | ✅ System proxy, tray and open at login · 🔜 TUN and kill switch |
| 🤖 | Android | 🔜 Coming soon |
| 📱 | iOS | 🔜 Coming soon |

## 🚀 Get started

1. 📋 Copy your NoDelay link or subscription.
2. 🦊 Open NoXray and press *Import*, or ⇧⌘V.
3. ⚡ Pick a server, or press *Use fastest*, and connect.

If you don't have a subscription yet, our bot [@NodelayVpNBot](https://t.me/NodelayVpNBot) can set you up.

## 🛠️ Build it yourself

You'll need [Flutter](https://flutter.dev), [Go](https://go.dev) and, on macOS, Xcode:

```bash
cd app
bash tool/bootstrap.sh        # once
bash tool/build_macos.sh --install
```

This compiles NoDelay's Xray core from source, puts it inside `NoXray.app` and installs the app in `/Applications`. Building for Windows or Linux, and how the core build works, is covered in [app/README.md](app/README.md).

<sub>The repository root also holds the original SwiftUI macOS app (`Sources/`, built with `scripts/build-app.sh`). The Flutter app replaces it.</sub>

## 💬 FAQ

<details>
<summary>🔒 Is the kill switch safe to turn on?</summary>

Yes. On macOS it installs a small helper the first time, which asks for your password. While it's on, only NoXray's connection can reach the internet. Disconnecting, turning the kill switch off or restarting your Mac lets everything through again. If *Lockdown* is on, blocking continues after you disconnect, until you turn the kill switch off.

If you ever get stuck offline while NoXray isn't running, this clears the block:

```bash
sudo pfctl -a com.apple/400.NoXray -F rules
```
</details>

<details>
<summary>🌐 Websites stopped loading after NoXray quit unexpectedly in TUN mode</summary>

Restart your Mac, or run:

```bash
sudo /Library/PrivilegedHelperTools/io.github.chownyourlife.noxray.helper tun-stop
```
</details>

<details>
<summary>🖥️ Can other apps or devices use NoXray?</summary>

Yes. NoXray runs a local proxy at SOCKS `127.0.0.1:10808` and HTTP `127.0.0.1:10809`. *Dashboard › Copy terminal exports* gives you the lines that point command-line tools at it, and *Allow other devices on the network* lets phones and TVs use your computer as their proxy.
</details>

<div align="center">

Made with 🧡 by NoDelay · Join us on Telegram: [@NodelayVPN](https://t.me/NodelayVPN)

<sub>NoXray's Xray core is licensed under the MPL-2.0. The exact source it was built from is named in `SOURCE.txt`, next to the core inside the app.</sub>

</div>
