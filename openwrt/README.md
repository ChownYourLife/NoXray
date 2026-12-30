# NoXray for OpenWrt

Single-binary OpenWrt router client embedding NoDelay's custom Xray core (`app/tool/xray_core.env`), a built-in Web UI (`:9090`), and transparent LAN/router proxying via OpenWrt `fw4` (`nftables` TPROXY).

## Requirements

- OpenWrt with `fw4` and `nftables`. The firewall and DNS paths were tested on OpenWrt 25.12.6 in ARMv7 and ARM64 VMs. Older releases have not been retested.
- A build for `arm64` (`aarch64`), `armv7` (`armv7l`), or `amd64` (`x86_64`)
- ~80 MB free flash/overlay space (`~46 MB` binary + `~27 MB` geo files) and ~256+ MB RAM
- Required router packages
  - `kmod-nft-tproxy`
  - `kmod-nft-socket`
  - `ip-full`
  - `ca-bundle`
  - `nftables-json` (installed by default on OpenWrt 23.05+)

## Build

Run these commands from the repository root.

```bash
bash openwrt/build.sh --test
bash openwrt/build.sh arm64 armv7 amd64
GOFLAGS='-bench=.' bash openwrt/build.sh --test
```

`openwrt/build.sh --test` runs `go vet` and `go test -race` against the pinned Xray core overlay. Architecture builds write tarballs to `openwrt/build/noxray-openwrt-<arch>.tar.gz` and OpenWrt packages to `openwrt/build/noxray-<version>-<arch>.ipk` (plus `openwrt/build/noxray-<version>-<arch>.apk` when `apk mkpkg` from `apk-tools` v3 is installed on the build host). Pass `--no-pkg` if you only want the tarball.

You can also run `bash openwrt/package.sh <arm64|armv7|amd64>` directly after a build, or copy `openwrt/package/noxray` into an OpenWrt SDK `package/` tree and build with `make package/noxray/compile V=s`. The optional last command above measures geo index construction and logging on the build host.

## Install on the Router

Check `uname -m` on the router. Substitute your router address, version, and architecture in the ARM64 examples below. Installation restarts NoXray and retains `/etc/noxray/state.json`. Back up that file privately along with the previous package before updating, as it contains credentials. On an older installation the firewall can open during the restart, so pause sensitive traffic first.

### Install from an `.ipk` or `.apk` package

The examples use packages built from this source tree. The original v1.1.3 release on GitHub predates the updater and still labels its `.ipk` files `1.1.0`. Tarball names include only the architecture.

The package registers the `fw4` include script (`/usr/share/noxray/fw4-include.sh`), adds `/etc/noxray/` to `/etc/sysupgrade.conf.d/noxray.conf`, and marks `/etc/noxray/state.json` as a conffile so upgrades preserve your servers and settings.

On OpenWrt with `opkg`:

```bash
scp openwrt/build/noxray-1.1.3-arm64.ipk root@192.168.1.1:/tmp/
ssh root@192.168.1.1 "opkg update && opkg install /tmp/noxray-1.1.3-arm64.ipk"
```

On OpenWrt 25.12+ with `apk`:

```bash
scp openwrt/build/noxray-1.1.3-arm64.apk root@192.168.1.1:/tmp/
ssh root@192.168.1.1 "apk add --allow-untrusted /tmp/noxray-1.1.3-arm64.apk"
```

### Install from a tarball

```bash
scp openwrt/build/noxray-openwrt-arm64.tar.gz root@192.168.1.1:/tmp/

ssh root@192.168.1.1
cd /tmp && tar -xzf noxray-openwrt-arm64.tar.gz
sh arm64/install.sh --install-deps
```

Then open `http://192.168.1.1:9090` (or **Services -> NoXray** in LuCI).

The HTTP UI and API have no login. Restrict port 9090 to trusted management devices in OpenWrt. Keep it off WAN and guest networks. Check pinned mixed proxy ports as well as the main listener.

## Update NoXray from the Web UI

Open **Settings → About & Updates** and select **Check for updates**. NoXray checks the latest stable GitHub release on demand. If the kill switch is on, connect to a proxy first. If you don’t see this section, install a build that includes the updater using the instructions above.

Save any pending changes before choosing **Update now → Install and restart**. NoXray downloads the tarball for your router’s architecture and checks its SHA-256 against GitHub’s asset digest or `SHA256SUMS.txt`. This checks download integrity, not the publisher’s signature. NoXray tests the new binary before replacing the installed one. The proxy connection drops briefly as the service restarts. The page reloads when the new version responds.

The updater keeps `/etc/noxray/state.json`, Tailscale keys and existing geo files. It needs space for the archive in `/tmp` and the new binary alongside the old one. It updates NoXray files directly, so `opkg` or `apk` may still show the previous package version. It does not update OpenWrt firmware.

If the standard OpenWrt service isn’t installed, the binary directory isn’t writable or the release lacks a matching archive or checksum, use **Download from GitHub**. Verify the download before installing it manually.

## Test servers, chains and routes

In **Servers**, click **Ping** to time a direct TCP connection from the router to a saved server port. **Ping all** runs up to four at once. Search or filter first to limit the batch. Cancel stops pending pings. The results stay in the current page and can be sorted by **Lowest direct ping**. The router uses the existing socket bypass mark on OpenWrt, even when connected. Hostnames require a static IP mapping or HTTPS bootstrap DNS. DNS lookup time is excluded. UDP-only servers and disconnected lockdown do not support TCP ping.

**Test delay** sends a web request through the selected config. **Use fastest** still uses this end-to-end delay. A successful direct ping only confirms the port accepted a TCP connection.

The dashboard graph shows up to 60 seconds of proxy and direct traffic. Drag across the graph or focus it and use the arrow keys to inspect a sample. Animations follow the device’s reduced motion setting.

In **Chains**, use **Test delay** beside a chain or **Test all** to measure all chains and groups. The dashboard can also test the selected chain. Each result measures an HTTP request to the configured latency test URL through the ordered hops. Groups sample a member using a fresh instance of the configured balancer, so the member can differ from the live session. A failed request or timeout appears as **Failed**. Tests use up to two isolated processes and leave the active target unchanged.

In **Routing**, select a destination to filter the list or search by name, address or target. The counts summarize rules, not traffic volume. Drag the priority number or use the arrows in the unfiltered list. Click **Add rule** to search the presets or build a custom match. Choose a destination and priority, review the preview and save. An enabled rule matches a listed domain or destination IP and must satisfy the additional filters. **Options** contains regional bypass, ad and QUIC blocking, and domain strategy.

## Tailscale

In **Servers**, click **+ Add server** and choose `tailscale`. Every field is optional: an exit node, an auth key, a Headscale control server address, and a custom MagicDNS suffix if your Headscale server does not use `ts.net`. Save, click **Sign in** beside the server, then open the sign-in page. With an auth key you can skip the page. Click **Details** on a Tailscale server to inspect peers, DERP or direct connection paths, MagicDNS suffix, key expiry, exit-node candidates, or to log out and reset the router's local identity.

- When you connect to this server, internet traffic leaves through the exit node.
- With any other server, your Tailscale devices (`100.64.0.0/10` and your MagicDNS domain, defaulting to `*.ts.net` or your Headscale suffix) stay reachable from the LAN. **Direct** mode turns this off.
- In a chain Tailscale has to be the last server, and its own connection goes through the servers before it. It can't be in a group.
- Tailscale always goes through its relay servers over TCP, so expect more latency than with the official client.
- Only TCP and UDP reach your devices, so `ping` gets no answer. Devices are reachable over IPv4 only.
- There is no delay test for Tailscale servers.

`dnsmasq` drops private addresses in DNS answers, so MagicDNS names do not resolve on the LAN until you allow your domain (replace `ts.net` with your Headscale MagicDNS suffix if customized). The Dashboard **Router health** card flags missing rebind entries, nftables table resets, memory pressure, flow-offloading conflicts, and expiring Tailscale keys.

```sh
uci add_list dhcp.@dnsmasq[0].rebind_domain='ts.net'
uci commit dhcp
/etc/init.d/dnsmasq restart
```

The router's Tailscale keys are in `/etc/noxray/tailscale`. Deleting the server in NoXray deletes its keys. Remove the device in your Tailscale or Headscale account too.

## Prevent unintended WAN traffic

1. Verify local management access on `network.lan.device` before enabling protection. The init script sets `NOXRAY_LAN_DEVICE` from UCI and falls back to `br-lan`. Other routed VLANs and private services on the WAN side can become unreachable.
2. Keep software and hardware flow offloading disabled. [Offloaded flows can skip firewall hooks](https://docs.kernel.org/networking/nf_flowtable.html). Check that other packages do not use routing table 100, policy priority 100, or marks `0x1` and `0xff`.
3. Configure and test a server first. Enable **Kill switch** and **Keep blocking when disconnected** for protection during failures and deliberate disconnects. The kill switch starts disabled on fresh installations. A manual disconnect turns off auto-connect. Reconnecting turns it back on.
4. Choose **Global** for a single proxy or review the **Direct** rules, regional bypasses and pinned ports in **Rules** mode. Direct routes expose the WAN IP to those destinations even with the kill switch enabled. **Direct** mode explicitly uses the WAN.
5. Turn on **Update through the proxy** for each subscription. Its updates then run only while connected and never retry over WAN. With the option off, updates go directly over WAN and show your WAN IP to the subscription server, even while connected. The kill switch overrides this and keeps every update on the proxy.

The S18 boot script installs the configured idle firewall before networking starts. The daemon replaces its own nftables table atomically. During lockdown it blocks ordinary forwarded and router-originated WAN traffic, including DNS on ports 53 and 853. It allows local management, DHCP and IPv6 neighbor discovery. Xray and trusted services using mark `0xff` bypass the output guard. Audit any separate rules that assign that mark, including clock synchronization exceptions. Flushing the entire nftables ruleset removes protection.

### Direct rules during disconnects

With both kill-switch options enabled in **Rules** mode, disconnecting leaves a small Xray configuration running. The dashboard shows **Direct rules only**. Explicit Direct rules retain their order and matching restrictions. Proxy, chain, node and block rules all deny traffic in this state. Unmatched traffic stays blocked. Rule edits take effect while disconnected. Automatic regional bypasses, custom templates and pinned proxy listeners do not open exceptions.

Direct destinations see your WAN address. The disconnected resolver allows A and AAAA queries for eligible Direct domain patterns through **Bootstrap DNS**, even with **Split DNS** off. Use an encrypted bootstrap endpoint when available. It refuses unrelated queries and other record types. IP-only rules do not authorize arbitrary DNS. Source-specific exceptions cannot authorize DNS for every client behind a shared cache. Domain matching depends on sniffing a recognizable hostname. Local names and cached answers may still resolve without granting access to the destination.

For intentional disconnects, leave the NoXray service running and use **Disconnect** in the UI. The service remains enabled at boot. It resumes the saved proxy when auto-connect is on and retries initialization failures every five seconds. With auto-connect off, it restores the disconnected policy. The early startup guard and a stopped daemon cannot evaluate application rules and block ordinary WAN traffic until the routing engine starts.

## DNS and performance

- Keep LAN clients pointed at the router. `dnsmasq` retains local names and caching. While connected, NoXray intercepts TCP and UDP port 53 upstream queries from the router and clients, including requests to private WAN resolvers. Browser or app DoH can choose a different resolver over HTTPS.
- Use a reachable HTTPS endpoint such as `https://8.8.8.8/dns-query` for **Remote DNS**. In Global and Rules modes remote DNS travels through the proxy. This includes TXT, HTTPS and PTR requests via the embedded DoH handler.
- **Bootstrap DNS** resolves proxy hostnames outside the proxy. Use an IP-based HTTPS URL or supply an exact IP mapping in **Static Hosts**. For example, pair `https://free.shecan.ir/dns-query` with the line `free.shecan.ir 178.22.122.100`. The client uses the fixed IP for the connection and verifies the certificate against the hostname. Match the IP family to the query strategy and update the entry if the provider changes its address. A blank field selects `https://1.1.1.1/dns-query`. A plain IP sends unencrypted queries.
- Leave **Split DNS** off to limit direct lookups to proxy hostnames. Turning it on also sends matching direct domains to the bootstrap resolver in Rules mode. Use `UseIPv4` for IPv4-only networks and `UseIP` for working dual stack.
- Disable **Record live Connections** when the connection view is unnecessary. Keep sniffing enabled if domain rules depend on recognizing hostnames from client traffic.

## Verify and recover

Check the service, firewall and policy routes from a trusted LAN session.

```sh
logread -e noxray
nft list table inet noxray
ip -4 rule show
ip -4 route show table 100
nslookup example.org 127.0.0.1
```

Repeat DNS and HTTPS checks from a LAN client. For dual stack also inspect the IPv6 policy rule and table. The built-in leak test samples the proxy exit and DNS resolvers. An empty resolver result is inconclusive. Verify WAN counters separately and test disconnects during a maintenance window.

If an update fails, retain LAN access and reinstall the previous application package. Restore the private state backup with mode `0600` while the service is stopped if the settings changed. Restart NoXray and verify both kill-switch options and the active firewall again.
