import Foundation

public struct ConfigBuildError: Error, LocalizedError, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
    public var description: String { message }
}

/// What the builder needs to know while TUN mode is on.
///
/// TUN mode uses two Xray processes: a root-owned one (started by NoXrayHelper) owns the utun
/// interface and forwards every packet flow to `inboundPort`, where the user's Xray — built from
/// this config — routes it. The user's Xray binds its own connections to the physical interface
/// so they don't loop back into the TUN, and answers the system's DNS queries itself.
public struct TunContext: Hashable {
    /// Local SOCKS port the TUN frontend forwards to.
    public var inboundPort: Int
    /// Physical interface (e.g. "en0") that Xray's outgoing connections are bound to.
    public var bindInterface: String
    /// Plain DNS servers of the physical network, used to look up server addresses.
    public var bootstrapDNS: [String]

    public init(inboundPort: Int, bindInterface: String, bootstrapDNS: [String]) {
        self.inboundPort = inboundPort
        self.bindInterface = bindInterface
        self.bootstrapDNS = bootstrapDNS
    }
}

/// Generates Xray-core JSON configs from NoXray's model.
///
/// Field names are chosen to work with current cores (v26.x) and remain readable by older ones:
/// `network` (not `method`), `tcp`/`ws`/`kcp` aliases, VLESS `vnext`, REALITY `publicKey`.
public final class XrayConfigBuilder {
    public static let proxyTag = "proxy"
    public static let directTag = "direct"
    public static let blockTag = "block"
    public static let dnsTag = "dns-out"
    public static let socksInboundTag = "socks-in"
    public static let httpInboundTag = "http-in"
    public static let tunInboundTag = "tun-in"
    /// The address the system resolver is pointed at in TUN mode (inside the TUN's 198.18.0.0/30).
    public static let tunDNSAddress = "198.18.0.2"

    public let store: AppStore
    public let assets: GeoAssetIndex?
    /// Non-fatal problems found during the last build (shown in the log).
    public private(set) var warnings: [String] = []

    private let nodes: [UUID: Node]
    private let chains: [UUID: ProxyChain]
    /// Set for the duration of a build in TUN mode.
    private var tun: TunContext?

    private func warn(_ message: String) {
        if !warnings.contains(message) { warnings.append(message) }
    }
    private var settings: AppSettings { store.settings }
    private var routing: RoutingSettings { store.routing }

    public init(store: AppStore, assets: GeoAssetIndex? = nil) {
        self.store = store
        self.assets = assets
        nodes = Dictionary(store.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        chains = Dictionary(store.chains.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Public entry points

    /// The config used while connected. Pass `tun` while TUN mode is on.
    public func buildMain(target: Target, metricsPort: Int?, tun: TunContext? = nil) throws -> JSON {
        warnings = []
        self.tun = tun
        defer { self.tun = nil }
        let inbound = settings.inbound
        guard inbound.socksPort != inbound.httpPort else {
            throw ConfigBuildError("The SOCKS and HTTP ports must be different.")
        }
        guard (1...65535).contains(inbound.socksPort), (1...65535).contains(inbound.httpPort) else {
            throw ConfigBuildError("Local ports must be between 1 and 65535.")
        }
        if let tun = tun {
            guard (1...65535).contains(tun.inboundPort),
                  tun.inboundPort != inbound.socksPort, tun.inboundPort != inbound.httpPort else {
                throw ConfigBuildError("The TUN forwarding port clashes with the local proxy ports.")
            }
            guard !tun.bindInterface.trimmed.isEmpty else {
                throw ConfigBuildError("TUN mode needs the name of the physical network interface.")
            }
            for server in [settings.dns.remoteServer, settings.dns.directServer] {
                if let scheme = URLComponents(string: server.trimmed)?.scheme?.lowercased(), ["quic", "quic+local"].contains(scheme) {
                    throw ConfigBuildError("Xray cannot route DNS over QUIC in TUN mode. Use HTTPS, TCP or UDP DNS.")
                }
            }
            if routing.mode == .rule, routing.rules.contains(where: { $0.enabled && !$0.processes.isEmpty }) {
                warn("App (process) rules don't match traffic captured by TUN: it reaches Xray from the TUN interface, not from the app.")
            }
        }

        let mode = routing.mode
        var outbounds: [JSON] = try targetOutbounds(target, tag: Self.proxyTag)

        // Outbounds for rules that send traffic through a specific server or chain.
        var ruleTags: [RuleOutbound: String] = [:]
        if mode == .rule {
            for rule in routing.rules where rule.enabled {
                guard ruleTags[rule.outbound] == nil else { continue }
                let ruleTarget: Target
                switch rule.outbound {
                case .node(let id): ruleTarget = .node(id)
                case .chain(let id): ruleTarget = .chain(id)
                default: continue
                }
                if ruleTarget == target {
                    ruleTags[rule.outbound] = Self.proxyTag
                    continue
                }
                let tag = "rule-" + Self.shortID(ruleTarget.id)
                do {
                    outbounds += try targetOutbounds(ruleTarget, tag: tag)
                    ruleTags[rule.outbound] = tag
                } catch {
                    warn("Rule “\(rule.name)”: \(error.localizedDescription) The rule was skipped.")
                }
            }
        }
        outbounds.append(directOutbound())
        outbounds.append(blockOutbound())
        if let tun = tun {
            outbounds.append(["tag": .string(Self.dnsTag), "protocol": "dns", "settings": [:]])
            outbounds = bind(outbounds, to: tun.bindInterface)
        }

        var root = JSONObject()
        root["log"] = logObject()
        root["stats"] = .object(JSONObject())
        if let port = metricsPort {
            root["metrics"] = ["tag": "metrics", "listen": .string("127.0.0.1:\(port)")]
        }
        root["policy"] = [
            "system": [
                "statsInboundUplink": true,
                "statsInboundDownlink": true,
                "statsOutboundUplink": true,
                "statsOutboundDownlink": true,
            ],
        ]
        root["dns"] = dnsObject(mode: mode, serverDomains: tun == nil ? [] : serverDomains(in: outbounds))
        root["inbounds"] = .array(inbounds())
        root["outbounds"] = .array(outbounds)
        root["routing"] = try routingObject(mode: mode, ruleTags: ruleTags)
        return .object(root)
    }

    /// A throw-away config with one local HTTP inbound per target, for real-delay tests.
    /// Returns the config and, per input index, an error for targets that couldn't be built.
    /// While TUN mode is on, pass `tun` so the test connects around the TUN, not through it.
    public func buildLatencyTest(_ items: [(target: Target, port: Int)],
                                 tun: TunContext? = nil) -> (config: JSON, failures: [Int: String]) {
        warnings = []
        self.tun = tun
        defer { self.tun = nil }
        var inbounds: [JSON] = []
        var outbounds: [JSON] = []
        var rules: [JSON] = []
        var failures: [Int: String] = [:]
        for (index, item) in items.enumerated() {
            let tag = "t\(index)"
            do {
                outbounds += try targetOutbounds(item.target, tag: tag)
                inbounds.append([
                    "tag": .string("in\(index)"),
                    "listen": "127.0.0.1",
                    "port": .int(item.port),
                    "protocol": "http",
                    "settings": [:],
                ])
                rules.append([
                    "type": "field",
                    "inboundTag": [.string("in\(index)")],
                    "outboundTag": .string(tag),
                ])
            } catch {
                failures[index] = error.localizedDescription
            }
        }
        outbounds.append(directOutbound())
        outbounds.append(blockOutbound())
        var root: JSONObject = ["log": ["loglevel": "error"]]
        if let tun = tun {
            // Server names are looked up with the network's own DNS, sent around the TUN.
            // (The test URL itself is resolved by the server.)
            outbounds = bind(outbounds, to: tun.bindInterface)
            let bootstrap = bootstrapDNSServers()
            root["dns"] = ["servers": .strings(bootstrap), "queryStrategy": "UseIPv4"]
            rules.insert(["type": "field", "ip": .strings(bootstrap), "port": "53",
                          "outboundTag": .string(Self.directTag)], at: 0)
        }
        root["inbounds"] = .array(inbounds)
        root["outbounds"] = .array(outbounds)
        root["routing"] = ["domainStrategy": "AsIs", "rules": .array(rules)]
        return (.object(root), failures)
    }

    // MARK: - Targets (servers and chains)

    func targetOutbounds(_ target: Target, tag: String) throws -> [JSON] {
        switch target {
        case .node(let id):
            guard let node = nodes[id] else { throw ConfigBuildError("The selected server no longer exists.") }
            return try nodeOutbounds(node, tag: tag, dialerProxy: nil, isEntry: true, isExit: true)
        case .chain(let id):
            guard let chain = chains[id] else { throw ConfigBuildError("The selected chain no longer exists.") }
            guard !chain.hops.isEmpty else { throw ConfigBuildError("Chain “\(chain.name)” has no servers.") }
            let hops = chain.hops.compactMap { nodes[$0] }
            guard hops.count == chain.hops.count else {
                throw ConfigBuildError("Chain “\(chain.name)” uses a server that was deleted.")
            }
            var result: [JSON] = []
            var previousTag: String?
            for (index, node) in hops.enumerated() {
                let isExit = index == hops.count - 1
                let hopTag = isExit ? tag : "\(tag)-hop\(index + 1)"
                result += try nodeOutbounds(node, tag: hopTag, dialerProxy: previousTag,
                                            isEntry: index == 0, isExit: isExit)
                previousTag = hopTag
            }
            return result
        }
    }

    func nodeOutbounds(_ node: Node, tag: String, dialerProxy: String?, isEntry: Bool, isExit: Bool) throws -> [JSON] {
        if let reason = node.unsupportedReason {
            throw ConfigBuildError("“\(node.displayName)”: \(reason)")
        }
        if node.proto == .custom {
            do {
                return try CustomConfig.buildOutbounds(json: node.customJSON, tag: tag, dialerProxy: dialerProxy)
            } catch let error as JSONParseError {
                throw ConfigBuildError("“\(node.displayName)”: \(error.description)")
            }
        }

        var outbound = try protocolOutbound(node, tag: tag)
        var stream = outbound["streamSettings"]?.objectValue ?? JSONObject()

        if settings.fragment.enabled, isEntry, fragmentApplies(to: node) {
            var finalmask = stream["finalmask"]?.objectValue ?? JSONObject()
            var tcpMasks = finalmask["tcp"]?.arrayValue ?? []
            tcpMasks.append(fragmentMask())
            finalmask["tcp"] = .array(tcpMasks)
            stream["finalmask"] = .object(finalmask)
        }
        if let dialer = dialerProxy {
            var sockopt = stream["sockopt"]?.objectValue ?? JSONObject()
            sockopt["dialerProxy"] = .string(dialer)
            stream["sockopt"] = .object(sockopt)
        }
        if !stream.isEmpty { outbound["streamSettings"] = .object(stream) }

        if isExit, settings.mux.enabled, muxApplies(to: node) {
            let mux = settings.mux
            outbound["mux"] = [
                "enabled": true,
                "concurrency": .int(mux.concurrency),
                "xudpConcurrency": .int(mux.xudpConcurrency),
                "xudpProxyUDP443": .string(mux.xudpProxyUDP443),
            ]
        }
        return [.object(outbound)]
    }

    // MARK: - Protocols

    func protocolOutbound(_ node: Node, tag: String) throws -> JSONObject {
        let label = "“\(node.displayName)”"
        let address = node.address.trimmed
        guard !address.isEmpty else { throw ConfigBuildError("\(label): server address is empty.") }
        guard (1...65535).contains(node.port) else { throw ConfigBuildError("\(label): invalid port \(node.port).") }

        var outbound = JSONObject()
        outbound["tag"] = .string(tag)

        switch node.proto {
        case .vless:
            guard !node.uuid.trimmed.isEmpty else { throw ConfigBuildError("\(label): missing user ID.") }
            var user = JSONObject()
            user["id"] = .string(node.uuid.trimmed)
            user["encryption"] = .string(node.encryption.trimmed.isEmpty ? "none" : node.encryption.trimmed)
            if !node.flow.trimmed.isEmpty { user["flow"] = .string(node.flow.trimmed) }
            user["level"] = 0
            outbound["protocol"] = "vless"
            outbound["settings"] = ["vnext": [["address": .string(address), "port": .int(node.port), "users": [.object(user)]]]]
            outbound["streamSettings"] = .object(try streamSettings(node))

        case .vmess:
            guard !node.uuid.trimmed.isEmpty else { throw ConfigBuildError("\(label): missing user ID.") }
            let user: JSON = [
                "id": .string(node.uuid.trimmed),
                "security": .string(node.method.trimmed.isEmpty ? "auto" : node.method.trimmed),
                "level": 0,
            ]
            outbound["protocol"] = "vmess"
            outbound["settings"] = ["vnext": [["address": .string(address), "port": .int(node.port), "users": [user]]]]
            outbound["streamSettings"] = .object(try streamSettings(node))

        case .trojan:
            guard !node.password.isEmpty else { throw ConfigBuildError("\(label): missing password.") }
            outbound["protocol"] = "trojan"
            outbound["settings"] = ["servers": [["address": .string(address), "port": .int(node.port),
                                                 "password": .string(node.password), "level": 0]]]
            outbound["streamSettings"] = .object(try streamSettings(node))

        case .shadowsocks:
            guard !node.method.trimmed.isEmpty, !node.password.isEmpty else {
                throw ConfigBuildError("\(label): Shadowsocks needs a method and a password.")
            }
            outbound["protocol"] = "shadowsocks"
            outbound["settings"] = ["servers": [["address": .string(address), "port": .int(node.port),
                                                 "method": .string(node.method.trimmed),
                                                 "password": .string(node.password), "level": 0]]]

        case .socks, .http:
            var server = JSONObject()
            server["address"] = .string(address)
            server["port"] = .int(node.port)
            if !node.username.isEmpty {
                server["users"] = [["user": .string(node.username), "pass": .string(node.password)]]
            }
            outbound["protocol"] = .string(node.proto == .socks ? "socks" : "http")
            outbound["settings"] = ["servers": [.object(server)]]
            if node.tls.security == "tls" {
                outbound["streamSettings"] = ["security": "tls", "tlsSettings": .object(tlsObject(node))]
            }

        case .wireguard:
            let w = node.wireguard
            guard !w.secretKey.trimmed.isEmpty, !w.publicKey.trimmed.isEmpty else {
                throw ConfigBuildError("\(label): WireGuard needs a private key and the peer public key.")
            }
            let host = address.contains(":") ? "[\(address)]" : address
            var peer = JSONObject()
            peer["publicKey"] = .string(w.publicKey.trimmed)
            peer["endpoint"] = .string("\(host):\(node.port)")
            if !w.preSharedKey.trimmed.isEmpty { peer["preSharedKey"] = .string(w.preSharedKey.trimmed) }
            if w.keepAlive > 0 { peer["keepAlive"] = .int(w.keepAlive) }
            var addresses = w.addresses.splitList()
            if addresses.isEmpty { addresses = ["172.16.0.2/32"] }
            var settingsObject = JSONObject()
            settingsObject["secretKey"] = .string(w.secretKey.trimmed)
            settingsObject["address"] = .strings(addresses)
            settingsObject["peers"] = [.object(peer)]
            settingsObject["mtu"] = .int(w.mtu > 0 ? w.mtu : 1420)
            let reserved = w.reserved.splitList().compactMap { Int($0) }
            if reserved.count == 3 { settingsObject["reserved"] = .array(reserved.map { JSON.int($0) }) }
            outbound["protocol"] = "wireguard"
            outbound["settings"] = .object(settingsObject)

        case .hysteria2:
            outbound["protocol"] = "hysteria"
            outbound["settings"] = ["version": 2, "address": .string(address), "port": .int(node.port)]
            var stream = JSONObject()
            stream["network"] = "hysteria"
            stream["hysteriaSettings"] = ["version": 2, "auth": .string(node.password)]
            stream["security"] = "tls"
            var tls = tlsObject(node, fingerprint: false)
            if tls["alpn"] == nil { tls["alpn"] = ["h3"] }
            stream["tlsSettings"] = .object(tls)
            if let custom = try finalmaskFromNode(node) {
                stream["finalmask"] = .object(custom)
            } else {
                var finalmask = JSONObject()
                let h = node.hysteria
                if h.obfsType == "salamander", !h.obfsPassword.isEmpty {
                    finalmask["udp"] = [["type": "salamander", "settings": ["password": .string(h.obfsPassword)]]]
                }
                var quic = JSONObject()
                if !h.hopPorts.trimmed.isEmpty {
                    var hop = JSONObject()
                    hop["ports"] = .string(h.hopPorts.replacingOccurrences(of: " ", with: ""))
                    hop["interval"] = .int(h.hopInterval >= 5 ? h.hopInterval : 30)
                    quic["udpHop"] = .object(hop)
                }
                if h.upMbps > 0 { quic["brutalUp"] = .string("\(h.upMbps) mbps") }
                if h.downMbps > 0 { quic["brutalDown"] = .string("\(h.downMbps) mbps") }
                if !quic.isEmpty { finalmask["quicParams"] = .object(quic) }
                if !finalmask.isEmpty { stream["finalmask"] = .object(finalmask) }
            }
            outbound["streamSettings"] = .object(stream)

        case .custom:
            throw ConfigBuildError("\(label): custom configs are built separately.")
        }
        return outbound
    }

    // MARK: - Transport & security

    func streamSettings(_ node: Node) throws -> JSONObject {
        let label = "“\(node.displayName)”"
        let t = node.transport
        var stream = JSONObject()
        let network = TransportSettings.normalize(t.network)
        switch network {
        case "tcp":
            stream["network"] = "tcp"
            if t.headerType.lowercased() == "http" {
                var request = JSONObject()
                let paths = t.path.splitList()
                request["path"] = .strings(paths.isEmpty ? ["/"] : paths)
                let hosts = t.host.splitList()
                if !hosts.isEmpty { request["headers"] = ["Host": .strings(hosts)] }
                stream["tcpSettings"] = ["header": ["type": "http", "request": .object(request)]]
            }
        case "ws":
            stream["network"] = "ws"
            var ws = JSONObject()
            ws["path"] = .string(t.path.isEmpty ? "/" : t.path)
            if !t.host.isEmpty { ws["host"] = .string(t.host) }
            stream["wsSettings"] = .object(ws)
        case "httpupgrade":
            stream["network"] = "httpupgrade"
            var hu = JSONObject()
            hu["path"] = .string(t.path.isEmpty ? "/" : t.path)
            if !t.host.isEmpty { hu["host"] = .string(t.host) }
            stream["httpupgradeSettings"] = .object(hu)
        case "grpc":
            stream["network"] = "grpc"
            var grpc = JSONObject()
            grpc["serviceName"] = .string(t.serviceName)
            if t.grpcMultiMode { grpc["multiMode"] = true }
            if !t.authority.isEmpty { grpc["authority"] = .string(t.authority) }
            stream["grpcSettings"] = .object(grpc)
        case "xhttp":
            stream["network"] = "xhttp"
            var xhttp = JSONObject()
            xhttp["path"] = .string(t.path.isEmpty ? "/" : t.path)
            if !t.host.isEmpty { xhttp["host"] = .string(t.host) }
            let mode = t.xhttpMode.trimmed
            if !mode.isEmpty { xhttp["mode"] = .string(mode) }
            if !t.xhttpExtra.trimmed.isEmpty {
                guard let extra = try? JSON.parse(t.xhttpExtra), extra.objectValue != nil else {
                    throw ConfigBuildError("\(label): the XHTTP “extra” field isn't a valid JSON object.")
                }
                xhttp["extra"] = extra
            }
            stream["xhttpSettings"] = .object(xhttp)
        case "kcp":
            stream["network"] = "kcp"
            var kcp = JSONObject()
            if t.kcpMTU > 0 { kcp["mtu"] = .int(t.kcpMTU) }
            if t.kcpTTI > 0 { kcp["tti"] = .int(t.kcpTTI) }
            stream["kcpSettings"] = .object(kcp)
            // Old-style links (header/seed) talk to old servers: use FinalMask's mkcp-legacy.
            if node.finalmaskJSON.trimmed.isEmpty {
                stream["finalmask"] = ["udp": .array(legacyKCPMasks(t))]
            }
        default:
            throw ConfigBuildError("\(label): unsupported transport “\(network)”.")
        }

        switch node.tls.security.lowercased() {
        case "tls":
            stream["security"] = "tls"
            stream["tlsSettings"] = .object(tlsObject(node))
        case "reality":
            guard !node.tls.realityPublicKey.trimmed.isEmpty else {
                throw ConfigBuildError("\(label): REALITY public key (pbk) is missing.")
            }
            stream["security"] = "reality"
            stream["realitySettings"] = .object(realityObject(node))
        default:
            break
        }

        if let custom = try finalmaskFromNode(node) {
            stream["finalmask"] = .object(custom)
        }
        return stream
    }

    func tlsObject(_ node: Node, fingerprint: Bool = true) -> JSONObject {
        let s = node.tls
        var tls = JSONObject()
        let sni = s.sni.trimmed.isEmpty ? hostHeaderSNI(node) : s.sni.trimmed
        if !sni.isEmpty { tls["serverName"] = .string(sni) }
        if fingerprint { tls["fingerprint"] = .string(s.fingerprint.trimmed.isEmpty ? "chrome" : s.fingerprint.trimmed) }
        let alpn = s.alpn.splitList()
        if !alpn.isEmpty { tls["alpn"] = .strings(alpn) }
        let pins = ProxyLink.normalizePin(s.pinnedPeerCertSha256)
        if !pins.isEmpty { tls["pinnedPeerCertSha256"] = .string(pins) }
        if !s.verifyPeerCertByName.trimmed.isEmpty { tls["verifyPeerCertByName"] = .string(s.verifyPeerCertByName.trimmed) }
        if !s.echConfigList.trimmed.isEmpty { tls["echConfigList"] = .string(s.echConfigList.trimmed) }
        if s.allowInsecure, settings.legacyAllowInsecure { tls["allowInsecure"] = true }
        return tls
    }

    func realityObject(_ node: Node) -> JSONObject {
        let s = node.tls
        var reality = JSONObject()
        let sni = s.sni.trimmed.isEmpty ? hostHeaderSNI(node) : s.sni.trimmed
        if !sni.isEmpty { reality["serverName"] = .string(sni) }
        reality["fingerprint"] = .string(s.fingerprint.trimmed.isEmpty ? "chrome" : s.fingerprint.trimmed)
        reality["publicKey"] = .string(s.realityPublicKey.trimmed)
        reality["shortId"] = .string(s.realityShortId.trimmed)
        if !s.realitySpiderX.isEmpty { reality["spiderX"] = .string(s.realitySpiderX) }
        if !s.realityMldsa65Verify.trimmed.isEmpty { reality["mldsa65Verify"] = .string(s.realityMldsa65Verify.trimmed) }
        return reality
    }

    /// When no SNI is given, fall back to the Host header for HTTP-based transports.
    func hostHeaderSNI(_ node: Node) -> String {
        let network = TransportSettings.normalize(node.transport.network)
        guard ["ws", "httpupgrade", "xhttp"].contains(network) else { return "" }
        let host = node.transport.host.splitList().first ?? ""
        return host.isIPAddress ? "" : host
    }

    func finalmaskFromNode(_ node: Node) throws -> JSONObject? {
        let text = node.finalmaskJSON.trimmed
        guard !text.isEmpty else { return nil }
        guard let parsed = try? JSON.parse(text), let object = parsed.objectValue else {
            throw ConfigBuildError("“\(node.displayName)”: the FinalMask (fm) value isn't a valid JSON object.")
        }
        return object
    }

    func legacyKCPMasks(_ t: TransportSettings) -> [JSON] {
        var encryption = JSONObject()
        if !t.kcpSeed.isEmpty { encryption["value"] = .string(t.kcpSeed) }
        var masks: [JSON] = [["type": "mkcp-legacy", "settings": .object(encryption)]]
        let header: String
        switch t.headerType.lowercased() {
        case "wechat-video", "wechat": header = "wechat"
        case "srtp", "utp", "dtls", "wireguard", "dns": header = t.headerType.lowercased()
        default: header = ""
        }
        if !header.isEmpty {
            masks.append(["type": "mkcp-legacy", "settings": ["header": .string(header)]])
        }
        return masks
    }

    func fragmentApplies(to node: Node) -> Bool {
        switch node.proto {
        case .vless, .vmess, .trojan:
            let network = TransportSettings.normalize(node.transport.network)
            let security = node.tls.security.lowercased()
            return ["tcp", "ws", "grpc", "httpupgrade", "xhttp"].contains(network)
                && (security == "tls" || security == "reality")
        case .socks, .http:
            return node.tls.security == "tls"
        default:
            return false
        }
    }

    func fragmentMask() -> JSON {
        let f = settings.fragment
        var s = JSONObject()
        s["packets"] = .string(f.packets.trimmed.isEmpty ? "tlshello" : f.packets.trimmed)
        let lengths = f.lengths.splitList()
        if !lengths.isEmpty { s["lengths"] = .strings(lengths) }
        let delays = f.delays.splitList()
        if !delays.isEmpty { s["delays"] = .strings(delays) }
        return ["type": "fragment", "settings": .object(s)]
    }

    func muxApplies(to node: Node) -> Bool {
        switch node.proto {
        case .vmess, .trojan:
            break
        case .vless:
            if !node.flow.trimmed.isEmpty { return false }
        default:
            return false
        }
        let network = TransportSettings.normalize(node.transport.network)
        return network != "xhttp" && network != "kcp"
    }

    // MARK: - Fixed outbounds, inbounds, log

    func directOutbound() -> JSON {
        var direct: JSONObject = ["tag": .string(Self.directTag), "protocol": "freedom", "settings": [:]]
        // With a strict kill switch (no system DNS), direct traffic must resolve through Xray's own DNS.
        if settings.killSwitch.enabled, !settings.killSwitch.allowDNS {
            direct["streamSettings"] = ["sockopt": ["domainStrategy": "UseIP"]]
        }
        return .object(direct)
    }

    func blockOutbound() -> JSON {
        ["tag": .string(Self.blockTag), "protocol": "blackhole", "settings": [:]]
    }

    func logObject() -> JSON {
        let inbound = settings.inbound
        return [
            "loglevel": .string(inbound.logLevel),
            "access": .string(inbound.accessLog ? "" : "none"),
            "dnsLog": false,
        ]
    }

    func inbounds() -> [JSON] {
        let inbound = settings.inbound
        let listen = inbound.allowLAN ? "0.0.0.0" : "127.0.0.1"
        let sniffing: JSON = [
            "enabled": .bool(inbound.sniffing),
            "destOverride": ["http", "tls", "quic"],
            "routeOnly": true,
        ]
        let socks: JSON = [
            "tag": .string(Self.socksInboundTag),
            "listen": .string(listen),
            "port": .int(inbound.socksPort),
            "protocol": "socks",
            "settings": ["auth": "noauth", "udp": true],
            "sniffing": sniffing,
        ]
        let http: JSON = [
            "tag": .string(Self.httpInboundTag),
            "listen": .string(listen),
            "port": .int(inbound.httpPort),
            "protocol": "http",
            "settings": [:],
            "sniffing": sniffing,
        ]
        guard let tun = tun else { return [socks, http] }
        // Where the TUN frontend delivers captured traffic. TUN traffic carries only IP addresses,
        // so sniffing is always on here: domain rules (e.g. Iranian sites) depend on it.
        let fromTun: JSON = [
            "tag": .string(Self.tunInboundTag),
            "listen": "127.0.0.1",
            "port": .int(tun.inboundPort),
            "protocol": "socks",
            "settings": ["auth": "noauth", "udp": true, "ip": "127.0.0.1"],
            "sniffing": ["enabled": true, "destOverride": ["http", "tls", "quic"], "routeOnly": true],
        ]
        return [socks, http, fromTun]
    }

    // MARK: - TUN

    /// Binds every outbound that dials out by itself to the physical interface, so Xray's own
    /// connections bypass the TUN's routes. Hops that dial through another outbound are left alone.
    func bind(_ outbounds: [JSON], to interface: String) -> [JSON] {
        outbounds.map { (outbound: JSON) -> JSON in
            guard var object = outbound.objectValue else { return outbound }
            let proto = object["protocol"]?.stringValue?.lowercased() ?? ""
            if ["blackhole", "dns", "loopback"].contains(proto) { return outbound }
            if object["proxySettings"] != nil { return outbound }
            var stream = object["streamSettings"]?.objectValue ?? JSONObject()
            var sockopt = stream["sockopt"]?.objectValue ?? JSONObject()
            if sockopt["dialerProxy"] != nil { return outbound }
            if sockopt["interface"] == nil { sockopt["interface"] = .string(interface) }
            // Resolve server names with Xray's DNS (bootstrap servers below) instead of the system
            // resolver, which points back into the TUN.
            let strategy = sockopt["domainStrategy"]?.stringValue?.lowercased() ?? "asis"
            if strategy == "asis" || strategy.isEmpty {
                sockopt["domainStrategy"] = "ForceIP"
            } else if strategy.hasPrefix("useip") {
                sockopt["domainStrategy"] = .string("ForceIP" + strategy.dropFirst(5))
            }
            stream["sockopt"] = .object(sockopt)
            object["streamSettings"] = .object(stream)
            return .object(object)
        }
    }

    /// `full:` matchers for every server host name the outbounds connect to.
    func serverDomains(in outbounds: [JSON]) -> [String] {
        var result: [String] = []
        func add(_ raw: String?) {
            guard let raw = raw else { return }
            let host = raw.trimmed.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
            guard !host.isEmpty, !host.isIPAddress, host != "localhost" else { return }
            let matcher = "full:" + host
            if !result.contains(matcher) { result.append(matcher) }
        }
        for outbound in outbounds {
            guard let settings = outbound["settings"] else { continue }
            add(settings["address"]?.stringValue)
            for key in ["vnext", "servers"] {
                for server in settings[key]?.arrayValue ?? [] { add(server["address"]?.stringValue) }
            }
            for peer in settings["peers"]?.arrayValue ?? [] {
                if let endpoint = peer["endpoint"]?.stringValue { add(ProxyLink.splitHostPort(endpoint).host) }
            }
        }
        for server in [settings.dns.remoteServer, settings.dns.directServer] {
            let address = server.trimmed
            add(address.contains("://") ? URLComponents(string: address)?.host : address)
        }
        return result
    }

    /// Plain-IP DNS servers of the physical network (never empty).
    func bootstrapDNSServers() -> [String] {
        let servers = (tun?.bootstrapDNS ?? [])
            .map { $0.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "[]")) }
            .filter { $0.isIPAddress && !$0.contains("%") && !$0.hasPrefix("127.") &&
                !["::", "::1", "0.0.0.0", "198.18.0.1", Self.tunDNSAddress].contains($0) }
        return servers.isEmpty ? ["1.1.1.1"] : Array(servers.prefix(3))
    }

    /// In TUN mode the system resolver ("localhost") is the TUN itself, so asking it from inside
    /// Xray would loop. Local-mode TCP DNS on port 53 would be captured and loop the same way.
    func tunSafeDNS(_ server: String, role: String) -> String {
        guard tun != nil else { return server }
        let lower = server.lowercased()
        if lower == "localhost" || lower == Self.tunDNSAddress || URLComponents(string: server)?.host == Self.tunDNSAddress {
            if role == "Direct" { return bootstrapDNSServers()[0] }
            warn("Remote DNS points back into the TUN. Using the default DNS over HTTPS through the proxy.")
            return "https://1.1.1.1/dns-query"
        }
        if var url = URLComponents(string: server), let scheme = url.scheme?.lowercased(), scheme.contains("+local") {
            url.scheme = scheme.replacingOccurrences(of: "+local", with: "")
            return url.string ?? server
        }
        return server
    }

    // MARK: - DNS

    /// The DNS server used for directly-routed domains.
    func effectiveDirectDNS() -> String {
        let configured = settings.dns.directServer.trimmed
        let direct = configured.isEmpty ? "localhost" : configured
        if tun != nil { return tunSafeDNS(direct, role: "Direct") }
        if direct.lowercased() == "localhost", settings.killSwitch.enabled, !settings.killSwitch.allowDNS {
            warn("The kill switch blocks system DNS, so direct DNS uses 1.1.1.1 instead of “localhost”.")
            return "1.1.1.1"
        }
        return direct
    }

    func dnsObject(mode: RoutingMode, serverDomains: [String] = []) -> JSON {
        var servers: [JSON] = []
        let remote = settings.dns.remoteServer.trimmed
        let upstream = tunSafeDNS(remote.isEmpty ? "https://1.1.1.1/dns-query" : remote, role: "Remote")
        if tun != nil {
            let direct = effectiveDirectDNS()
            let networkDNS = ["", "localhost"].contains(settings.dns.directServer.trimmed.lowercased())
            let local = networkDNS ? bootstrapDNSServers() : [direct]
            func add(_ addresses: [String], direct: Bool, domains: [String] = []) {
                for address in addresses {
                    var entry: JSONObject = ["address": .string(address), "tag": direct ? "dns-direct" : "dns-remote"]
                    if !domains.isEmpty {
                        entry["domains"] = .strings(domains)
                        entry["skipFallback"] = true
                        entry["finalQuery"] = .bool(address == addresses.last)
                    }
                    servers.append(.object(entry))
                }
            }
            add(mode == .direct ? local : [upstream], direct: mode == .direct)
            if !serverDomains.isEmpty { add(bootstrapDNSServers(), direct: true, domains: serverDomains) }
            if mode == .rule {
                for rule in routing.rules where rule.enabled && rule.outbound != .block {
                    let domains = rule.domains.compactMap(Self.normalizeDomainMatcher)
                    guard !domains.isEmpty else { continue }
                    let bypass = rule.outbound == .direct
                    if bypass && (!rule.ports.isEmpty || !rule.network.isEmpty || !rule.protocols.isEmpty || !rule.processes.isEmpty) { continue }
                    add(bypass ? local : [upstream], direct: bypass, domains: domains)
                }
            }
            var domains = mode == .rule && routing.bypassIran ? iranDomainMatchers() : []
            if routing.bypassLAN && mode != .direct { domains += ["domain:local", "domain:lan"] }
            if !domains.isEmpty { add(local, direct: true, domains: domains) }
        } else {
            servers.append(.string(upstream))
            if mode == .rule, routing.bypassIran {
                servers.append(["address": .string(effectiveDirectDNS()), "domains": .strings(iranDomainMatchers()), "skipFallback": true])
            }
        }
        var dns = JSONObject()
        var hosts = parseHosts(settings.dns.hosts)
        if tun != nil && hosts["localhost"] == nil { hosts["localhost"] = ["127.0.0.1", "::1"] }
        if !hosts.isEmpty { dns["hosts"] = .object(hosts) }
        dns["servers"] = .array(servers)
        let strategy = settings.dns.queryStrategy.trimmed
        dns["queryStrategy"] = .string(strategy.isEmpty ? (tun == nil ? "UseIP" : "UseIPv4") : strategy)
        return .object(dns)
    }

    func parseHosts(_ text: String) -> JSONObject {
        var hosts = JSONObject()
        for line in text.components(separatedBy: .newlines) {
            let clean = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)?.trimmed ?? ""
            let fields = clean.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard fields.count >= 2 else { continue }
            let values = fields[1...].flatMap { $0.splitList() }
            hosts[fields[0]] = values.count == 1 ? .string(values[0]) : .strings(values)
        }
        return hosts
    }

    /// Plain IP of a DNS server address like "8.8.8.8", "udp://8.8.8.8:53" or "tcp://1.1.1.1".
    func plainDNSIP(_ server: String) -> String? {
        var s = server.trimmed.lowercased()
        for prefix in ["udp://", "tcp://", "tcp+local://"] where s.hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count))
        }
        if s.contains("://") || s == "localhost" || s.isEmpty { return nil }
        if s.isIPAddress { return s.trimmingCharacters(in: CharacterSet(charactersIn: "[]")) }
        let hp = ProxyLink.splitHostPort(s)
        return hp.host.isIPAddress ? hp.host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")) : nil
    }

    // MARK: - Routing

    static let privateCIDRs = [
        "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8", "169.254.0.0/16",
        "100.64.0.0/10", "224.0.0.0/4", "255.255.255.255/32", "::1/128", "fc00::/7", "fe80::/10", "ff00::/8",
    ]

    func iranDomainMatchers() -> [String] {
        var domains = ["domain:ir"]
        if let assets = assets {
            for tag in ["category-ir", "ir"] where assets.contains(file: "geosite.dat", tag: tag) {
                domains.append("geosite:\(tag)")
            }
        }
        return domains
    }

    func routingObject(mode: RoutingMode, ruleTags: [RuleOutbound: String]) throws -> JSON {
        var rules: [JSON] = []
        func add(_ rule: JSONObject) {
            var r: JSONObject = ["type": "field"]
            for pair in rule.pairs { r[pair.key] = pair.value }
            rules.append(.object(r))
        }

        if tun != nil {
            // Every DNS query captured by the TUN (the system resolver points at 198.18.0.2, and
            // apps with their own resolvers use port 53 too) is answered by Xray's DNS.
            add(["inboundTag": .strings([Self.tunInboundTag]), "port": "53", "outboundTag": .string(Self.dnsTag)])
        }
        switch mode {
        case .direct:
            add(["network": "tcp,udp", "outboundTag": .string(Self.directTag)])

        case .rule, .global:
            if tun != nil {
                add(["inboundTag": ["dns-direct"], "outboundTag": .string(Self.directTag)])
                add(["inboundTag": ["dns-remote"], "outboundTag": .string(Self.proxyTag)])
            } else if mode == .rule, routing.bypassIran, let ip = plainDNSIP(effectiveDirectDNS()) {
                add(["ip": .strings([ip]), "port": "53", "outboundTag": .string(Self.directTag)])
            }
            if mode == .rule {
                for rule in routing.rules where rule.enabled {
                    for xrayRule in try userRules(rule, ruleTags: ruleTags) { add(xrayRule) }
                }
            }
            if routing.blockAds {
                if let assets = assets, assets.contains(file: "geosite.dat", tag: "category-ads-all") {
                    add(["domain": .strings(["geosite:category-ads-all"]), "outboundTag": .string(Self.blockTag)])
                } else {
                    warn("Ad blocking needs geosite:category-ads-all, which isn't in your geosite.dat.")
                }
            }
            if routing.blockQUIC {
                add(["network": "udp", "port": "443", "outboundTag": .string(Self.blockTag)])
            }
            if routing.bypassLAN {
                add(["ip": .strings(Self.privateCIDRs), "outboundTag": .string(Self.directTag)])
                add(["domain": .strings(["full:localhost", "domain:local", "domain:lan"]), "outboundTag": .string(Self.directTag)])
            }
            if mode == .rule, routing.bypassIran {
                add(["domain": .strings(iranDomainMatchers()), "outboundTag": .string(Self.directTag)])
                if let assets = assets, assets.contains(file: "geoip.dat", tag: "ir") {
                    add(["ip": .strings(["geoip:ir"]), "outboundTag": .string(Self.directTag)])
                } else {
                    warn("geoip:ir isn't available (update the geo files), so only .ir domains bypass the proxy.")
                }
            }
            add(["network": "tcp,udp", "outboundTag": .string(Self.proxyTag)])
        }

        var routingObject = JSONObject()
        routingObject["domainStrategy"] = .string(mode == .rule ? routing.domainStrategy : "AsIs")
        routingObject["rules"] = .array(rules)
        return .object(routingObject)
    }

    /// Converts one NoXray rule into Xray rules. Domains and IPs become separate rules so they
    /// match with OR semantics (Xray ANDs the fields of a single rule).
    func userRules(_ rule: RoutingRule, ruleTags: [RuleOutbound: String]) throws -> [JSONObject] {
        let name = rule.name.trimmed.isEmpty ? "Untitled rule" : rule.name.trimmed
        let outboundTag: String
        switch rule.outbound {
        case .proxy: outboundTag = Self.proxyTag
        case .direct: outboundTag = Self.directTag
        case .block: outboundTag = Self.blockTag
        case .node, .chain:
            guard let tag = ruleTags[rule.outbound] else {
                warn("Rule “\(name)” points to a server or chain that isn't available, so it was skipped.")
                return []
            }
            outboundTag = tag
        }

        var common = JSONObject()
        let ports = rule.ports.trimmed
        if !ports.isEmpty {
            let allowed = CharacterSet(charactersIn: "0123456789,- ")
            guard ports.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
                throw ConfigBuildError("Rule “\(name)”: ports should look like 443 or 1000-2000,8443.")
            }
            common["port"] = .string(ports.replacingOccurrences(of: " ", with: ""))
        }
        let network = rule.network.lowercased().replacingOccurrences(of: " ", with: "")
        if !network.isEmpty {
            guard ["tcp", "udp", "tcp,udp", "udp,tcp"].contains(network) else {
                throw ConfigBuildError("Rule “\(name)”: network must be tcp, udp or tcp,udp.")
            }
            common["network"] = .string(network)
        }
        if !rule.protocols.isEmpty { common["protocol"] = .strings(rule.protocols) }
        let processes = rule.processes.map { $0.trimmed }.filter { !$0.isEmpty }
        if !processes.isEmpty { common["process"] = .strings(processes) }

        let domains = rule.domains.compactMap(Self.normalizeDomainMatcher)
        let ips = rule.ips.map { $0.trimmed }.filter { !$0.isEmpty }
        for matcher in domains + ips where GeoAssetIndex.isGeoMatcher(matcher) {
            guard let assets = assets else {
                throw ConfigBuildError("Rule “\(name)” uses \(matcher), but the geo files are missing. Update them in Settings › Core.")
            }
            if let problem = assets.problem(with: matcher) {
                throw ConfigBuildError("Rule “\(name)”: \(problem).")
            }
        }

        var result: [JSONObject] = []
        if !domains.isEmpty {
            var r = common
            r["domain"] = .strings(domains)
            r["outboundTag"] = .string(outboundTag)
            result.append(r)
        }
        if !ips.isEmpty {
            var r = common
            r["ip"] = .strings(ips)
            r["outboundTag"] = .string(outboundTag)
            result.append(r)
        }
        if result.isEmpty, !common.isEmpty {
            var r = common
            r["outboundTag"] = .string(outboundTag)
            result.append(r)
        }
        return result
    }

    /// Bare domains ("google.com", "*.google.com", "https://google.com/x") become `domain:google.com`.
    public static func normalizeDomainMatcher(_ raw: String) -> String? {
        let value = raw.trimmed
        guard !value.isEmpty else { return nil }
        let lower = value.lowercased()
        for prefix in ["domain:", "full:", "keyword:", "regexp:", "geosite:", "ext:", "dotless:"] where lower.hasPrefix(prefix) {
            return value
        }
        var domain = value
        if let scheme = domain.range(of: "://") { domain = String(domain[scheme.upperBound...]) }
        if let slash = domain.firstIndex(of: "/") { domain = String(domain[..<slash]) }
        if domain.hasPrefix("*.") { domain.removeFirst(2) }
        while domain.hasPrefix(".") { domain.removeFirst() }
        guard !domain.isEmpty else { return nil }
        return "domain:" + domain.lowercased()
    }

    static func shortID(_ id: UUID) -> String {
        String(id.uuidString.lowercased().prefix(8))
    }
}
