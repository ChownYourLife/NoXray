import Foundation
import NoXrayCore

enum SubscriptionFetcher {
    struct Response {
        let data: Data
        let usage: SubscriptionUsage?
        let title: String?
        let updateIntervalHours: Int?
    }

    /// Downloads a subscription. `proxyPort` routes the request through NoXray's own HTTP inbound.
    static func fetch(url: URL, userAgent: String, proxyPort: Int?) async throws -> Response {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        if let port = proxyPort {
            configuration.connectionProxyDictionary = [
                "HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": port,
                "HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": port,
            ]
        } else {
            configuration.connectionProxyDictionary = [:]
        }
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AppError("Unexpected response.") }
        guard (200..<300).contains(http.statusCode) else {
            throw AppError("The server answered HTTP \(http.statusCode).")
        }
        let usage = http.value(forHTTPHeaderField: "subscription-userinfo").map(SubscriptionDecoder.parseUserInfo)
        let title = http.value(forHTTPHeaderField: "profile-title").flatMap(SubscriptionDecoder.decodeProfileTitle)
        let interval = http.value(forHTTPHeaderField: "profile-update-interval")
            .flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        return Response(data: data, usage: usage, title: title, updateIntervalHours: interval)
    }
}
