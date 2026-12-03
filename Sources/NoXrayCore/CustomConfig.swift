import Foundation

/// Support for "custom" nodes: raw Xray outbounds or full Xray JSON configs
/// (common in Iranian subscriptions, often with fragment/dialerProxy chains inside).
public enum CustomConfig {
    static let nonProxyProtocols: Set<String> = ["freedom", "blackhole", "dns", "loopback", "direct", "block", "tunnel", "dokodemo-door"]

    /// Creates nodes from pasted/downloaded JSON: a full config, an array of configs,
    /// a single outbound or an array of outbounds.
    public static func nodes(fromJSON json: JSON) -> [Node] {
        switch json {
        case .array(let elements):
            var result: [Node] = []
            for (index, element) in elements.enumerated() {
                guard let object = element.objectValue else { continue }
                if object["outbounds"] != nil {
                    if let made = node(fromConfig: object, fallbackName: "Config \(index + 1)") { result.append(made) }
                } else if object["protocol"] != nil {
                    if let made = node(fromOutbound: object, fallbackName: "Outbound \(index + 1)") { result.append(made) }
                }
            }
            return result
        case .object(let object):
            if object["outbounds"] != nil {
                return node(fromConfig: object, fallbackName: "Custom config").map { [$0] } ?? []
            }
            if object["protocol"] != nil {
                return node(fromOutbound: object, fallbackName: "Custom outbound").map { [$0] } ?? []
            }
            return []
        default:
            return []
        }
    }

    static func node(fromConfig config: JSONObject, fallbackName: String) -> Node? {
        let list = (config["outbounds"]?.arrayValue ?? []).compactMap { $0.objectValue }
        guard let mainIndex = mainOutboundIndex(list) else { return nil }
        var node = Node()
        node.proto = .custom
        let remark = config["remarks"]?.stringValue ?? config["ps"]?.stringValue ?? config["name"]?.stringValue ?? ""
        node.name = remark.trimmed.isEmpty ? fallbackName : remark.trimmed
        node.customJSON = JSON.object(config).serialized(pretty: true)
        let info = describe(list[mainIndex])
        node.address = info.address
        node.port = info.port
        return node
    }

    static func node(fromOutbound outbound: JSONObject, fallbackName: String) -> Node? {
        let proto = (outbound["protocol"]?.stringValue ?? "").lowercased()
        guard !nonProxyProtocols.contains(proto) else { return nil }
        var node = Node()
        node.proto = .custom
        let tag = outbound["tag"]?.stringValue ?? ""
        node.name = tag.isEmpty || tag == "proxy" ? fallbackName : tag
        node.customJSON = JSON.object(outbound).serialized(pretty: true)
        let info = describe(outbound)
        node.address = info.address
        node.port = info.port
        return node
    }

    /// The list of outbounds contained in a custom node's JSON.
    public static func outbounds(from text: String) throws -> [JSONObject] {
        let json = try JSON.parse(text)
        switch json {
        case .array(let elements):
            return elements.compactMap { $0.objectValue }
        case .object(let object):
            if let list = object["outbounds"]?.arrayValue { return list.compactMap { $0.objectValue } }
            if object["protocol"] != nil { return [object] }
            throw ConfigBuildError("The JSON has no “outbounds” array and isn't an outbound object.")
        default:
            throw ConfigBuildError("Expected a JSON object or array.")
        }
    }

    /// Index of the outbound that carries proxied traffic: tag "proxy", else the first non-direct one.
    public static func mainOutboundIndex(_ list: [JSONObject]) -> Int? {
        if let index = list.firstIndex(where: { $0["tag"]?.stringValue == "proxy" }) { return index }
        return list.firstIndex { !nonProxyProtocols.contains(($0["protocol"]?.stringValue ?? "").lowercased()) }
    }

    /// Protocol / address / port of an outbound, for display.
    public static func describe(_ outbound: JSONObject) -> (proto: String, address: String, port: Int) {
        let proto = outbound["protocol"]?.stringValue ?? "?"
        guard let settings = outbound["settings"] else { return (proto, "", 0) }
        if let first = settings["vnext"]?[0] {
            return (proto, first["address"]?.stringValue ?? "", first["port"]?.intValue ?? 0)
        }
        if let first = settings["servers"]?[0] {
            return (proto, first["address"]?.stringValue ?? "", first["port"]?.intValue ?? 0)
        }
        if let address = settings["address"]?.stringValue {
            return (proto, address, settings["port"]?.intValue ?? 0)
        }
        if let endpoint = settings["peers"]?[0]?["endpoint"]?.stringValue {
            let hp = ProxyLink.splitHostPort(endpoint)
            return (proto, hp.host, Int(hp.port) ?? 0)
        }
        return (proto, "", 0)
    }

    static func references(_ outbound: JSONObject) -> [String] {
        var refs: [String] = []
        if let dialer = outbound["streamSettings"]?["sockopt"]?["dialerProxy"]?.stringValue, !dialer.isEmpty {
            refs.append(dialer)
        }
        if let proxy = outbound["proxySettings"]?["tag"]?.stringValue, !proxy.isEmpty {
            refs.append(proxy)
        }
        return refs
    }

    static func rewriteReferences(_ outbound: JSONObject, map: [String: String]) -> JSONObject {
        var o = outbound
        if var stream = o["streamSettings"]?.objectValue,
           var sockopt = stream["sockopt"]?.objectValue,
           let dialer = sockopt["dialerProxy"]?.stringValue,
           let renamed = map[dialer] {
            sockopt["dialerProxy"] = .string(renamed)
            stream["sockopt"] = .object(sockopt)
            o["streamSettings"] = .object(stream)
        }
        if var proxySettings = o["proxySettings"]?.objectValue,
           let tag = proxySettings["tag"]?.stringValue,
           let renamed = map[tag] {
            proxySettings["tag"] = .string(renamed)
            o["proxySettings"] = .object(proxySettings)
        }
        return o
    }

    static func settingDialerProxy(_ outbound: JSONObject, _ dialer: String) -> JSONObject {
        var o = outbound
        var stream = o["streamSettings"]?.objectValue ?? JSONObject()
        var sockopt = stream["sockopt"]?.objectValue ?? JSONObject()
        sockopt["dialerProxy"] = .string(dialer)
        stream["sockopt"] = .object(sockopt)
        o["streamSettings"] = .object(stream)
        return o
    }

    /// Outbounds for a custom node: the main one is tagged `tag`, the outbounds it depends on
    /// (through dialerProxy / proxySettings) are renamed `tag~original` and kept.
    /// If `dialerProxy` is set, it is attached to the innermost outbound of that dependency chain.
    static func buildOutbounds(json text: String, tag: String, dialerProxy: String?) throws -> [JSON] {
        let list = try outbounds(from: text)
        guard let mainIndex = mainOutboundIndex(list) else {
            throw ConfigBuildError("This custom config has no proxy outbound.")
        }
        var indexByTag: [String: Int] = [:]
        for (index, outbound) in list.enumerated() {
            if let t = outbound["tag"]?.stringValue, !t.isEmpty, indexByTag[t] == nil { indexByTag[t] = index }
        }

        // Collect the main outbound and everything it (transitively) dials through.
        var included: [Int] = []
        var queue = [mainIndex]
        var seen = Set<Int>()
        while !queue.isEmpty {
            let index = queue.removeFirst()
            guard !seen.contains(index) else { continue }
            seen.insert(index)
            included.append(index)
            for ref in references(list[index]) {
                if let next = indexByTag[ref], !seen.contains(next) { queue.append(next) }
            }
        }

        var tagMap: [String: String] = [:]
        for index in included {
            let original = list[index]["tag"]?.stringValue ?? ""
            guard !original.isEmpty else { continue }
            tagMap[original] = index == mainIndex ? tag : "\(tag)~\(original)"
        }

        var result: [JSONObject] = []
        for index in included {
            var outbound = rewriteReferences(list[index], map: tagMap)
            let original = list[index]["tag"]?.stringValue ?? ""
            if index == mainIndex {
                outbound["tag"] = .string(tag)
            } else {
                outbound["tag"] = .string(tagMap[original] ?? "\(tag)~\(index)")
            }
            result.append(outbound)
        }

        if let dialer = dialerProxy, !result.isEmpty {
            var current = 0
            var steps = 0
            while steps < 16 {
                steps += 1
                let nextIndex = references(result[current]).compactMap { ref in
                    result.firstIndex { $0["tag"]?.stringValue == ref }
                }.first
                guard let next = nextIndex, next != current else { break }
                current = next
            }
            result[current] = settingDialerProxy(result[current], dialer)
        }
        return result.map { .object($0) }
    }
}
