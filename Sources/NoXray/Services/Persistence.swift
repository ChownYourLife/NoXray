import Foundation
import NoXrayCore

enum Persistence {
    static func load() -> AppStore {
        let url = Paths.stateFile
        guard let data = try? Data(contentsOf: url) else { return AppStore() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(AppStore.self, from: data)
        } catch {
            // Keep the unreadable file instead of silently overwriting it.
            let backup = url.deletingLastPathComponent()
                .appendingPathComponent("state.unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: url, to: backup)
            return AppStore()
        }
    }

    static func save(_ store: AppStore) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(store)
        try data.write(to: Paths.stateFile, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Paths.stateFile.path)
    }
}
