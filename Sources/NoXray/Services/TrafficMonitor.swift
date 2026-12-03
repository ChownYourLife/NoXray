import Foundation
import NoXrayCore

/// Polls Xray's metrics endpoint (/debug/vars) once a second for traffic counters.
@MainActor
final class TrafficMonitor: ObservableObject {
    /// Bytes per second through the proxy.
    @Published private(set) var upload: Double = 0
    @Published private(set) var download: Double = 0
    /// Bytes per second sent directly (bypass rules).
    @Published private(set) var directUpload: Double = 0
    @Published private(set) var directDownload: Double = 0
    /// Totals since the core started.
    @Published private(set) var totalUpload: Int64 = 0
    @Published private(set) var totalDownload: Int64 = 0

    private var task: Task<Void, Never>?
    private var previous: (date: Date, up: Int64, down: Int64, directUp: Int64, directDown: Int64)?
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForRequest = 2
        return URLSession(configuration: configuration)
    }()

    func start(port: Int?) {
        stop()
        guard let port = port else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.poll(port: port)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        previous = nil
        upload = 0
        download = 0
        directUpload = 0
        directDownload = 0
    }

    private func poll(port: Int) async {
        guard let url = URL(string: "http://127.0.0.1:\(port)/debug/vars") else { return }
        guard let result = try? await session.data(from: url),
              let json = try? JSON.parse(data: result.0),
              let outbound = json["stats"]?["outbound"]?.objectValue else { return }
        var up: Int64 = 0
        var down: Int64 = 0
        var directUp: Int64 = 0
        var directDown: Int64 = 0
        for pair in outbound.pairs {
            let u = Int64(pair.value["uplink"]?.intValue ?? 0)
            let d = Int64(pair.value["downlink"]?.intValue ?? 0)
            if pair.key == XrayConfigBuilder.directTag {
                directUp += u
                directDown += d
            } else if pair.key == XrayConfigBuilder.blockTag || pair.key == XrayConfigBuilder.dnsTag
                        || pair.key.contains("-hop") || pair.key.contains("~") {
                continue // chain hops and helper outbounds would double count; DNS is answered locally
            } else {
                up += u
                down += d
            }
        }
        let now = Date()
        if let previous = previous {
            let elapsed = now.timeIntervalSince(previous.date)
            if elapsed > 0.2 {
                upload = max(0, Double(up - previous.up) / elapsed)
                download = max(0, Double(down - previous.down) / elapsed)
                directUpload = max(0, Double(directUp - previous.directUp) / elapsed)
                directDownload = max(0, Double(directDown - previous.directDown) / elapsed)
            }
        }
        previous = (now, up, down, directUp, directDown)
        totalUpload = up
        totalDownload = down
    }
}
