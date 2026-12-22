import Foundation
import SystemConfiguration
import NoXrayCore

/// Reads the current network state from configd (no subprocesses).
enum NetworkInfo {
    private static func value(_ key: String) -> [String: Any]? {
        guard let store = SCDynamicStoreCreate(nil, "NoXray" as CFString, nil, nil) else { return nil }
        return SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any]
    }

    private static func primary(_ key: String) -> String? {
        value("State:/Network/Global/IPv4")?[key] as? String ?? value("State:/Network/Global/IPv6")?[key] as? String
    }

    /// BSD name of the interface that carries the default route, e.g. "en0".
    static func primaryInterface() -> String? {
        guard let name = primary("PrimaryInterface"), !name.isEmpty else {
            return nil
        }
        return name
    }

    /// The network's DNS servers (IPv4 first), ignoring the given addresses. While NoXray's TUN
    /// owns the system DNS, the global list only holds the TUN address; then the primary
    /// service's own (DHCP) servers are used.
    static func dnsServers(excluding excluded: Set<String>) -> [String] {
        let global = clean(value("State:/Network/Global/DNS")?["ServerAddresses"] as? [String], excluding: excluded)
        if !global.isEmpty { return global }
        guard let service = primary("PrimaryService") else { return [] }
        return clean(value("State:/Network/Service/\(service)/DNS")?["ServerAddresses"] as? [String], excluding: excluded)
    }

    /// DNS servers the primary service got from the network itself (DHCP/RA). Unlike the global
    /// list, they don't change when NoXray (or the user) sets DNS servers by hand, so they tell
    /// whether the Mac joined a different network.
    static func networkProvidedDNS() -> [String] {
        guard let service = primary("PrimaryService") else { return [] }
        return clean(value("State:/Network/Service/\(service)/DNS")?["ServerAddresses"] as? [String], excluding: [])
    }

    private static func clean(_ list: [String]?, excluding excluded: Set<String>) -> [String] {
        let usable = (list ?? []).filter { address in
            let lower = address.lowercased()
            return address.isIPAddress && !excluded.contains(address) && !address.contains("%")
                && !lower.hasPrefix("fe80:") && !address.hasPrefix("127.") && address != "::1"
        }
        return usable.filter { !$0.contains(":") } + usable.filter { $0.contains(":") }
    }
}
