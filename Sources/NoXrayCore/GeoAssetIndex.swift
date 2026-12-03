import Foundation

/// Answers "does geosite.dat contain `category-ir`?" without loading the protobuf.
///
/// Xray refuses to start when a rule references a tag that isn't in the .dat file, and the
/// available tags differ between providers (Loyalsoldier, Chocolate4U, v2fly). Presets use this
/// to only include tags that exist; custom rules use it to give a clear error up front.
public final class GeoAssetIndex {
    public let directory: URL
    private var cache: [String: Data] = [:]
    private let lock = NSLock()

    public init(directory: URL) {
        self.directory = directory
    }

    public func fileExists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path)
    }

    private func data(for file: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[file] { return cached }
        let url = directory.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        cache[file] = data
        return data
    }

    /// True if `file` contains a list whose code is `tag` (case-insensitive, `@attr` suffix ignored).
    public func contains(file: String, tag: String) -> Bool {
        guard let data = data(for: file) else { return false }
        var code = tag.trimmed
        if let at = code.firstIndex(of: "@") { code = String(code[..<at]) }
        if code.hasPrefix("!") { code.removeFirst() }
        guard !code.isEmpty else { return false }
        for variant in Set([code.uppercased(), code.lowercased(), code]) {
            let bytes = Array(variant.utf8)
            guard bytes.count < 128 else { continue }
            // Protobuf: field 1 (country_code), wire type 2, one-byte length, then the bytes.
            var pattern = Data([0x0A, UInt8(bytes.count)])
            pattern.append(contentsOf: bytes)
            if data.range(of: pattern) != nil { return true }
        }
        return false
    }

    /// Checks a routing matcher such as `geosite:google`, `geoip:ir` or `ext:iran.dat:ads`.
    /// Returns a human-readable problem, or nil when it's fine (or not a geo matcher).
    public func problem(with matcher: String) -> String? {
        let m = matcher.trimmed
        let lower = m.lowercased()
        let file: String
        let tag: String
        if lower.hasPrefix("geosite:") {
            file = "geosite.dat"
            tag = String(m.dropFirst("geosite:".count))
        } else if lower.hasPrefix("geoip:") {
            file = "geoip.dat"
            tag = String(m.dropFirst("geoip:".count))
        } else if lower.hasPrefix("ext:") {
            let parts = m.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3 else { return "“\(m)” should look like ext:file.dat:tag" }
            file = parts[1]
            tag = parts[2]
        } else {
            return nil
        }
        guard fileExists(file) else { return "\(file) is missing — update the geo files in Settings › Core" }
        guard contains(file: file, tag: tag) else { return "“\(tag)” isn't in \(file)" }
        return nil
    }

    public static func isGeoMatcher(_ matcher: String) -> Bool {
        let lower = matcher.trimmed.lowercased()
        return lower.hasPrefix("geosite:") || lower.hasPrefix("geoip:") || lower.hasPrefix("ext:")
    }
}
