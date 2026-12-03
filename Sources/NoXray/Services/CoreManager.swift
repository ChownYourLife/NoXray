import Foundation
import CryptoKit
import NoXrayCore

struct CoreInfo: Equatable {
    let path: String
    let version: String?
}

/// Finds the Xray binary and its geo files.
enum CoreLocator {
    static func candidates(customPath: String) -> [String] {
        var list: [String] = []
        let custom = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { list.append((custom as NSString).expandingTildeInPath) }
        list.append(Paths.coreDirectory.appendingPathComponent("xray").path)
        if let bundled = Paths.bundledCoreDirectory { list.append(bundled.appendingPathComponent("xray").path) }
        list += ["/opt/homebrew/bin/xray", "/usr/local/bin/xray"]
        return list
    }

    static func locate(customPath: String) -> String? {
        candidates(customPath: customPath).first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// "26.9.9" from `xray version`.
    static func version(of path: String) async -> String? {
        let result = await Shell.run(path, ["version"], timeout: 10)
        guard let firstLine = result.stdout.split(separator: "\n").first else { return nil }
        let words = firstLine.split(separator: " ")
        return words.count >= 2 ? String(words[1]) : nil
    }

    /// Copies geoip.dat / geosite.dat into the assets folder if they're missing.
    static func ensureAssets(corePath: String?) {
        let fm = FileManager.default
        for file in ["geoip.dat", "geosite.dat"] {
            let destination = Paths.assetsDirectory.appendingPathComponent(file)
            guard !fm.fileExists(atPath: destination.path) else { continue }
            var sources: [URL] = []
            if let bundled = Paths.bundledCoreDirectory { sources.append(bundled.appendingPathComponent(file)) }
            sources.append(Paths.coreDirectory.appendingPathComponent(file))
            if let corePath = corePath {
                sources.append(URL(fileURLWithPath: corePath).deletingLastPathComponent().appendingPathComponent(file))
            }
            sources.append(URL(fileURLWithPath: "/opt/homebrew/share/xray/\(file)"))
            sources.append(URL(fileURLWithPath: "/usr/local/share/xray/\(file)"))
            if let source = sources.first(where: { fm.fileExists(atPath: $0.path) }) {
                try? fm.copyItem(at: source, to: destination)
            }
        }
    }

    static var assetsPresent: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: Paths.assetsDirectory.appendingPathComponent("geoip.dat").path)
            && fm.fileExists(atPath: Paths.assetsDirectory.appendingPathComponent("geosite.dat").path)
    }
}

/// Downloads Xray-core releases and geo files from GitHub.
enum CoreUpdater {
    static var assetName: String {
        #if arch(arm64)
        return "Xray-macos-arm64-v8a.zip"
        #else
        return "Xray-macos-64.zip"
        #endif
    }

    static func makeSession(proxyPort: Int?) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 600
        if let port = proxyPort {
            configuration.connectionProxyDictionary = [
                "HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": port,
                "HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": port,
            ]
        } else {
            configuration.connectionProxyDictionary = [:]
        }
        return URLSession(configuration: configuration)
    }

    /// Downloads the newest release, verifies its SHA-256 digest and installs it. Returns the tag.
    static func installLatest(includePrerelease: Bool, proxyPort: Int?, log: @escaping (String) -> Void) async throws -> String {
        let session = makeSession(proxyPort: proxyPort)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: URL(string: "https://api.github.com/repos/XTLS/Xray-core/releases?per_page=15")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("NoXray", forHTTPHeaderField: "User-Agent")
        let (listData, listResponse) = try await session.data(for: request)
        guard (listResponse as? HTTPURLResponse)?.statusCode == 200 else {
            throw AppError("GitHub returned an error while listing Xray releases.")
        }
        let releases = try JSON.parse(data: listData).arrayValue ?? []
        guard let release = releases.first(where: { release in
            release["draft"]?.boolValue != true && (includePrerelease || release["prerelease"]?.boolValue != true)
        }) else {
            throw AppError("No suitable Xray release found.")
        }
        let tag = release["tag_name"]?.stringValue ?? "?"
        let assets = release["assets"]?.arrayValue ?? []
        func assetURL(_ name: String) -> URL? {
            assets.first { $0["name"]?.stringValue == name }
                .flatMap { $0["browser_download_url"]?.stringValue }
                .flatMap { URL(string: $0) }
        }
        guard let zipURL = assetURL(assetName) else { throw AppError("Release \(tag) has no \(assetName).") }

        log("Downloading Xray \(tag) (\(assetName))…")
        let (temporaryZip, zipResponse) = try await session.download(from: zipURL)
        guard (zipResponse as? HTTPURLResponse)?.statusCode == 200 else { throw AppError("Download failed.") }
        let zipData = try Data(contentsOf: temporaryZip)

        if let digestURL = assetURL(assetName + ".dgst") {
            let (digestData, _) = try await session.data(from: digestURL)
            let digestText = String(decoding: digestData, as: UTF8.self)
            if let expected = sha256(fromDigestFile: digestText) {
                let actual = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
                guard actual == expected else { throw AppError("Checksum mismatch — the download was tampered with or corrupted.") }
                log("Checksum verified.")
            }
        }

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("noxray-core-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let zipPath = work.appendingPathComponent("xray.zip")
        try zipData.write(to: zipPath)
        let unzip = await Shell.run("/usr/bin/ditto", ["-x", "-k", zipPath.path, work.appendingPathComponent("x").path])
        guard unzip.succeeded else { throw AppError("Couldn't unzip: \(unzip.output)") }

        let extracted = work.appendingPathComponent("x")
        let binary = extracted.appendingPathComponent("xray")
        guard FileManager.default.fileExists(atPath: binary.path) else { throw AppError("The archive doesn't contain xray.") }
        let destination = Paths.coreDirectory.appendingPathComponent("xray")
        try replaceItem(at: destination, with: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        removexattr(destination.path, "com.apple.quarantine", 0)

        // Use the bundled geo files only if there are none yet.
        for file in ["geoip.dat", "geosite.dat"] {
            let source = extracted.appendingPathComponent(file)
            let target = Paths.assetsDirectory.appendingPathComponent(file)
            if FileManager.default.fileExists(atPath: source.path), !FileManager.default.fileExists(atPath: target.path) {
                try? FileManager.default.copyItem(at: source, to: target)
            }
        }
        log("Installed Xray \(tag).")
        return tag
    }

    static func geoURLs(_ source: GeoSource) -> [(file: String, url: URL)] {
        let pairs: [(String, String)]
        switch source {
        case .loyalsoldier:
            pairs = [("geoip.dat", "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat"),
                     ("geosite.dat", "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat")]
        case .chocolate4u:
            pairs = [("geoip.dat", "https://github.com/Chocolate4U/Iran-v2ray-rules/releases/latest/download/geoip.dat"),
                     ("geosite.dat", "https://github.com/Chocolate4U/Iran-v2ray-rules/releases/latest/download/geosite.dat")]
        case .v2fly:
            pairs = [("geoip.dat", "https://github.com/v2fly/geoip/releases/latest/download/geoip.dat"),
                     ("geosite.dat", "https://github.com/v2fly/domain-list-community/releases/latest/download/dlc.dat")]
        }
        return pairs.compactMap { pair in URL(string: pair.1).map { (file: pair.0, url: $0) } }
    }

    static func updateGeoFiles(source: GeoSource, proxyPort: Int?, log: @escaping (String) -> Void) async throws {
        let session = makeSession(proxyPort: proxyPort)
        defer { session.finishTasksAndInvalidate() }
        for item in geoURLs(source) {
            log("Downloading \(item.file) from \(source.title)…")
            let (temporary, response) = try await session.download(from: item.url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw AppError("Couldn't download \(item.file).")
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: temporary.path)[.size] as? NSNumber)?.intValue ?? 0
            guard size > 50_000 else { throw AppError("\(item.file) looks incomplete (\(size) bytes).") }
            try replaceItem(at: Paths.assetsDirectory.appendingPathComponent(item.file), with: temporary)
        }
        log("Geo files updated.")
    }

    private static func replaceItem(at destination: URL, with source: URL) throws {
        let fm = FileManager.default
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".\(destination.lastPathComponent).new")
        try? fm.removeItem(at: staging)
        try fm.copyItem(at: source, to: staging)
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: staging)
        } else {
            try fm.moveItem(at: staging, to: destination)
        }
    }

    /// Parses Xray's .dgst file ("SHA2-256= <hex>").
    static func sha256(fromDigestFile text: String) -> String? {
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            let key = parts[0].uppercased()
            if key == "SHA2-256" || key == "SHA256" || key == "SHA-256" { return parts[1].lowercased() }
        }
        return nil
    }
}
