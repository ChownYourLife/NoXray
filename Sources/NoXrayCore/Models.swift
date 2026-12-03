import Foundation

// MARK: - Protocols

public enum ProxyProtocol: String, Codable, CaseIterable, Identifiable, Hashable {
    case vless, vmess, trojan, shadowsocks, socks, http, hysteria2, wireguard, custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .vless: return "VLESS"
        case .vmess: return "VMess"
        case .trojan: return "Trojan"
        case .shadowsocks: return "Shadowsocks"
        case .socks: return "SOCKS5"
        case .http: return "HTTP"
        case .hysteria2: return "Hysteria2"
        case .wireguard: return "WireGuard"
        case .custom: return "Custom"
        }
    }
}

/// Transport layer ("type" in share links).
public struct TransportSettings: Hashable, Codable {
    /// tcp (RAW), ws, grpc, httpupgrade, xhttp, kcp. Legacy h2/quic are kept so they can be reported.
    public var network = "tcp"
    /// RAW: none/http. mKCP (legacy links): none/srtp/utp/wechat-video/dtls/wireguard/dns.
    public var headerType = "none"
    public var host = ""
    public var path = ""
    public var serviceName = ""
    public var grpcMultiMode = false
    public var authority = ""
    public var xhttpMode = ""
    /// XHTTP `extra` as raw JSON text.
    public var xhttpExtra = ""
    public var kcpSeed = ""
    public var kcpMTU = 0
    public var kcpTTI = 0

    public init() {}

    public static let supportedNetworks = ["tcp", "ws", "grpc", "httpupgrade", "xhttp", "kcp"]

    public static func normalize(_ network: String) -> String {
        switch network.lowercased().trimmed {
        case "", "tcp", "raw": return "tcp"
        case "ws", "websocket": return "ws"
        case "grpc", "gun": return "grpc"
        case "httpupgrade": return "httpupgrade"
        case "xhttp", "splithttp": return "xhttp"
        case "kcp", "mkcp": return "kcp"
        case let other: return other
        }
    }
}

extension TransportSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        network = c.get(.network, network)
        headerType = c.get(.headerType, headerType)
        host = c.get(.host, host)
        path = c.get(.path, path)
        serviceName = c.get(.serviceName, serviceName)
        grpcMultiMode = c.get(.grpcMultiMode, grpcMultiMode)
        authority = c.get(.authority, authority)
        xhttpMode = c.get(.xhttpMode, xhttpMode)
        xhttpExtra = c.get(.xhttpExtra, xhttpExtra)
        kcpSeed = c.get(.kcpSeed, kcpSeed)
        kcpMTU = c.get(.kcpMTU, kcpMTU)
        kcpTTI = c.get(.kcpTTI, kcpTTI)
    }
}

/// Transport security (TLS / REALITY).
public struct TLSSettings: Hashable, Codable {
    /// none, tls, reality
    public var security = "none"
    public var sni = ""
    /// Comma separated ALPN list.
    public var alpn = ""
    public var fingerprint = ""
    /// From legacy links (`allowInsecure=1`). Current Xray-core removed this option; see `pinnedPeerCertSha256`.
    public var allowInsecure = false
    /// Hex SHA-256 of the leaf or CA certificate, comma separated (`pcs` in share links).
    public var pinnedPeerCertSha256 = ""
    /// `vcn` in share links.
    public var verifyPeerCertByName = ""
    /// `ech` in share links.
    public var echConfigList = ""
    // REALITY
    public var realityPublicKey = ""
    public var realityShortId = ""
    public var realitySpiderX = ""
    public var realityMldsa65Verify = ""

    public init() {}
}

extension TLSSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        security = c.get(.security, security)
        sni = c.get(.sni, sni)
        alpn = c.get(.alpn, alpn)
        fingerprint = c.get(.fingerprint, fingerprint)
        allowInsecure = c.get(.allowInsecure, allowInsecure)
        pinnedPeerCertSha256 = c.get(.pinnedPeerCertSha256, pinnedPeerCertSha256)
        verifyPeerCertByName = c.get(.verifyPeerCertByName, verifyPeerCertByName)
        echConfigList = c.get(.echConfigList, echConfigList)
        realityPublicKey = c.get(.realityPublicKey, realityPublicKey)
        realityShortId = c.get(.realityShortId, realityShortId)
        realitySpiderX = c.get(.realitySpiderX, realitySpiderX)
        realityMldsa65Verify = c.get(.realityMldsa65Verify, realityMldsa65Verify)
    }
}

public struct HysteriaSettings: Hashable, Codable {
    /// Port hopping range, e.g. "20000-50000" or "443,8443,20000-30000".
    public var hopPorts = ""
    /// Hop interval in seconds (0 = core default).
    public var hopInterval = 0
    /// "salamander" or empty.
    public var obfsType = ""
    public var obfsPassword = ""
    /// Brutal bandwidth hints in Mbps (0 = let the core use BBR).
    public var upMbps = 0
    public var downMbps = 0

    public init() {}
}

extension HysteriaSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hopPorts = c.get(.hopPorts, hopPorts)
        hopInterval = c.get(.hopInterval, hopInterval)
        obfsType = c.get(.obfsType, obfsType)
        obfsPassword = c.get(.obfsPassword, obfsPassword)
        upMbps = c.get(.upMbps, upMbps)
        downMbps = c.get(.downMbps, downMbps)
    }
}

public struct WireGuardSettings: Hashable, Codable {
    public var secretKey = ""
    public var publicKey = ""
    public var preSharedKey = ""
    /// Local interface addresses, comma separated (e.g. "172.16.0.2/32, fd01::2/128").
    public var addresses = ""
    /// Reserved bytes, e.g. "12,34,56".
    public var reserved = ""
    public var mtu = 1420
    public var keepAlive = 0

    public init() {}
}

extension WireGuardSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        secretKey = c.get(.secretKey, secretKey)
        publicKey = c.get(.publicKey, publicKey)
        preSharedKey = c.get(.preSharedKey, preSharedKey)
        addresses = c.get(.addresses, addresses)
        reserved = c.get(.reserved, reserved)
        mtu = c.get(.mtu, mtu)
        keepAlive = c.get(.keepAlive, keepAlive)
    }
}

// MARK: - Node

/// A single server ("config" / "node").
public struct Node: Identifiable, Hashable, Codable {
    public var id = UUID()
    public var name = ""
    public var proto: ProxyProtocol = .vless
    public var address = ""
    public var port = 443
    /// VLESS / VMess user id.
    public var uuid = ""
    /// Trojan / Shadowsocks / SOCKS / HTTP password, Hysteria2 auth.
    public var password = ""
    /// SOCKS / HTTP user name.
    public var username = ""
    /// Shadowsocks cipher, or VMess security ("auto", "aes-128-gcm", ...).
    public var method = ""
    /// VLESS flow (e.g. xtls-rprx-vision).
    public var flow = ""
    /// VLESS encryption ("none" or a VLESS Encryption string).
    public var encryption = "none"
    public var transport = TransportSettings()
    public var tls = TLSSettings()
    /// FinalMask JSON (`fm` share link parameter).
    public var finalmaskJSON = ""
    public var hysteria = HysteriaSettings()
    public var wireguard = WireGuardSettings()
    /// For `.custom`: an outbound object, an array of outbounds, or a full Xray config.
    public var customJSON = ""
    /// Owning subscription, nil for manually added servers.
    public var subscriptionID: UUID?
    public var createdAt = Date()

    public init() {}
}

extension Node {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.get(.id, id)
        name = c.get(.name, name)
        proto = ProxyProtocol(rawValue: c.get(.proto, proto.rawValue)) ?? .vless
        address = c.get(.address, address)
        port = c.get(.port, port)
        uuid = c.get(.uuid, uuid)
        password = c.get(.password, password)
        username = c.get(.username, username)
        method = c.get(.method, method)
        flow = c.get(.flow, flow)
        encryption = c.get(.encryption, encryption)
        transport = c.get(.transport, transport)
        tls = c.get(.tls, tls)
        finalmaskJSON = c.get(.finalmaskJSON, finalmaskJSON)
        hysteria = c.get(.hysteria, hysteria)
        wireguard = c.get(.wireguard, wireguard)
        customJSON = c.get(.customJSON, customJSON)
        subscriptionID = try? c.decodeIfPresent(UUID.self, forKey: .subscriptionID)
        createdAt = c.get(.createdAt, createdAt)
    }
}

public extension Node {
    var displayName: String {
        let n = name.trimmed
        return n.isEmpty ? endpoint : n
    }

    var endpoint: String {
        if address.isEmpty { return proto == .custom ? "custom config" : "—" }
        let host = address.contains(":") ? "[\(address)]" : address
        return "\(host):\(port)"
    }

    /// Short description like "VLESS · REALITY · tcp".
    var summary: String {
        var parts = [proto.displayName]
        switch proto {
        case .vless, .vmess, .trojan:
            if tls.security == "reality" { parts.append("REALITY") } else if tls.security == "tls" { parts.append("TLS") }
            parts.append(TransportSettings.normalize(transport.network))
        case .hysteria2:
            if !hysteria.obfsType.isEmpty { parts.append(hysteria.obfsType) }
            if !hysteria.hopPorts.isEmpty { parts.append("hop") }
        case .shadowsocks:
            if !method.isEmpty { parts.append(method) }
        default:
            break
        }
        return parts.joined(separator: " · ")
    }

    /// Why this node cannot be used with current Xray-core, if anything.
    var unsupportedReason: String? {
        switch proto {
        case .vless, .vmess, .trojan:
            let net = TransportSettings.normalize(transport.network)
            if ["h2", "http", "h3", "quic"].contains(net) {
                return "The \(net.uppercased()) transport was removed from Xray-core (use XHTTP instead)."
            }
            if !TransportSettings.supportedNetworks.contains(net) {
                return "Unknown transport “\(net)”."
            }
        default:
            break
        }
        return nil
    }

    /// Identity used to keep node IDs stable across subscription refreshes.
    var identityKey: String {
        [proto.rawValue, address.lowercased(), String(port), uuid, password, name].joined(separator: "|")
    }

    /// Identity ignoring the display name, used as a second-chance match.
    var serverKey: String {
        [proto.rawValue, address.lowercased(), String(port), uuid, password,
         TransportSettings.normalize(transport.network), transport.path, transport.serviceName].joined(separator: "|")
    }
}

// MARK: - Subscriptions

public struct ProxySubscription: Identifiable, Hashable, Codable {
    public var id = UUID()
    public var name = ""
    public var url = ""
    public var enabled = true
    /// Automatic refresh interval in hours (0 = manual only).
    public var autoUpdateHours = 12
    /// Optional per-subscription User-Agent (empty = global default).
    public var userAgent = ""
    /// Optional regular expressions applied to node names.
    public var includeFilter = ""
    public var excludeFilter = ""
    public var lastUpdated: Date?
    public var lastError: String?
    public var uploadBytes: Int64?
    public var downloadBytes: Int64?
    public var totalBytes: Int64?
    public var expiresAt: Date?

    public init() {}

    public var usedBytes: Int64? {
        guard uploadBytes != nil || downloadBytes != nil else { return nil }
        return (uploadBytes ?? 0) + (downloadBytes ?? 0)
    }
}

extension ProxySubscription {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.get(.id, id)
        name = c.get(.name, name)
        url = c.get(.url, url)
        enabled = c.get(.enabled, enabled)
        autoUpdateHours = c.get(.autoUpdateHours, autoUpdateHours)
        userAgent = c.get(.userAgent, userAgent)
        includeFilter = c.get(.includeFilter, includeFilter)
        excludeFilter = c.get(.excludeFilter, excludeFilter)
        lastUpdated = try? c.decodeIfPresent(Date.self, forKey: .lastUpdated)
        lastError = try? c.decodeIfPresent(String.self, forKey: .lastError)
        uploadBytes = try? c.decodeIfPresent(Int64.self, forKey: .uploadBytes)
        downloadBytes = try? c.decodeIfPresent(Int64.self, forKey: .downloadBytes)
        totalBytes = try? c.decodeIfPresent(Int64.self, forKey: .totalBytes)
        expiresAt = try? c.decodeIfPresent(Date.self, forKey: .expiresAt)
    }
}

// MARK: - Chains & targets

/// An ordered proxy chain: traffic enters `hops.first` and leaves the internet from `hops.last`.
public struct ProxyChain: Identifiable, Hashable, Codable {
    public var id = UUID()
    public var name = ""
    public var hops: [UUID] = []

    public init() {}
}

extension ProxyChain {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.get(.id, id)
        name = c.get(.name, name)
        hops = c.get(.hops, hops)
    }
}

/// What the "proxy" outbound points at.
public enum Target: Hashable, Codable {
    case node(UUID)
    case chain(UUID)

    public var id: UUID {
        switch self {
        case .node(let id), .chain(let id): return id
        }
    }
}

// MARK: - Routing

public enum RoutingMode: String, Codable, CaseIterable, Identifiable {
    case rule, global, direct
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .rule: return "Rules"
        case .global: return "Global"
        case .direct: return "Direct"
        }
    }
}

public enum RuleOutbound: Hashable, Codable {
    case proxy
    case direct
    case block
    case node(UUID)
    case chain(UUID)
}

public struct RoutingRule: Identifiable, Hashable, Codable {
    public var id = UUID()
    public var name = ""
    public var enabled = true
    /// Domain matchers: domain:, full:, keyword:, regexp:, geosite:, ext:. Bare domains mean `domain:`.
    public var domains: [String] = []
    /// IP matchers: CIDR, geoip:, ext:.
    public var ips: [String] = []
    /// e.g. "443", "1000-2000", "53,443"
    public var ports = ""
    /// "", "tcp", "udp" or "tcp,udp"
    public var network = ""
    /// Sniffed protocols: http, tls, quic, bittorrent.
    public var protocols: [String] = []
    /// Process names / absolute paths (Xray `process` matcher; needs a recent core).
    public var processes: [String] = []
    public var outbound: RuleOutbound = .direct

    public init() {}

    public var isEmpty: Bool {
        domains.isEmpty && ips.isEmpty && ports.trimmed.isEmpty && network.trimmed.isEmpty
            && protocols.isEmpty && processes.isEmpty
    }
}

extension RoutingRule {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.get(.id, id)
        name = c.get(.name, name)
        enabled = c.get(.enabled, enabled)
        domains = c.get(.domains, domains)
        ips = c.get(.ips, ips)
        ports = c.get(.ports, ports)
        network = c.get(.network, network)
        protocols = c.get(.protocols, protocols)
        processes = c.get(.processes, processes)
        outbound = c.get(.outbound, outbound)
    }
}

public struct RoutingSettings: Hashable, Codable {
    public var mode: RoutingMode = .rule
    /// AsIs, IPIfNonMatch, IPOnDemand
    public var domainStrategy = "IPIfNonMatch"
    public var bypassLAN = true
    public var bypassIran = true
    public var blockAds = false
    /// Blocks UDP/443 so browsers fall back from QUIC to TCP (often faster over a proxy).
    public var blockQUIC = false
    public var rules: [RoutingRule] = []

    public init() {}
}

extension RoutingSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = RoutingMode(rawValue: c.get(.mode, mode.rawValue)) ?? .rule
        domainStrategy = c.get(.domainStrategy, domainStrategy)
        bypassLAN = c.get(.bypassLAN, bypassLAN)
        bypassIran = c.get(.bypassIran, bypassIran)
        blockAds = c.get(.blockAds, blockAds)
        blockQUIC = c.get(.blockQUIC, blockQUIC)
        rules = c.get(.rules, rules)
    }
}

// MARK: - Settings

public struct DNSSettings: Hashable, Codable {
    /// Used for everything that goes through the proxy.
    public var remoteServer = "https://1.1.1.1/dns-query"
    /// Used for domains that are routed direct (e.g. Iranian sites). "localhost" = system resolver.
    public var directServer = "localhost"
    /// UseIP, UseIPv4, UseIPv6
    public var queryStrategy = "UseIPv4"
    /// Lines of "domain address".
    public var hosts = ""

    public init() {}
}

extension DNSSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        remoteServer = c.get(.remoteServer, remoteServer)
        directServer = c.get(.directServer, directServer)
        queryStrategy = c.get(.queryStrategy, queryStrategy)
        hosts = c.get(.hosts, hosts)
    }
}

/// TLS ClientHello fragmentation (Xray FinalMask "fragment").
public struct FragmentSettings: Hashable, Codable {
    public var enabled = false
    /// "tlshello" or a write range like "1-3".
    public var packets = "tlshello"
    /// Comma separated ranges (bytes).
    public var lengths = "100-200"
    /// Comma separated ranges (milliseconds).
    public var delays = "10-20"

    public init() {}
}

extension FragmentSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.get(.enabled, enabled)
        packets = c.get(.packets, packets)
        lengths = c.get(.lengths, lengths)
        delays = c.get(.delays, delays)
    }
}

public struct MuxSettings: Hashable, Codable {
    public var enabled = false
    public var concurrency = 8
    public var xudpConcurrency = 16
    /// reject, allow, skip
    public var xudpProxyUDP443 = "reject"

    public init() {}
}

extension MuxSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.get(.enabled, enabled)
        concurrency = c.get(.concurrency, concurrency)
        xudpConcurrency = c.get(.xudpConcurrency, xudpConcurrency)
        xudpProxyUDP443 = c.get(.xudpProxyUDP443, xudpProxyUDP443)
    }
}

/// Local inbounds.
public struct InboundSettings: Hashable, Codable {
    public var socksPort = 10808
    public var httpPort = 10809
    /// Listen on 0.0.0.0 so other devices on the LAN can use this Mac as a proxy.
    public var allowLAN = false
    public var sniffing = true
    /// debug, info, warning, error, none
    public var logLevel = "warning"
    public var accessLog = false

    public init() {}
}

extension InboundSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        socksPort = c.get(.socksPort, socksPort)
        httpPort = c.get(.httpPort, httpPort)
        allowLAN = c.get(.allowLAN, allowLAN)
        sniffing = c.get(.sniffing, sniffing)
        logLevel = c.get(.logLevel, logLevel)
        accessLog = c.get(.accessLog, accessLog)
    }
}

public struct SystemProxySettings: Hashable, Codable {
    public var enabled = true
    public var setSOCKS = true
    /// Hosts that bypass the system proxy.
    public var bypass = "127.0.0.1, localhost, *.local, 169.254/16, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, ::1, fe80::/10"

    public init() {}
}

extension SystemProxySettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.get(.enabled, enabled)
        setSOCKS = c.get(.setSOCKS, setSOCKS)
        bypass = c.get(.bypass, bypass)
    }
}

public struct KillSwitchSettings: Hashable, Codable {
    public var enabled = false
    /// Allow traffic to private networks (printers, AirDrop, router admin, local DNS).
    public var allowLAN = true
    /// Allow plain DNS (port 53) so server host names can still be resolved.
    public var allowDNS = true
    /// Keep blocking after you disconnect, until the kill switch is turned off ("lockdown").
    public var keepOnDisconnect = false

    public init() {}
}

extension KillSwitchSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.get(.enabled, enabled)
        allowLAN = c.get(.allowLAN, allowLAN)
        allowDNS = c.get(.allowDNS, allowDNS)
        keepOnDisconnect = c.get(.keepOnDisconnect, keepOnDisconnect)
    }
}

/// TUN mode: a virtual network interface captures every app's IPv4 traffic, including apps that
/// ignore the system proxy (games, CLI tools, updaters).
public struct TunSettings: Hashable, Codable {
    public var enabled = false
    public var mtu = 1500
    /// Preferred utun interface; the next free utunN is used if it's taken.
    public var interfaceName = "utun217"
    /// Plain DNS servers used to look up server addresses. Empty = the network's own DNS.
    public var bootstrapDNS = ""

    public init() {}

    /// "utun" followed by 1-4 digits.
    public static func isValidInterfaceName(_ name: String) -> Bool {
        guard name.hasPrefix("utun") else { return false }
        let digits = name.dropFirst(4)
        return (1...4).contains(digits.count) && digits.allSatisfy { $0.isASCII && $0.isNumber }
    }
}

extension TunSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.get(.enabled, enabled)
        mtu = c.get(.mtu, mtu)
        interfaceName = c.get(.interfaceName, interfaceName)
        bootstrapDNS = c.get(.bootstrapDNS, bootstrapDNS)
    }
}

/// How traffic reaches Xray while connected.
public enum CaptureMode: String, CaseIterable, Identifiable {
    /// Apps that follow the macOS proxy settings.
    case systemProxy
    /// Everything (TUN interface).
    case tun
    /// Only apps pointed at the local ports by hand.
    case manual

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .systemProxy: return "System Proxy"
        case .tun: return "TUN"
        case .manual: return "Manual"
        }
    }
}

public enum GeoSource: String, Codable, CaseIterable, Identifiable {
    case loyalsoldier, chocolate4u, v2fly
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .loyalsoldier: return "Loyalsoldier (global, enhanced)"
        case .chocolate4u: return "Chocolate4U (optimized for Iran)"
        case .v2fly: return "v2fly (official)"
        }
    }
}

public struct AppSettings: Hashable, Codable {
    public var inbound = InboundSettings()
    public var systemProxy = SystemProxySettings()
    public var killSwitch = KillSwitchSettings()
    public var tun = TunSettings()
    public var dns = DNSSettings()
    public var fragment = FragmentSettings()
    public var mux = MuxSettings()
    public var latencyTestURL = "https://www.gstatic.com/generate_204"
    public var latencyTimeout = 6
    public var subscriptionUserAgent = "v2rayN/7.0"
    public var updateSubscriptionsViaProxy = true
    public var autoConnectOnLaunch = false
    public var autoReconnect = true
    /// Custom xray binary path (empty = automatic).
    public var xrayPath = ""
    public var geoSource: GeoSource = .loyalsoldier
    public var includePrereleaseCores = false
    /// Emit `allowInsecure` for links that request it. Only useful with old cores.
    public var legacyAllowInsecure = false

    public init() {}

    /// TUN wins over the system proxy; the two are never applied together.
    public var captureMode: CaptureMode {
        get {
            if tun.enabled { return .tun }
            return systemProxy.enabled ? .systemProxy : .manual
        }
        set {
            tun.enabled = newValue == .tun
            systemProxy.enabled = newValue == .systemProxy
        }
    }
}

extension AppSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        inbound = c.get(.inbound, inbound)
        systemProxy = c.get(.systemProxy, systemProxy)
        killSwitch = c.get(.killSwitch, killSwitch)
        tun = c.get(.tun, tun)
        dns = c.get(.dns, dns)
        fragment = c.get(.fragment, fragment)
        mux = c.get(.mux, mux)
        latencyTestURL = c.get(.latencyTestURL, latencyTestURL)
        latencyTimeout = c.get(.latencyTimeout, latencyTimeout)
        subscriptionUserAgent = c.get(.subscriptionUserAgent, subscriptionUserAgent)
        updateSubscriptionsViaProxy = c.get(.updateSubscriptionsViaProxy, updateSubscriptionsViaProxy)
        autoConnectOnLaunch = c.get(.autoConnectOnLaunch, autoConnectOnLaunch)
        autoReconnect = c.get(.autoReconnect, autoReconnect)
        xrayPath = c.get(.xrayPath, xrayPath)
        geoSource = GeoSource(rawValue: c.get(.geoSource, geoSource.rawValue)) ?? .loyalsoldier
        includePrereleaseCores = c.get(.includePrereleaseCores, includePrereleaseCores)
        legacyAllowInsecure = c.get(.legacyAllowInsecure, legacyAllowInsecure)
    }
}

// MARK: - Root document

/// Everything NoXray persists (state.json).
public struct AppStore: Codable {
    public var version = 1
    public var nodes: [Node] = []
    public var subscriptions: [ProxySubscription] = []
    public var chains: [ProxyChain] = []
    public var routing = RoutingSettings()
    public var settings = AppSettings()
    public var selected: Target?

    public init() {}
}

extension AppStore {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = c.get(.version, version)
        nodes = c.get(.nodes, nodes)
        subscriptions = c.get(.subscriptions, subscriptions)
        chains = c.get(.chains, chains)
        routing = c.get(.routing, routing)
        settings = c.get(.settings, settings)
        selected = try? c.decodeIfPresent(Target.self, forKey: .selected)
    }
}
