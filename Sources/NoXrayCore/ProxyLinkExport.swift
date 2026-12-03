import Foundation

public extension ProxyLink {
    /// Builds a share link for a node (nil for protocols without a standard link format).
    static func export(_ node: Node) -> String? {
        let host = node.address.contains(":") ? "[\(node.address)]" : node.address
        let name = Percent.encode(node.name)
        switch node.proto {
        case .vless:
            var q: [(String, String)] = [("encryption", node.encryption.isEmpty ? "none" : node.encryption)]
            if !node.flow.isEmpty { q.append(("flow", node.flow)) }
            q += streamQuery(node)
            return "vless://\(Percent.encode(node.uuid))@\(host):\(node.port)?\(queryString(q))#\(name)"

        case .trojan:
            let q = streamQuery(node)
            return "trojan://\(Percent.encode(node.password))@\(host):\(node.port)?\(queryString(q))#\(name)"

        case .vmess:
            return "vmess://" + Base64.encode(vmessJSON(node).serialized(pretty: false))

        case .shadowsocks:
            let userinfo = Base64.encodeURLSafe("\(node.method):\(node.password)")
            return "ss://\(userinfo)@\(host):\(node.port)#\(name)"

        case .socks:
            if node.username.isEmpty { return "socks://\(host):\(node.port)#\(name)" }
            let userinfo = Base64.encodeURLSafe("\(node.username):\(node.password)")
            return "socks://\(userinfo)@\(host):\(node.port)#\(name)"

        case .hysteria2:
            var q: [(String, String)] = []
            if !node.tls.sni.isEmpty { q.append(("sni", node.tls.sni)) }
            if !node.tls.alpn.isEmpty { q.append(("alpn", node.tls.alpn)) }
            if !node.hysteria.obfsType.isEmpty {
                q.append(("obfs", node.hysteria.obfsType))
                q.append(("obfs-password", node.hysteria.obfsPassword))
            }
            if !node.tls.pinnedPeerCertSha256.isEmpty { q.append(("pinSHA256", node.tls.pinnedPeerCertSha256)) }
            if node.tls.allowInsecure { q.append(("insecure", "1")) }
            if !node.hysteria.hopPorts.isEmpty { q.append(("mport", node.hysteria.hopPorts)) }
            if !node.tls.echConfigList.isEmpty { q.append(("ech", node.tls.echConfigList)) }
            if !node.finalmaskJSON.isEmpty { q.append(("fm", node.finalmaskJSON)) }
            let query = q.isEmpty ? "" : "?" + queryString(q)
            return "hysteria2://\(Percent.encode(node.password))@\(host):\(node.port)/\(query)#\(name)"

        case .wireguard:
            let w = node.wireguard
            var q: [(String, String)] = [("publickey", w.publicKey)]
            if !w.addresses.isEmpty { q.append(("address", w.addresses.replacingOccurrences(of: " ", with: ""))) }
            if !w.reserved.isEmpty { q.append(("reserved", w.reserved.replacingOccurrences(of: " ", with: ""))) }
            if !w.preSharedKey.isEmpty { q.append(("presharedkey", w.preSharedKey)) }
            q.append(("mtu", String(w.mtu)))
            return "wireguard://\(Percent.encode(w.secretKey))@\(host):\(node.port)?\(queryString(q))#\(name)"

        case .http, .custom:
            return nil
        }
    }

    static func queryString(_ pairs: [(String, String)]) -> String {
        pairs.map { "\($0.0)=\(Percent.encode($0.1))" }.joined(separator: "&")
    }

    /// type/security/... parameters shared by VLESS, Trojan and URL-style VMess.
    static func streamQuery(_ node: Node) -> [(String, String)] {
        var q: [(String, String)] = []
        let t = node.transport
        let s = node.tls
        q.append(("security", s.security.isEmpty ? "none" : s.security))
        if s.security == "tls" || s.security == "reality" {
            if !s.sni.isEmpty { q.append(("sni", s.sni)) }
            q.append(("fp", s.fingerprint.isEmpty ? "chrome" : s.fingerprint))
            if !s.alpn.isEmpty { q.append(("alpn", s.alpn)) }
        }
        if s.security == "tls" {
            if !s.echConfigList.isEmpty { q.append(("ech", s.echConfigList)) }
            if !s.pinnedPeerCertSha256.isEmpty { q.append(("pcs", s.pinnedPeerCertSha256)) }
            if !s.verifyPeerCertByName.isEmpty { q.append(("vcn", s.verifyPeerCertByName)) }
            if s.allowInsecure { q.append(("allowInsecure", "1")) }
        }
        if s.security == "reality" {
            q.append(("pbk", s.realityPublicKey))
            if !s.realityShortId.isEmpty { q.append(("sid", s.realityShortId)) }
            if !s.realitySpiderX.isEmpty { q.append(("spx", s.realitySpiderX)) }
            if !s.realityMldsa65Verify.isEmpty { q.append(("pqv", s.realityMldsa65Verify)) }
        }
        let network = TransportSettings.normalize(t.network)
        q.append(("type", network))
        switch network {
        case "tcp":
            if t.headerType == "http" {
                q.append(("headerType", "http"))
                if !t.host.isEmpty { q.append(("host", t.host)) }
                if !t.path.isEmpty { q.append(("path", t.path)) }
            }
        case "ws", "httpupgrade":
            if !t.host.isEmpty { q.append(("host", t.host)) }
            q.append(("path", t.path.isEmpty ? "/" : t.path))
        case "xhttp":
            if !t.host.isEmpty { q.append(("host", t.host)) }
            q.append(("path", t.path.isEmpty ? "/" : t.path))
            if !t.xhttpMode.isEmpty { q.append(("mode", t.xhttpMode)) }
            if !t.xhttpExtra.isEmpty { q.append(("extra", t.xhttpExtra)) }
        case "grpc":
            q.append(("serviceName", t.serviceName))
            q.append(("mode", t.grpcMultiMode ? "multi" : "gun"))
            if !t.authority.isEmpty { q.append(("authority", t.authority)) }
        case "kcp":
            if t.headerType != "none", !t.headerType.isEmpty { q.append(("headerType", t.headerType)) }
            if !t.kcpSeed.isEmpty { q.append(("seed", t.kcpSeed)) }
            if t.kcpMTU > 0 { q.append(("mtu", String(t.kcpMTU))) }
            if t.kcpTTI > 0 { q.append(("tti", String(t.kcpTTI))) }
        default:
            break
        }
        if !node.finalmaskJSON.isEmpty { q.append(("fm", node.finalmaskJSON)) }
        return q
    }

    /// v2rayN-compatible VMess JSON.
    static func vmessJSON(_ node: Node) -> JSON {
        let t = node.transport
        let network = TransportSettings.normalize(t.network)
        var o = JSONObject()
        o["v"] = "2"
        o["ps"] = .string(node.name)
        o["add"] = .string(node.address)
        o["port"] = .string(String(node.port))
        o["id"] = .string(node.uuid)
        o["aid"] = "0"
        o["scy"] = .string(node.method.isEmpty ? "auto" : node.method)
        o["net"] = .string(network)
        switch network {
        case "grpc":
            o["type"] = .string(t.grpcMultiMode ? "multi" : "gun")
            o["path"] = .string(t.serviceName)
            o["host"] = .string(t.authority)
        case "kcp":
            o["type"] = .string(t.headerType.isEmpty ? "none" : t.headerType)
            o["path"] = .string(t.kcpSeed)
            o["host"] = ""
        case "xhttp":
            o["type"] = .string(t.xhttpMode.isEmpty ? "auto" : t.xhttpMode)
            o["host"] = .string(t.host)
            o["path"] = .string(t.path)
        default:
            o["type"] = .string(t.headerType.isEmpty ? "none" : t.headerType)
            o["host"] = .string(t.host)
            o["path"] = .string(t.path)
        }
        o["tls"] = .string(node.tls.security == "none" ? "" : node.tls.security)
        o["sni"] = .string(node.tls.sni)
        o["alpn"] = .string(node.tls.alpn)
        o["fp"] = .string(node.tls.fingerprint)
        if !node.tls.pinnedPeerCertSha256.isEmpty { o["pcs"] = .string(node.tls.pinnedPeerCertSha256) }
        if node.tls.security == "reality" {
            o["pbk"] = .string(node.tls.realityPublicKey)
            o["sid"] = .string(node.tls.realityShortId)
            o["spx"] = .string(node.tls.realitySpiderX)
        }
        return .object(o)
    }
}
