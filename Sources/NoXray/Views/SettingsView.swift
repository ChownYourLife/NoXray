import AppKit
import SwiftUI
import NoXrayCore

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            ProxySettingsPane().tabItem { Label("Proxy", systemImage: "network") }
            TunSettingsPane().tabItem { Label("TUN", systemImage: "point.3.connected.trianglepath.dotted") }
            KillSwitchSettingsPane().tabItem { Label("Kill Switch", systemImage: "lock.shield") }
            DNSSettingsPane().tabItem { Label("DNS", systemImage: "globe") }
            AntiCensorshipSettings().tabItem { Label("Anti-censorship", systemImage: "wand.and.stars") }
            CoreSettingsPane().tabItem { Label("Core", systemImage: "cpu") }
        }
        .padding(.top, 8)
        .navigationTitle("Settings")
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject var state: AppState
    @AppStorage("hideWindowOnLaunch") private var hideWindowOnLaunch = false

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch NoXray at login", isOn: Binding(get: { state.launchAtLogin }, set: { state.setLaunchAtLogin($0) }))
                Toggle("Connect when NoXray starts", isOn: $state.store.settings.autoConnectOnLaunch)
                Toggle("Start hidden in the menu bar", isOn: $hideWindowOnLaunch)
                Toggle("Reconnect automatically if Xray crashes", isOn: $state.store.settings.autoReconnect)
            }
            Section {
                TextField("Default User-Agent", text: $state.store.settings.subscriptionUserAgent)
                Toggle("Update subscriptions through the proxy while connected", isOn: $state.store.settings.updateSubscriptionsViaProxy)
            } header: {
                Text("Subscriptions")
            } footer: {
                Text("Going through the proxy helps when your provider's domain is filtered. With the kill switch on, updates only work while connected.")
            }
            Section {
                TextField("Test URL", text: $state.store.settings.latencyTestURL)
                Stepper("Timeout: \(state.store.settings.latencyTimeout) s", value: $state.store.settings.latencyTimeout, in: 2...20)
            } header: {
                Text("Delay test")
            } footer: {
                Text("Real delay = time for one request to this URL through the server, including the handshake.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct ProxySettingsPane: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Form {
            Section("Local ports") {
                TextField("SOCKS5 port", value: $state.store.settings.inbound.socksPort, format: .number.grouping(.never))
                TextField("HTTP port", value: $state.store.settings.inbound.httpPort, format: .number.grouping(.never))
                Toggle("Allow other devices on the LAN to use this proxy", isOn: $state.store.settings.inbound.allowLAN)
                Toggle("Sniff domains (better routing for apps that send IPs)", isOn: $state.store.settings.inbound.sniffing)
            }
            Section {
                Toggle("Set the macOS system proxy while connected", isOn: Binding(
                    get: { state.store.settings.captureMode == .systemProxy },
                    set: { value in Task { await state.setCaptureMode(value ? .systemProxy : .manual) } }))
                    .disabled(state.store.settings.tun.enabled)
                Toggle("Also set the SOCKS proxy", isOn: $state.store.settings.systemProxy.setSOCKS)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Bypass (comma separated)").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $state.store.settings.systemProxy.bypass)
                        .font(.system(.callout, design: .monospaced))
                        .frame(minHeight: 60)
                }
            } header: {
                Text("System proxy")
            } footer: {
                Text(state.store.settings.tun.enabled
                     ? "TUN mode is on, so the system proxy isn't used. Turn TUN off in the TUN tab to use it again."
                     : "Browsers and most apps follow the system proxy. Apps that ignore it (some games, CLI tools) go direct — or are blocked when the kill switch is on. TUN mode catches those too.")
            }
            Section("Xray log") {
                Picker("Level", selection: $state.store.settings.inbound.logLevel) {
                    ForEach(["debug", "info", "warning", "error", "none"], id: \.self) { Text($0).tag($0) }
                }
                Toggle("Access log (every connection)", isOn: $state.store.settings.inbound.accessLog)
            }
        }
        .formStyle(.grouped)
    }
}

private struct TunSettingsPane: View {
    @EnvironmentObject var state: AppState
    private let resetCommand = "sudo \(Paths.helperInstallPath) tun-stop"

    var body: some View {
        Form {
            Section {
                Toggle("Enable TUN mode", isOn: Binding(
                    get: { state.store.settings.captureMode == .tun },
                    set: { value in Task { await state.setCaptureMode(value ? .tun : .systemProxy) } }))
                    .disabled(state.status.isTransitioning)
                LabeledContent("Status", value: statusText)
            } header: {
                Text("TUN mode")
            } footer: {
                Text("Captures every app's IPv4 traffic with a virtual network interface — including apps that ignore the system proxy, like games, Terminal tools and updaters — and answers the Mac's DNS queries through Xray, so nothing resolves through your ISP. Your routing rules apply as usual; app (process) rules don't, because the traffic arrives from the TUN. IPv6 isn't captured: Xray hands apps IPv4 addresses only, and the kill switch blocks any IPv6 that's left.")
            }

            Section {
                TextField("MTU", value: $state.store.settings.tun.mtu, format: .number.grouping(.never))
                TextField("Interface", text: $state.store.settings.tun.interfaceName, prompt: Text("utun217"))
                if !TunSettings.isValidInterfaceName(state.store.settings.tun.interfaceName) {
                    Text("Must be utun followed by a number, e.g. utun217.").font(.caption).foregroundStyle(.orange)
                }
                TextField("Bootstrap DNS", text: $state.store.settings.tun.bootstrapDNS,
                          prompt: Text("Automatic (your network's DNS)"))
            } header: {
                Text("Advanced")
            } footer: {
                Text("MTU 1500 suits most networks (1280–9000). Bootstrap DNS servers look up your servers' own addresses outside the tunnel; leave it empty to use your network's DNS, as the system proxy mode does.")
            }

            Section {
                LabeledContent("Protected copy", value: state.tunCoreVersion.map { "Xray v\($0)" } ?? "Not installed")
                LabeledContent("App's core", value: state.core?.version.map { "Xray v\($0)" } ?? "—")
                HStack {
                    Button(state.tunCoreVersion == nil ? "Install…" : "Update from App's Core…") {
                        Task { await state.updateProtectedCore() }
                    }
                    .disabled(state.core == nil)
                    if let protected = state.tunCoreVersion, let current = state.core?.version, protected != current {
                        Text("Versions differ").font(.caption).foregroundStyle(.orange)
                    }
                }
            } header: {
                Text("TUN core")
            } footer: {
                Text("Creating the interface needs root, so TUN mode's front end runs as root: a root-owned copy of Xray in /Library/Application Support/NoXrayHelper with a fixed config the helper writes itself (TUN → local SOCKS → your Xray). Nothing your user account can change ever runs as root. Installing or updating the copy asks for your password.")
            }

            Section {
                HStack {
                    Text(resetCommand).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    Spacer()
                    Button("Copy") { Pasteboard.copy(resetCommand) }
                }
            } header: {
                Text("Emergency reset")
            } footer: {
                Text("If websites stop resolving after NoXray quit unexpectedly, opening NoXray fixes it; so does restarting the Mac. Without either, this command stops TUN mode and puts your DNS settings back.")
            }
        }
        .formStyle(.grouped)
    }

    private var statusText: String {
        if state.tunRunning, let interface = state.tunInterface {
            return "Running on \(interface) · DNS → \(TunFrontend.dnsAddress)"
        }
        if state.store.settings.tun.enabled {
            return state.status.isOn ? "Starting…" : "Starts when you connect"
        }
        return "Off"
    }
}

private struct KillSwitchSettingsPane: View {
    @EnvironmentObject var state: AppState
    private let resetCommand = "sudo pfctl -a com.apple/400.NoXray -F rules"

    var body: some View {
        Form {
            Section {
                Toggle("Enable kill switch", isOn: Binding(
                    get: { state.store.settings.killSwitch.enabled },
                    set: { value in Task { await state.setKillSwitch(value) } }))
                Toggle("Allow local network (printers, AirDrop, router)", isOn: $state.store.settings.killSwitch.allowLAN)
                Toggle("Allow system DNS (needed if server addresses are domains)", isOn: $state.store.settings.killSwitch.allowDNS)
                Toggle("Keep blocking after I disconnect (lockdown)", isOn: $state.store.settings.killSwitch.keepOnDisconnect)
            } header: {
                Text("Kill switch")
            } footer: {
                Text("Uses the macOS packet filter (pf). While connected, only Xray itself may talk to the internet, so nothing leaks around the proxy — not even if Xray crashes. Direct rules (e.g. Iranian sites) keep working because Xray sends them. Status: \(state.killSwitchEngaged ? "engaged" : "not engaged").")
            }

            Section {
                LabeledContent("Helper", value: state.helperState.title)
                HStack {
                    Button(state.helperState == .notInstalled ? "Install Helper…" : "Reinstall Helper…") {
                        Task { await state.installHelper() }
                    }
                    Button("Remove Helper…") { Task { await state.uninstallHelper() } }
                        .disabled(state.helperState == .notInstalled)
                }
            } header: {
                Text("Privileged helper")
            } footer: {
                Text("A tiny tool installed once with your admin password (/Library/PrivilegedHelperTools) and allowed through /etc/sudoers.d/noxray. It can only load or remove NoXray's firewall rules, start Xray as you, run TUN mode's protected Xray copy, point the system DNS at the TUN (and back), and set the system proxy.")
            }

            Section {
                HStack {
                    Text(resetCommand).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    Spacer()
                    Button("Copy") { Pasteboard.copy(resetCommand) }
                }
            } header: {
                Text("Emergency reset")
            } footer: {
                Text("If you ever end up without internet while NoXray isn't running, paste this into Terminal. Restarting the Mac also clears the rules.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct DNSSettingsPane: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Form {
            Section {
                TextField("Remote DNS", text: $state.store.settings.dns.remoteServer, prompt: Text("https://1.1.1.1/dns-query"))
                TextField("Direct DNS", text: $state.store.settings.dns.directServer, prompt: Text("localhost"))
                Picker("Query strategy", selection: $state.store.settings.dns.queryStrategy) {
                    Text("IPv4 only").tag("UseIPv4")
                    Text("IPv4 and IPv6").tag("UseIP")
                    Text("IPv6 only").tag("UseIPv6")
                }
            } header: {
                Text("Servers")
            } footer: {
                Text("Remote DNS is queried through the proxy (DoH avoids poisoned answers). Direct DNS resolves bypassed domains such as Iranian sites; “localhost” uses the Mac's own resolver.")
            }
            Section {
                TextEditor(text: $state.store.settings.dns.hosts)
                    .font(.system(.callout, design: .monospaced))
                    .frame(minHeight: 100)
            } header: {
                Text("Hosts")
            } footer: {
                Text("One per line: “domain address”. Example: example.com 1.2.3.4")
            }
        }
        .formStyle(.grouped)
    }
}

private struct AntiCensorshipSettings: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Form {
            Section {
                Toggle("Fragment the TLS ClientHello", isOn: $state.store.settings.fragment.enabled)
                TextField("Packets", text: $state.store.settings.fragment.packets, prompt: Text("tlshello"))
                TextField("Lengths (bytes)", text: $state.store.settings.fragment.lengths, prompt: Text("100-200"))
                TextField("Delays (ms)", text: $state.store.settings.fragment.delays, prompt: Text("10-20"))
            } header: {
                Text("Fragment")
            } footer: {
                Text("Splits the first TLS packet so SNI-based filters can't read it. Applies to the first hop of TLS/REALITY servers (Xray FinalMask). Helps with direct, non-CDN servers that get throttled.")
            }
            Section {
                Toggle("Enable Mux", isOn: $state.store.settings.mux.enabled)
                Stepper("Concurrency: \(state.store.settings.mux.concurrency)", value: $state.store.settings.mux.concurrency, in: 1...128)
                Stepper("XUDP concurrency: \(state.store.settings.mux.xudpConcurrency)", value: $state.store.settings.mux.xudpConcurrency, in: 1...1024)
                Picker("UDP 443 over XUDP", selection: $state.store.settings.mux.xudpProxyUDP443) {
                    Text("Reject").tag("reject")
                    Text("Allow").tag("allow")
                    Text("Skip").tag("skip")
                }
            } header: {
                Text("Mux")
            } footer: {
                Text("Reuses one connection for many streams. Not used with XTLS Vision, XHTTP or mKCP.")
            }
            Section {
                Toggle("Emit allowInsecure for links that request it", isOn: $state.store.settings.legacyAllowInsecure)
            } header: {
                Text("Compatibility")
            } footer: {
                Text("Only for old Xray cores. Current cores removed allowInsecure — pin the certificate in the server editor instead.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct CoreSettingsPane: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Form {
            Section {
                LabeledContent("Binary", value: state.core?.path ?? "Not found")
                LabeledContent("Version", value: state.core?.version ?? "—")
                HStack {
                    Button(state.core == nil ? "Download Xray" : "Update Xray") { Task { await state.updateCore() } }
                        .disabled(state.activity != nil)
                    Button("Choose Binary…") { chooseBinary() }
                    if !state.store.settings.xrayPath.isEmpty {
                        Button("Use Automatic") {
                            state.store.settings.xrayPath = ""
                            Task { await state.refreshCoreInfo() }
                        }
                    }
                    if let activity = state.activity {
                        ProgressView().controlSize(.small)
                        Text(activity).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle("Include pre-releases", isOn: $state.store.settings.includePrereleaseCores)
            } header: {
                Text("Xray core")
            } footer: {
                Text("Downloads come from github.com/XTLS/Xray-core and are checked against the release's SHA-256 digest. While connected, downloads go through the proxy.")
            }
            Section {
                Picker("Source", selection: $state.store.settings.geoSource) {
                    ForEach(GeoSource.allCases) { source in Text(source.title).tag(source) }
                }
                HStack {
                    Button("Update Geo Files") { Task { await state.updateGeoFiles() } }
                        .disabled(state.activity != nil)
                    Text(CoreLocator.assetsPresent ? "geoip.dat and geosite.dat present" : "Geo files missing")
                        .font(.caption)
                        .foregroundStyle(CoreLocator.assetsPresent ? Color.secondary : Color.orange)
                }
            } header: {
                Text("Routing data (geoip / geosite)")
            } footer: {
                Text("Chocolate4U's files are tuned for Iran (domestic sites, Iranian ad networks). NoXray adapts its built-in rules to whatever tags your files contain.")
            }
            Section {
                Button("Open Data Folder") { NSWorkspace.shared.open(Paths.appSupport) }
            }
        }
        .formStyle(.grouped)
    }

    private func chooseBinary() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose an xray executable"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        state.store.settings.xrayPath = url.path
        Task { await state.refreshCoreInfo() }
    }
}
