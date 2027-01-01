# Troubleshooting NoXray

[راهنمای فارسی](TROUBLESHOOTING.fa.md)

Common issues and fixes across desktop (macOS, Windows, Linux), Android, iOS, and OpenWrt routers.

## iOS VPN

The [IPA from Actions](../app/README.md#ios-vpn) is unsigned. On a physical device, check the provisioning profiles for both Runner and PacketTunnel. Both need the Packet Tunnel capability and the same App Group. A missing or mismatched entitlement can prevent the VPN prompt or keep the extension from reading the configuration.

If the prompt was declined, tap Connect again and allow the VPN configuration. If the tunnel starts and stops immediately, test a single server with the default routing settings and no custom listeners. Reconnect in NoXray after updating routing files. The simulator only supports the interface and profile imports.

## Checking logs first

Inspect the live logs before changing settings so you have the exact error:

- Desktop and Android: open the **Logs** tab in NoXray. Turn on **Access log** in **Settings → Local proxy** only while diagnosing routing or domain rules.
- macOS TUN frontend log: `/private/var/run/noxray/tun.log` (written by `NoXrayHelper`).
- Windows and Linux TUN log: `tun.log` and `tun.err.log` inside NoXray's `run` directory (check **Settings → About → Data folder** for the base path).
- OpenWrt router: run `logread -e noxray` over SSH, or open the **Logs** view in the web UI (`http://<router-ip>:9090`).

## Connection and traffic issues

### Connected, but pages do not load

Right after connecting, NoXray sends one request to your latency test URL (default `https://www.gstatic.com/generate_204`) through the proxy. If that check fails:

1. Test another server with **Test delay** or switch to **Auto**.
2. Check **Routing → Mode**: in **Direct** mode, nothing goes through your server.
3. If an older link has `allowInsecure=1` for a self-signed certificate, NoDelay's Xray core rejects it. Pin the server certificate SHA-256 (`pcs` / **Pinned peer cert SHA-256**) in the server editor instead.
4. Check whether another proxy or VPN is already using port `10808` or `10809`. Change NoXray's ports in **Settings → Local proxy** if needed.

### Auto mode and failover groups

Auto uses Xray's `leastPing` balancer across eligible servers, excluding Tailscale servers, provider notice entries, and servers with unsupported transports. It takes up to the first 32 eligible servers from your subscriptions and manual entries so background health probes stay bounded.

While connected to Auto or a failover group, Xray runs health probes every 1 minute against your latency test URL (`observatory` for `leastPing`, `roundRobin`, and `random`; `burstObservatory` with 3 samples for `leastLoad`). Until the first probe completes, Auto or a group starts on its first eligible server. If that first server is down, NoXray retries the traffic check up to 3 times while the balancer switches over.

If your subscriptions have more than 32 servers and you want specific ones in the failover pool, drag your preferred servers near the top of the list or create a **Group** in **Chains**.

Failover groups keep working while at least one member remains, but a multi-hop sequential chain requires every hop. If a subscription refresh removes a server from a sequential chain, open the chain editor and choose a replacement hop.

### Blank, black, or slow window (GPU / Liquid Glass)

If the desktop window renders blank, black, or drops frames on an older GPU or remote display:

1. Turn on **Plain look** in **Settings → General**.
2. If you cannot reach Settings, launch NoXray from a terminal with `--plain` or set `NOXRAY_PLAIN=1`.

## macOS issues

### "NoXray cannot be opened because the developer cannot be verified"

Release builds without Apple notarization trigger Gatekeeper on first launch. Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to NoXray, or remove the quarantine attribute in Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/NoXray.app
```

### macOS version or helper errors (TUN mode and kill switch)

- NoXray requires macOS 13 (Ventura) or newer because `NoXrayHelper` and the bundled Xray core target macOS 13.0+.
- If TUN mode or the kill switch reports that the helper is unauthorized or outdated, open **Settings → Kill switch** and reinstall the helper (one administrator prompt).
- If internet access stays blocked after a crash with the kill switch on, reopen NoXray and turn the kill switch off, or run `sudo /Library/PrivilegedHelperTools/io.github.chownyourlife.noxray.helper ks-disable` and `tun-stop` in Terminal.

## Windows and Linux issues

### Windows TUN mode fails to start

- Verify `wintun.dll` is inside the `core\` folder next to `noxray.exe` (included in official builds).
- Approve the UAC administrator prompt when connecting in TUN or per-app mode.
- On Windows, the kill switch runs only inside TUN mode (`autoSystemWfpBlockLeak`) and ends when NoXray exits.

### Linux tray icon missing or TUN prompt fails

- Install `libayatana-appindicator3-1` (`sudo apt install libayatana-appindicator3-1` on Debian/Ubuntu) if the app fails to start or the tray icon is missing.
- System proxy automation supports GNOME (`gsettings`) and KDE (`kwriteconfig5`/`kwriteconfig6`). On other window managers, use **Manual** mode and point apps at `127.0.0.1:10808` (SOCKS5) or `127.0.0.1:10809` (HTTP), or use **TUN** mode.
- TUN mode requires `pkexec` and a running polkit authentication agent. DNS redirection in Linux TUN mode requires `systemd-resolved` (`resolvectl`).
- Screen QR capture on Linux needs `grim` (Wayland), `gnome-screenshot`, `spectacle`, `import`, or `scrot`. Importing a QR image file works without those tools.

## Android issues

### In-app kill switch vs. Android Always-On VPN lockdown

NoXray's kill switch and Android's Always-On lockdown are separate mechanisms:

- In-app kill switch (**Keep blocking when disconnected**): disconnecting stops Xray while keeping NoXray's VPN interface open with nothing behind it (status shows **Blocking**). This holds only while `NoXrayVpnService` stays alive. Revoking the VPN in Android settings, starting another VPN, or force-stopping NoXray tears down the tunnel and restores normal network access.
- Android system Always-On VPN with **Block connections without VPN**: configured in **Android Settings → Network & internet → VPN → NoXray (gear icon)**. Android enforces this at the OS level across force-stops and reboots, blocking non-VPN traffic even when NoXray is stopped. Enabling **Block connections without VPN** can conflict with per-app bypass lists on some Android versions.

### Per-app mode ("Only selected apps") stopped working

If every app chosen in **Only selected apps** mode was later uninstalled, NoXray will not silently broaden the VPN to every app on the phone. Open **Routing → Apps** and select at least one installed app, or switch back to **All apps**.

### Quick Settings tile, widget, or start on boot does not connect

Background triggers reuse the last saved connection settings (`last-start.json`). Open NoXray, connect once normally, and accept the Android VPN permission prompt. For start-on-boot or Tasker intents, turn on those toggles in **Settings → General**.

## OpenWrt router recovery

### Verifying firewall, routes, and DNS

Connect to the router over SSH on the LAN interface (`br-lan` by default) and run:

```sh
logread -e noxray
nft list table inet noxray
ip -4 rule show
ip -4 route show table 100
nslookup example.org 127.0.0.1
```

For dual-stack networks, also check `ip -6 rule show` and `ip -6 route show table 100`.

### Recovering from a bad update, lost internet, or locked-out firewall

1. Stop NoXray from LAN SSH to restore plain router networking:
   ```sh
   /etc/init.d/noxray stop
   nft delete table inet noxray 2>/dev/null || true
   ```
2. Disable boot lockdown while troubleshooting:
   ```sh
   /etc/init.d/noxray disable
   ```
3. Check common conflicts:
   - Turn off OpenWrt software and hardware flow offloading; offloaded flows bypass `nftables` TPROXY hooks.
   - Make sure no other package uses routing table `100`, policy rule priority `100`, or packet marks `0x1` and `0xff`.
   - If Tailscale `*.ts.net` names do not resolve on LAN clients, allow DNS rebinding for that domain in `dnsmasq`:
     ```sh
     uci add_list dhcp.@dnsmasq[0].rebind_domain='ts.net'
     uci commit dhcp
     /etc/init.d/dnsmasq restart
     ```
4. Restore a state backup: stop the service, copy your backup to `/etc/noxray/state.json`, set permissions with `chmod 600 /etc/noxray/state.json`, and run `/etc/init.d/noxray start`.
5. Keep the previous OpenWrt package or tarball on hand before upgrading so you can reinstall it over LAN if an update fails.

## Tailscale issues

- Sign-in required: if you add a Tailscale server without an auth key, complete sign-in through the browser URL shown by NoXray before sending traffic through it.
- No internet through a Tailscale server: without a configured online exit node, NoXray refuses public internet addresses on the Tailscale outbound so traffic does not leak directly.
- Excluded from Auto and Groups: one Tailscale device identity cannot run inside multiple concurrent Xray instances, so Tailscale servers cannot be added to Auto, failover groups, or delay tests. Use a Tailscale server directly or as the final hop of a sequential chain.
