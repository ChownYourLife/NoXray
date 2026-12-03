import SwiftUI
import NoXrayCore

struct NodeEditor: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var node: Node
    @State private var errorMessage: String?
    @State private var fetchingPin = false
    let isNew: Bool

    init(node: Node, isNew: Bool) {
        _node = State(initialValue: node)
        self.isNew = isNew
    }

    static let fingerprints = ["chrome", "firefox", "safari", "ios", "android", "edge", "360", "qq", "random", "randomized"]
    static let ssMethods = ["aes-128-gcm", "aes-256-gcm", "chacha20-ietf-poly1305", "xchacha20-ietf-poly1305",
                            "2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm", "2022-blake3-chacha20-poly1305", "none"]
    static let vmessSecurities = ["auto", "aes-128-gcm", "chacha20-poly1305", "none", "zero"]
    static let networks: [(String, String)] = [("tcp", "RAW (TCP)"), ("ws", "WebSocket"), ("grpc", "gRPC"),
                                               ("httpupgrade", "HTTPUpgrade"), ("xhttp", "XHTTP"), ("kcp", "mKCP")]

    var body: some View {
        VStack(spacing: 0) {
            Form {
                serverSection
                protocolSection
                if usesStreamSettings {
                    transportSection
                    securitySection
                }
                if node.proto != .custom {
                    Section {
                        DisclosureGroup("FinalMask (advanced)") {
                            Text("JSON for streamSettings.finalmask, e.g. from an fm= link parameter. Leave empty normally.")
                                .font(.caption).foregroundStyle(.secondary)
                            CodeEditor(text: $node.finalmaskJSON, minHeight: 70)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack(alignment: .center) {
                if let message = errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.caption)
                        .lineLimit(3)
                        .textSelection(.enabled)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add Server" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 580, height: 680)
    }

    private var usesStreamSettings: Bool {
        [.vless, .vmess, .trojan].contains(node.proto)
    }

    // MARK: Sections

    private var serverSection: some View {
        Section("Server") {
            TextField("Name", text: $node.name, prompt: Text("My server"))
            Picker("Protocol", selection: $node.proto) {
                ForEach(ProxyProtocol.allCases) { proto in Text(proto.displayName).tag(proto) }
            }
            .disabled(!isNew)
            if node.proto != .custom {
                TextField("Address", text: $node.address, prompt: Text("example.com or 1.2.3.4"))
                TextField("Port", value: $node.port, format: .number.grouping(.never))
            }
        }
    }

    @ViewBuilder
    private var protocolSection: some View {
        switch node.proto {
        case .vless:
            Section("VLESS") {
                TextField("User ID (UUID)", text: $node.uuid)
                Picker("Flow", selection: $node.flow) {
                    Text("None").tag("")
                    Text("xtls-rprx-vision").tag("xtls-rprx-vision")
                    Text("xtls-rprx-vision-udp443").tag("xtls-rprx-vision-udp443")
                }
                TextField("Encryption", text: $node.encryption, prompt: Text("none"))
            }
        case .vmess:
            Section("VMess") {
                TextField("User ID (UUID)", text: $node.uuid)
                Picker("Security", selection: $node.method) {
                    ForEach(Self.vmessSecurities, id: \.self) { Text($0).tag($0) }
                }
            }
        case .trojan:
            Section("Trojan") {
                TextField("Password", text: $node.password)
            }
        case .shadowsocks:
            Section("Shadowsocks") {
                Picker("Method", selection: $node.method) {
                    ForEach(Self.ssMethods, id: \.self) { Text($0).tag($0) }
                }
                TextField("Password", text: $node.password)
            }
        case .socks, .http:
            Section("Authentication (optional)") {
                TextField("Username", text: $node.username)
                TextField("Password", text: $node.password)
            }
        case .hysteria2:
            hysteriaSection
        case .wireguard:
            Section("WireGuard") {
                TextField("Private key", text: $node.wireguard.secretKey)
                TextField("Peer public key", text: $node.wireguard.publicKey)
                TextField("Pre-shared key", text: $node.wireguard.preSharedKey, prompt: Text("optional"))
                TextField("Addresses", text: $node.wireguard.addresses, prompt: Text("172.16.0.2/32, fd01::2/128"))
                TextField("Reserved", text: $node.wireguard.reserved, prompt: Text("optional, e.g. 12,34,56"))
                TextField("MTU", value: $node.wireguard.mtu, format: .number.grouping(.never))
                TextField("Keep-alive (s)", value: $node.wireguard.keepAlive, format: .number.grouping(.never))
            }
        case .custom:
            Section {
                CodeEditor(text: $node.customJSON, minHeight: 260)
            } header: {
                Text("Xray JSON")
            } footer: {
                Text("Paste one outbound, an array of outbounds, or a whole Xray config. The outbound tagged “proxy” (or the first non-direct one) is used; outbounds it dials through (dialerProxy / proxySettings) are kept.")
            }
        }
    }

    private var hysteriaSection: some View {
        Section("Hysteria2") {
            TextField("Auth / password", text: $node.password)
            TextField("SNI", text: $node.tls.sni, prompt: Text("defaults to the address"))
            Picker("Obfuscation", selection: $node.hysteria.obfsType) {
                Text("None").tag("")
                Text("Salamander").tag("salamander")
            }
            if node.hysteria.obfsType == "salamander" {
                TextField("Obfuscation password", text: $node.hysteria.obfsPassword)
            }
            TextField("Port hopping", text: $node.hysteria.hopPorts, prompt: Text("e.g. 20000-50000"))
            TextField("Hop interval (s)", value: $node.hysteria.hopInterval, format: .number.grouping(.never))
            TextField("Upload Mbps", value: $node.hysteria.upMbps, format: .number.grouping(.never))
            TextField("Download Mbps", value: $node.hysteria.downMbps, format: .number.grouping(.never))
            TextField("Pinned cert SHA-256", text: $node.tls.pinnedPeerCertSha256, prompt: Text("hex, comma separated"))
            if node.tls.allowInsecure && node.tls.pinnedPeerCertSha256.isEmpty {
                insecureNote
            }
        }
    }

    private var transportSection: some View {
        Section("Transport") {
            Picker("Network", selection: Binding(
                get: { TransportSettings.normalize(node.transport.network) },
                set: { node.transport.network = $0 })) {
                ForEach(Self.networks.indices, id: \.self) { index in
                    Text(Self.networks[index].1).tag(Self.networks[index].0)
                }
            }
            if let reason = node.unsupportedReason {
                Text(reason).foregroundStyle(.orange).font(.caption)
            }
            switch TransportSettings.normalize(node.transport.network) {
            case "tcp":
                Picker("Header", selection: $node.transport.headerType) {
                    Text("None").tag("none")
                    Text("HTTP").tag("http")
                }
                if node.transport.headerType == "http" {
                    TextField("Host", text: $node.transport.host)
                    TextField("Path", text: $node.transport.path, prompt: Text("/"))
                }
            case "ws", "httpupgrade":
                TextField("Host", text: $node.transport.host)
                TextField("Path", text: $node.transport.path, prompt: Text("/"))
            case "grpc":
                TextField("Service name", text: $node.transport.serviceName)
                Toggle("Multi mode", isOn: $node.transport.grpcMultiMode)
                TextField("Authority", text: $node.transport.authority, prompt: Text("optional"))
            case "xhttp":
                TextField("Host", text: $node.transport.host)
                TextField("Path", text: $node.transport.path, prompt: Text("/"))
                Picker("Mode", selection: $node.transport.xhttpMode) {
                    Text("Auto").tag("")
                    Text("auto").tag("auto")
                    Text("packet-up").tag("packet-up")
                    Text("stream-up").tag("stream-up")
                    Text("stream-one").tag("stream-one")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Extra (JSON, optional)").font(.caption).foregroundStyle(.secondary)
                    CodeEditor(text: $node.transport.xhttpExtra, minHeight: 60)
                }
            case "kcp":
                Picker("Header (legacy)", selection: $node.transport.headerType) {
                    ForEach(["none", "srtp", "utp", "wechat-video", "dtls", "wireguard", "dns"], id: \.self) { Text($0).tag($0) }
                }
                TextField("Seed (legacy)", text: $node.transport.kcpSeed)
                TextField("MTU", value: $node.transport.kcpMTU, format: .number.grouping(.never))
                TextField("TTI", value: $node.transport.kcpTTI, format: .number.grouping(.never))
            default:
                EmptyView()
            }
        }
    }

    private var securitySection: some View {
        Section("Security") {
            Picker("Security", selection: $node.tls.security) {
                Text("None").tag("none")
                Text("TLS").tag("tls")
                Text("REALITY").tag("reality")
            }
            .pickerStyle(.segmented)
            if node.tls.security == "tls" || node.tls.security == "reality" {
                TextField("SNI", text: $node.tls.sni, prompt: Text("server name"))
                Picker("Fingerprint", selection: $node.tls.fingerprint) {
                    Text("Default (chrome)").tag("")
                    ForEach(Self.fingerprints, id: \.self) { Text($0).tag($0) }
                }
            }
            if node.tls.security == "tls" {
                TextField("ALPN", text: $node.tls.alpn, prompt: Text("h2,http/1.1"))
                HStack {
                    TextField("Pinned cert SHA-256", text: $node.tls.pinnedPeerCertSha256, prompt: Text("hex, comma separated"))
                    Button(fetchingPin ? "Fetching…" : "Fetch from server") { fetchPin() }
                        .disabled(fetchingPin || node.address.isEmpty)
                }
                TextField("Verify cert name", text: $node.tls.verifyPeerCertByName, prompt: Text("optional"))
                TextField("ECH config", text: $node.tls.echConfigList, prompt: Text("optional"))
                if node.tls.allowInsecure && node.tls.pinnedPeerCertSha256.isEmpty {
                    insecureNote
                }
            }
            if node.tls.security == "reality" {
                TextField("Public key (pbk)", text: $node.tls.realityPublicKey)
                TextField("Short ID", text: $node.tls.realityShortId)
                TextField("SpiderX", text: $node.tls.realitySpiderX, prompt: Text("optional"))
                TextField("ML-DSA-65 verify key", text: $node.tls.realityMldsa65Verify, prompt: Text("optional"))
            }
        }
    }

    private var insecureNote: some View {
        Text("This link asked to skip certificate verification (allowInsecure). Current Xray-core removed that option, so pin the server's certificate instead (“Fetch from server”), or enable legacy allowInsecure in Settings › Anti-censorship if you run an old core.")
            .font(.caption)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Actions

    private func fetchPin() {
        fetchingPin = true
        errorMessage = nil
        let snapshot = node
        Task { @MainActor in
            defer { fetchingPin = false }
            do {
                node.tls.pinnedPeerCertSha256 = try await state.fetchCertificatePin(for: snapshot)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func save() {
        var candidate = node
        candidate.name = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
        candidate.address = candidate.address.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.proto == .custom {
            do {
                let outbounds = try CustomConfig.outbounds(from: candidate.customJSON)
                guard let index = CustomConfig.mainOutboundIndex(outbounds) else {
                    errorMessage = "No proxy outbound found in the JSON."
                    return
                }
                let info = CustomConfig.describe(outbounds[index])
                candidate.address = info.address
                candidate.port = info.port
                if candidate.name.isEmpty { candidate.name = "Custom \(info.proto)" }
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }

        // Validate by generating a config for just this server.
        var probe = state.store
        probe.routing.rules = []
        probe.nodes.removeAll { $0.id == candidate.id }
        probe.nodes.append(candidate)
        do {
            _ = try XrayConfigBuilder(store: probe).buildMain(target: .node(candidate.id), metricsPort: nil)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        state.saveNode(candidate)
        dismiss()
    }
}
