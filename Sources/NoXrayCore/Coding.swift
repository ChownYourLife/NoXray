import Foundation

/// Tolerant Base64 helpers (subscriptions use every variant imaginable).
public enum Base64 {
    /// Accepts standard and URL-safe alphabets, missing padding and embedded whitespace.
    public static func decode(_ input: String) -> Data? {
        var s = input.filter { !$0.isWhitespace }
        s = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.hasSuffix("=") { s.removeLast() }
        guard !s.isEmpty else { return nil }
        let remainder = s.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 { s += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: s)
    }

    public static func decodeString(_ input: String) -> String? {
        guard let data = decode(input) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func encode(_ s: String) -> String {
        Data(s.utf8).base64EncodedString()
    }

    public static func encodeURLSafe(_ s: String) -> String {
        encode(s)
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Percent-encoding helpers that never fail (invalid sequences are kept verbatim).
public enum Percent {
    public static func decode(_ s: String) -> String {
        guard s.contains("%") else { return s }
        let input = Array(s.utf8)
        var output: [UInt8] = []
        output.reserveCapacity(input.count)
        var i = 0
        while i < input.count {
            if input[i] == 0x25, i + 2 < input.count,
               let high = hexValue(input[i + 1]), let low = hexValue(input[i + 2]) {
                output.append((high << 4) | low)
                i += 3
            } else {
                output.append(input[i])
                i += 1
            }
        }
        return String(decoding: output, as: UTF8.self)
    }

    /// Encodes everything except RFC 3986 unreserved characters (like `encodeURIComponent`).
    public static func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? s
    }

    private static let unreserved: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return set
    }()

    private static func hexValue(_ c: UInt8) -> UInt8? {
        switch c {
        case 0x30...0x39: return c - 0x30
        case 0x41...0x46: return c - 0x41 + 10
        case 0x61...0x66: return c - 0x61 + 10
        default: return nil
        }
    }
}

extension KeyedDecodingContainer {
    /// Decodes a value if present and valid, otherwise returns `fallback`.
    /// Used everywhere so that saved state survives schema changes between versions.
    func get<T: Decodable>(_ key: Key, _ fallback: @autoclosure () -> T) -> T {
        if let value = try? decodeIfPresent(T.self, forKey: key) { return value }
        return fallback()
    }
}

public extension String {
    /// Splits a comma/newline separated list, trimming blanks.
    func splitList(separators: String = ",\n") -> [String] {
        let set = CharacterSet(charactersIn: separators)
        return components(separatedBy: set)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// True for IPv4 / IPv6 literals (brackets allowed).
    var isIPAddress: Bool {
        let s = trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if s.contains(":") {
            let allowed = CharacterSet(charactersIn: "0123456789abcdefABCDEF:.%")
            return s.unicodeScalars.allSatisfy { allowed.contains($0) } && s.filter({ $0 == ":" }).count >= 2
        }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard !part.isEmpty, part.count <= 3, let n = Int(part) else { return false }
            return n >= 0 && n <= 255
        }
    }
}
