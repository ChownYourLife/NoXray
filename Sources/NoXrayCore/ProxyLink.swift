import Foundation

public enum ProxyLinkError: Error, LocalizedError {
    case unsupportedScheme(String)
    case malformed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedScheme(let scheme): return "Unsupported link type “\(scheme)://”."
        case .malformed(let reason): return "Malformed link: \(reason)."
        }
    }
}

/// The pieces of a `scheme://userinfo@host:port/path?query#fragment` link.
/// Hand-rolled because real-world links are often not valid URLs (raw emoji/Persian
/// names, unescaped base64, port ranges), which makes URLComponents give up.
struct LinkParts {
    var scheme = ""
    var userinfo: String?
    var host = ""
    var portString = ""
    var path = ""
    /// Keys are lower-cased; values are percent-decoded.
    var query: [String: String] = [:]
    var fragment = ""

    var port: Int? {
        let digits = portString.prefix { $0.isASCII && $0.isNumber }
        return Int(digits)
    }

    /// First non-empty value among the given (case-insensitive) keys.
    func q(_ keys: String...) -> String {
        for key in keys {
            if let value = query[key.lowercased()], !value.trimmed.isEmpty { return value.trimmed }
        }
        return ""
    }
}

public enum ProxyLink {
    public static let supportedSchemes: Set<String> = [
        "vless", "vmess", "trojan", "ss", "socks", "socks5", "hysteria2", "hy2", "wireguard", "wg",
    ]

    /// Parses one share link into a node.
    public static func parse(_ raw: String) throws -> Node {
        let link = raw.trimmed
        guard let separator = link.range(of: "://") else {
            throw ProxyLinkError.malformed("missing “://”")
        }
        let scheme = link[..<separator.lowerBound].lowercased()
        switch scheme {
        case "vless": return try parseVLESS(link)
        case "vmess": return try parseVMess(link)
        case "trojan": return try parseTrojan(link)
        case "ss": return try parseShadowsocks(link)
        case "socks", "socks5": return try parseSocks(link)
        case "hysteria2", "hy2": return try parseHysteria2(link)
        case "wireguard", "wg": return try parseWireGuard(link)
        default: throw ProxyLinkError.unsupportedScheme(scheme)
        }
    }

    /// Parses every link found in a block of text (one or more per line).
    public static func parseMany(_ text: String) -> (nodes: [Node], failures: [String]) {
        var nodes: [Node] = []
        var failures: [String] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmed
            guard !line.isEmpty, line.contains("://") else { continue }
            let candidates: [String]
            if line.components(separatedBy: "://").count > 2 {
                candidates = line.components(separatedBy: .whitespaces).filter { $0.contains("://") }
            } else {
                candidates = [line]
            }
            for candidate in candidates {
                do {
                    nodes.append(try parse(candidate))
                } catch {
                    let preview = candidate.count > 48 ? String(candidate.prefix(48)) + "…" : candidate
                    failures.append("\(preview) — \(error.localizedDescription)")
                }
            }
        }
        return (nodes, failures)
    }

    // MARK: - Splitting

    static func split(_ raw: String) throws -> LinkParts {
        let link = raw.trimmed
        guard let separator = link.range(of: "://") else { throw ProxyLinkError.malformed("missing “://”") }
        var parts = LinkParts()
        parts.scheme = link[..<separator.lowerBound].lowercased()
        var rest = String(link[separator.upperBound...])
        if let hash = rest.firstIndex(of: "#") {
            parts.fragment = Percent.decode(String(rest[rest.index(after: hash)...])).trimmed
            rest = String(rest[..<hash])
        }
        if let question = rest.firstIndex(of: "?") {
            parts.query = parseQuery(String(rest[rest.index(after: question)...]))
            rest = String(rest[..<question])
        }
        var hostPart = rest
        if let at = rest.lastIndex(of: "@") {
            parts.userinfo = String(rest[..<at])
            hostPart = String(rest[rest.index(after: at)...])
        }
        if let slash = hostPart.firstIndex(of: "/") {
            parts.path = String(hostPart[slash...])
            hostPart = String(hostPart[..<slash])
        }
        let hp = splitHostPort(hostPart)
        parts.host = Percent.decode(hp.host).trimmed
        parts.portString = hp.port
        return parts
    }

    static func splitHostPort(_ s: String) -> (host: String, port: String) {
        let value = s.trimmed
        if value.hasPrefix("["), let close = value.firstIndex(of: "]") {
            let host = String(value[value.index(after: value.startIndex)..<close])
            let after = value[value.index(after: close)...]
            return (host, after.hasPrefix(":") ? String(after.dropFirst()) : "")
        }
        if let colon = value.lastIndex(of: ":") {
            return (String(value[..<colon]), String(value[value.index(after: colon)...]))
        }
        return (value, "")
    }

    static func parseQuery(_ query: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in query.split(separator: "&", omittingEmptySubsequences: true) {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let rawKey = kv.first else { continue }
            let key = Percent.decode(String(rawKey)).trimmed.lowercased()
            let value = kv.count > 1 ? Percent.decode(String(kv[1])) : ""
            if !key.isEmpty { result[key] = value }
        }
        return result
    }

    static func isTruthy(_ value: String) -> Bool {
        ["1", "true", "yes", "on"].contains(value.lowercased())
    }

    /// Normalizes certificate fingerprints to plain lower-case hex, comma separated.
    static func normalizePin(_ value: String) -> String {
        value.splitList(separators: ",;")
            .map { $0.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: " ", with: "").lowercased() }
            .filter { !$0.isEmpty }
            .joined(separator: ",")
    }

    static func fillEndpoint(_ node: inout Node, _ parts: LinkParts) throws {
        node.address = parts.host
        guard !node.address.isEmpty else { throw ProxyLinkError.malformed("missing server address") }
        guard let port = parts.port, (1...65535).contains(port) else {
            throw ProxyLinkError.malformed("invalid port “\(parts.portString)”")
        }
        node.port = port
    }

    /// Reads transport (type/path/host/...) and security (TLS/REALITY) parameters.
    static func applyStreamParameters(_ p: LinkParts, to node: inout Node, defaultSecurity: String) {
        var t = TransportSettings()
        let type = p.q("type", "net", "network")
        t.network = TransportSettings.normalize(type.isEmpty ? "tcp" : type)
        let header = p.q("headertype", "header")
        t.headerType = header.isEmpty ? "none" : header
        t.host = p.q("host")
        t.path = p.q("path")
        t.serviceName = p.q("servicename")
        t.authority = p.q("authority")
        let mode = p.q("mode")
        switch t.network {
        case "grpc":
            t.grpcMultiMode = mode.lowercased() == "multi"
            if t.serviceName.isEmpty, !t.path.isEmpty {
                t.serviceName = t.path.hasPrefix("/") ? String(t.path.dropFirst()) : t.path
                t.path = ""
            }
        case "xhttp":
            t.xhttpMode = mode
            t.xhttpExtra = p.q("extra")
        case "kcp":
            t.kcpSeed = p.q("seed")
            t.kcpMTU = Int(p.q("mtu")) ?? 0
            t.kcpTTI = Int(p.q("tti")) ?? 0
        default:
            break
        }
        node.transport = t

        var s = TLSSettings()
        var security = p.q("security").lowercased()
        if security == "xtls" { security = "tls" }
        s.security = security.isEmpty ? defaultSecurity : security
        s.sni = p.q("sni", "peer", "servername")
        s.alpn = p.q("alpn")
        s.fingerprint = p.q("fp", "fingerprint")
        s.allowInsecure = isTruthy(p.q("allowinsecure", "insecure", "allow_insecure", "skip-cert-verify"))
        s.pinnedPeerCertSha256 = normalizePin(p.q("pcs", "pinnedpeercertsha256", "pinsha256"))
        s.verifyPeerCertByName = p.q("vcn", "verifypeercertbyname")
        s.echConfigList = p.q("ech")
        s.realityPublicKey = p.q("pbk", "publickey")
        s.realityShortId = p.q("sid", "shortid")
        s.realitySpiderX = p.q("spx", "spiderx")
        s.realityMldsa65Verify = p.q("pqv", "mldsa65verify")
        node.tls = s
        node.finalmaskJSON = p.q("fm", "finalmask")
    }

    // MARK: - VLESS

    static func parseVLESS(_ link: String) throws -> Node {
        let p = try split(link)
        var node = Node()
        node.proto = .vless
        node.uuid = Percent.decode(p.userinfo ?? "").trimmed
        guard !node.uuid.isEmpty else { throw ProxyLinkError.malformed("missing user id") }
        try fillEndpoint(&node, p)
        let encryption = p.q("encryption")
        node.encryption = encryption.isEmpty ? "none" : encryption
        node.flow = p.q("flow")
        applyStreamParameters(p, to: &node, defaultSecurity: "none")
        node.name = p.fragment
        return node
    }

    // MARK: - Trojan

    static func parseTrojan(_ link: String) throws -> Node {
        let p = try split(link)
        var node = Node()
        node.proto = .trojan
        node.password = Percent.decode(p.userinfo ?? "")
        guard !node.password.isEmpty else { throw ProxyLinkError.malformed("missing password") }
        try fillEndpoint(&node, p)
        applyStreamParameters(p, to: &node, defaultSecurity: "tls")
        node.name = p.fragment
        return node
    }

    // MARK: - VMess

    static func parseVMess(_ link: String) throws -> Node {
        let link = link.trimmed
        let body = String(link.dropFirst("vmess://".count))
        var payload = body
        var fragment = ""
        if let hash = payload.firstIndex(of: "#") {
            fragment = Percent.decode(String(payload[payload.index(after: hash)...])).trimmed
            payload = String(payload[..<hash])
        }
        var queryString = ""
        if let question = payload.firstIndex(of: "?") {
            queryString = String(payload[payload.index(after: question)...])
            payload = String(payload[..<question])
        }

        // 1) v2rayN style: base64(JSON)
        if let decoded = Base64.decodeString(Percent.decode(payload))?.trimmed, decoded.hasPrefix("{"),
           let json = try? JSON.parse(decoded), let object = json.objectValue {
            var node = try vmessFromJSON(object)
            if node.name.isEmpty { node.name = fragment }
            return node
        }

        // 2) Shadowrocket style: base64(security:uuid@host:port)?remarks=...&obfs=websocket&tls=1
        if let decoded = Base64.decodeString(Percent.decode(payload)), decoded.contains("@"),
           let at = decoded.lastIndex(of: "@") {
            let credentials = String(decoded[..<at])
            let hp = splitHostPort(String(decoded[decoded.index(after: at)...]))
            var node = Node()
            node.proto = .vmess
            if let colon = credentials.firstIndex(of: ":") {
                node.method = String(credentials[..<colon])
                node.uuid = String(credentials[credentials.index(after: colon)...])
            } else {
                node.uuid = credentials
                node.method = "auto"
            }
            node.address = hp.host
            guard let port = Int(hp.port), (1...65535).contains(port), !node.address.isEmpty else {
                throw ProxyLinkError.malformed("invalid VMess endpoint")
            }
            node.port = port
            let q = LinkParts(query: parseQuery(queryString))
            node.name = q.q("remarks", "remark").isEmpty ? fragment : q.q("remarks", "remark")
            let obfs = q.q("obfs").lowercased()
            if obfs == "websocket" || obfs == "ws" {
                node.transport.network = "ws"
                node.transport.host = q.q("obfsparam", "host")
                node.transport.path = q.q("path")
            } else if obfs == "grpc" {
                node.transport.network = "grpc"
                node.transport.serviceName = q.q("path", "servicename")
            }
            if isTruthy(q.q("tls")) {
                node.tls.security = "tls"
                node.tls.sni = q.q("peer", "sni")
                node.tls.allowInsecure = isTruthy(q.q("allowinsecure", "insecure"))
            }
            return node
        }

        // 3) Standard URL form: vmess://uuid@host:port?type=ws&security=tls#name
        if body.contains("@") {
            let p = try split(link)
            var node = Node()
            node.proto = .vmess
            node.uuid = Percent.decode(p.userinfo ?? "").trimmed
            guard !node.uuid.isEmpty else { throw ProxyLinkError.malformed("missing user id") }
            try fillEndpoint(&node, p)
            let encryption = p.q("encryption")
            node.method = encryption.isEmpty ? "auto" : encryption
            applyStreamParameters(p, to: &node, defaultSecurity: "none")
            node.name = p.fragment
            return node
        }
        throw ProxyLinkError.malformed("unrecognized VMess format")
    }

    static func vmessFromJSON(_ o: JSONObject) throws -> Node {
        func str(_ key: String) -> String {
            switch o[key] {
            case .string(let s)?: return s.trimmed
            case .int(let i)?: return String(i)
            case .double(let d)?: return String(Int(exactly: d.rounded()) ?? 0)
            case .bool(let b)?: return b ? "true" : "false"
            case .object?, .array?: return o[key].map { $0.serialized(pretty: false) } ?? ""
            default: return ""
            }
        }
        var node = Node()
        node.proto = .vmess
        node.name = str("ps")
        node.address = str("add")
        node.port = Int(str("port")) ?? 0
        node.uuid = str("id")
        let security = str("scy")
        node.method = security.isEmpty ? "auto" : security
        guard !node.address.isEmpty, !node.uuid.isEmpty, (1...65535).contains(node.port) else {
            throw ProxyLinkError.malformed("VMess JSON is missing address, port or id")
        }

        var t = TransportSettings()
        t.network = TransportSettings.normalize(str("net"))
        let type = str("type")
        t.host = str("host")
        t.path = str("path")
        switch t.network {
        case "grpc":
            t.serviceName = t.path
            t.path = ""
            t.grpcMultiMode = type.lowercased() == "multi"
            t.authority = str("authority")
        case "kcp":
            t.headerType = type.isEmpty ? "none" : type
            t.kcpSeed = t.path
            t.path = ""
        case "tcp":
            t.headerType = type.isEmpty ? "none" : type
        case "xhttp":
            t.xhttpMode = (type == "none") ? "" : type
            t.xhttpExtra = str("extra")
        default:
            break
        }
        node.transport = t

        var s = TLSSettings()
        let tls = str("tls").lowercased()
        s.security = (tls == "tls" || tls == "reality") ? tls : "none"
        s.sni = str("sni")
        s.alpn = str("alpn")
        s.fingerprint = str("fp")
        s.allowInsecure = isTruthy(str("allowInsecure")) || isTruthy(str("insecure"))
        s.pinnedPeerCertSha256 = normalizePin(str("pcs"))
        s.echConfigList = str("ech")
        s.realityPublicKey = str("pbk")
        s.realityShortId = str("sid")
        s.realitySpiderX = str("spx")
        node.tls = s
        return node
    }

    // MARK: - Shadowsocks

    static func parseShadowsocks(_ link: String) throws -> Node {
        var node = Node()
        node.proto = .shadowsocks
        var main = String(link.trimmed.dropFirst("ss://".count))
        if let hash = main.firstIndex(of: "#") {
            node.name = Percent.decode(String(main[main.index(after: hash)...])).trimmed
            main = String(main[..<hash])
        }
        var queryString = ""
        if let question = main.firstIndex(of: "?") {
            queryString = String(main[main.index(after: question)...])
            main = String(main[..<question])
        }
        while main.hasSuffix("/") { main.removeLast() }
        let query = parseQuery(queryString)
        if let plugin = query["plugin"], !plugin.trimmed.isEmpty {
            let name = plugin.split(separator: ";").first.map(String.init) ?? plugin
            throw ProxyLinkError.malformed("Shadowsocks plugin “\(name)” isn't supported by Xray")
        }

        let credentials: String
        let hostPort: String
        if let at = main.lastIndex(of: "@") {
            let userinfo = Percent.decode(String(main[..<at]))
            hostPort = String(main[main.index(after: at)...])
            if userinfo.contains(":") {
                credentials = userinfo
            } else if let decoded = Base64.decodeString(userinfo) {
                credentials = decoded
            } else {
                throw ProxyLinkError.malformed("can't decode Shadowsocks credentials")
            }
        } else {
            // Legacy: ss://base64(method:password@host:port)
            guard let decoded = Base64.decodeString(Percent.decode(main)), let at = decoded.lastIndex(of: "@") else {
                throw ProxyLinkError.malformed("can't decode Shadowsocks link")
            }
            credentials = String(decoded[..<at])
            hostPort = String(decoded[decoded.index(after: at)...])
        }
        guard let colon = credentials.firstIndex(of: ":") else {
            throw ProxyLinkError.malformed("Shadowsocks credentials must be method:password")
        }
        node.method = String(credentials[..<colon]).trimmed.lowercased()
        node.password = String(credentials[credentials.index(after: colon)...])
        let hp = splitHostPort(hostPort)
        node.address = Percent.decode(hp.host).trimmed
        guard !node.address.isEmpty, let port = Int(hp.port.trimmed), (1...65535).contains(port) else {
            throw ProxyLinkError.malformed("invalid Shadowsocks endpoint")
        }
        node.port = port
        guard !node.method.isEmpty, !node.password.isEmpty else {
            throw ProxyLinkError.malformed("missing Shadowsocks method or password")
        }
        return node
    }

    // MARK: - SOCKS

    static func parseSocks(_ link: String) throws -> Node {
        let p = try split(link)
        var node = Node()
        node.proto = .socks
        try fillEndpoint(&node, p)
        if let userinfo = p.userinfo, !userinfo.isEmpty {
            var credentials = Percent.decode(userinfo)
            if !credentials.contains(":"), let decoded = Base64.decodeString(credentials) { credentials = decoded }
            if let colon = credentials.firstIndex(of: ":") {
                node.username = String(credentials[..<colon])
                node.password = String(credentials[credentials.index(after: colon)...])
            } else {
                node.username = credentials
            }
        }
        node.name = p.fragment
        return node
    }

    // MARK: - Hysteria2

    static func parseHysteria2(_ link: String) throws -> Node {
        let p = try split(link)
        var node = Node()
        node.proto = .hysteria2
        node.password = Percent.decode(p.userinfo ?? "")
        node.address = p.host
        guard !node.address.isEmpty else { throw ProxyLinkError.malformed("missing server address") }
        let portSpec = p.portString.trimmed
        if portSpec.isEmpty {
            node.port = 443
        } else {
            let first = portSpec.prefix { $0.isASCII && $0.isNumber }
            guard let port = Int(first), (1...65535).contains(port) else {
                throw ProxyLinkError.malformed("invalid port “\(portSpec)”")
            }
            node.port = port
            if portSpec.contains(",") || portSpec.contains("-") { node.hysteria.hopPorts = portSpec }
        }
        let mport = p.q("mport", "ports")
        if !mport.isEmpty { node.hysteria.hopPorts = mport }
        node.hysteria.hopInterval = Int(p.q("hopinterval", "hop-interval", "hop_interval").filter { $0.isASCII && $0.isNumber }) ?? 0
        node.hysteria.obfsType = p.q("obfs").lowercased()
        node.hysteria.obfsPassword = p.q("obfs-password", "obfspassword", "obfs_password")
        node.hysteria.upMbps = Int(p.q("upmbps", "up").filter { $0.isASCII && $0.isNumber }) ?? 0
        node.hysteria.downMbps = Int(p.q("downmbps", "down").filter { $0.isASCII && $0.isNumber }) ?? 0

        var s = TLSSettings()
        s.security = "tls"
        s.sni = p.q("sni", "peer")
        s.alpn = p.q("alpn")
        s.allowInsecure = isTruthy(p.q("insecure", "allowinsecure"))
        s.pinnedPeerCertSha256 = normalizePin(p.q("pinsha256", "pcs"))
        s.verifyPeerCertByName = p.q("vcn")
        s.echConfigList = p.q("ech")
        node.tls = s
        node.finalmaskJSON = p.q("fm", "finalmask")
        node.name = p.fragment
        return node
    }

    // MARK: - WireGuard

    static func parseWireGuard(_ link: String) throws -> Node {
        let p = try split(link)
        var node = Node()
        node.proto = .wireguard
        try fillEndpoint(&node, p)
        var w = WireGuardSettings()
        w.secretKey = Percent.decode(p.userinfo ?? "").trimmed
        if w.secretKey.isEmpty { w.secretKey = p.q("privatekey", "secretkey") }
        w.publicKey = p.q("publickey", "peer_public_key", "pbk")
        w.preSharedKey = p.q("presharedkey", "psk")
        w.addresses = p.q("address", "addresses", "ip")
        w.reserved = p.q("reserved")
        w.mtu = Int(p.q("mtu")) ?? 1420
        w.keepAlive = Int(p.q("keepalive")) ?? 0
        node.wireguard = w
        guard !w.secretKey.isEmpty, !w.publicKey.isEmpty else {
            throw ProxyLinkError.malformed("WireGuard link needs a private key and the peer public key")
        }
        node.name = p.fragment
        return node
    }
}
