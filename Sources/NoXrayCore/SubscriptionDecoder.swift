import Foundation

public struct SubscriptionResult {
    public var nodes: [Node] = []
    public var failures: [String] = []
    public var format = ""
    public init() {}
}

/// Traffic/expiry information from the `subscription-userinfo` response header.
public struct SubscriptionUsage: Equatable {
    public var upload: Int64?
    public var download: Int64?
    public var total: Int64?
    public var expire: Date?
    public init() {}
}

public enum SubscriptionDecoder {
    /// Decodes a subscription body: base64 or plain share links, or Xray JSON configs.
    public static func decode(_ data: Data) -> SubscriptionResult {
        var text = String(decoding: data, as: UTF8.self).trimmed
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var result = SubscriptionResult()
        guard !text.isEmpty else {
            result.failures.append("The subscription is empty.")
            return result
        }

        if text.hasPrefix("[") || text.hasPrefix("{"), let json = try? JSON.parse(text) {
            result.format = "Xray JSON"
            result.nodes = CustomConfig.nodes(fromJSON: json)
            if result.nodes.isEmpty { result.failures.append("The JSON doesn't contain any proxy outbound.") }
            return result
        }

        if isClashYAML(text) {
            result.format = "Clash YAML"
            result.failures.append("Clash/Mihomo YAML isn't supported. Use the v2ray/base64 version of this subscription (many panels serve it when the URL ends in ?format=v2ray or for a v2rayN User-Agent).")
            return result
        }

        var linksText = text
        if text.contains("://") {
            result.format = "Share links"
        } else if let decoded = Base64.decodeString(text)?.trimmed {
            if decoded.hasPrefix("[") || decoded.hasPrefix("{"), let json = try? JSON.parse(decoded) {
                result.format = "Xray JSON (base64)"
                result.nodes = CustomConfig.nodes(fromJSON: json)
                return result
            }
            result.format = "Base64 share links"
            linksText = decoded
        } else {
            result.failures.append("Unrecognized subscription format.")
            return result
        }

        let parsed = ProxyLink.parseMany(linksText)
        result.nodes = parsed.nodes
        result.failures = parsed.failures
        if parsed.nodes.isEmpty && parsed.failures.isEmpty {
            result.failures.append("No share links found in the subscription.")
        }
        return result
    }

    static func isClashYAML(_ text: String) -> Bool {
        text.contains("proxies:") && (text.contains("- name:") || text.contains("proxy-groups:"))
    }

    /// Parses `upload=123; download=456; total=789; expire=1700000000`.
    public static func parseUserInfo(_ header: String) -> SubscriptionUsage {
        var usage = SubscriptionUsage()
        for part in header.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard kv.count == 2 else { continue }
            let number = kv[1].split(separator: ".").first.map { Int64($0) } ?? nil
            switch kv[0].lowercased() {
            case "upload": usage.upload = number
            case "download": usage.download = number
            case "total": usage.total = number
            case "expire":
                if let seconds = number, seconds > 0 { usage.expire = Date(timeIntervalSince1970: TimeInterval(seconds)) }
            default: break
            }
        }
        return usage
    }

    /// Decodes the `profile-title` header (plain or `base64:...`).
    public static func decodeProfileTitle(_ header: String) -> String? {
        let value = header.trimmed
        guard !value.isEmpty else { return nil }
        if value.lowercased().hasPrefix("base64:") {
            return Base64.decodeString(String(value.dropFirst("base64:".count)))?.trimmed
        }
        return value
    }

    /// Applies include/exclude regular expressions to node names.
    public static func filter(_ nodes: [Node], include: String, exclude: String) -> [Node] {
        let includeRegex = include.trimmed.isEmpty ? nil : try? NSRegularExpression(pattern: include, options: [.caseInsensitive])
        let excludeRegex = exclude.trimmed.isEmpty ? nil : try? NSRegularExpression(pattern: exclude, options: [.caseInsensitive])
        return nodes.filter { node in
            let name = node.name
            let range = NSRange(name.startIndex..<name.endIndex, in: name)
            if let regex = includeRegex, regex.firstMatch(in: name, options: [], range: range) == nil { return false }
            if let regex = excludeRegex, regex.firstMatch(in: name, options: [], range: range) != nil { return false }
            return true
        }
    }

    /// Keeps node IDs stable across refreshes so selections, chains and rules keep working.
    public static func reconcile(old: [Node], new: [Node], subscriptionID: UUID) -> [Node] {
        var byIdentity: [String: Node] = [:]
        var byServer: [String: Node] = [:]
        for node in old {
            if byIdentity[node.identityKey] == nil { byIdentity[node.identityKey] = node }
            if byServer[node.serverKey] == nil { byServer[node.serverKey] = node }
        }
        var used = Set<UUID>()
        return new.map { (incoming: Node) -> Node in
            var node = incoming
            node.subscriptionID = subscriptionID
            if let match = byIdentity[node.identityKey], !used.contains(match.id) {
                node.id = match.id
                node.createdAt = match.createdAt
            } else if let match = byServer[node.serverKey], !used.contains(match.id) {
                node.id = match.id
                node.createdAt = match.createdAt
            }
            used.insert(node.id)
            return node
        }
    }
}
