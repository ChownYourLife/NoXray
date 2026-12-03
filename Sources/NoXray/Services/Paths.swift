import Foundation

/// File locations used by the app.
enum Paths {
    static let appSupport: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return ensure(base.appendingPathComponent("NoXray", isDirectory: true))
    }()

    static var stateFile: URL { appSupport.appendingPathComponent("state.json") }
    static var coreDirectory: URL { ensure(appSupport.appendingPathComponent("core", isDirectory: true)) }
    static var assetsDirectory: URL { ensure(appSupport.appendingPathComponent("assets", isDirectory: true)) }
    /// Generated configs contain credentials, so this folder is private (0700).
    static var runDirectory: URL { ensure(appSupport.appendingPathComponent("run", isDirectory: true), permissions: 0o700) }
    static var mainConfig: URL { runDirectory.appendingPathComponent("config.json") }

    static let helperInstallPath = "/Library/PrivilegedHelperTools/io.github.chownyourlife.noxray.helper"

    static var bundledHelper: URL? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("NoXrayHelper"),
              FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        return url
    }

    static var bundledCoreDirectory: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("core", isDirectory: true)
    }

    @discardableResult
    static func ensure(_ url: URL, permissions: Int? = nil) -> URL {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            var attributes: [FileAttributeKey: Any] = [:]
            if let permissions = permissions { attributes[.posixPermissions] = permissions }
            try? fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: attributes)
        }
        return url
    }

    /// Writes a file readable only by the current user.
    static func writePrivate(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
