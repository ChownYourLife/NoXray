import Foundation
import Network
import NoXrayCore

struct LatencyResult: Equatable {
    var milliseconds: Int?
    var error: String?
    var date = Date()

    static func success(_ ms: Int) -> LatencyResult { LatencyResult(milliseconds: ms, error: nil) }
    static func failure(_ message: String) -> LatencyResult { LatencyResult(milliseconds: nil, error: message) }
}

enum LatencyTester {
    /// "Real delay": spins up a temporary Xray with one HTTP inbound per server and times a request
    /// through each of them. This measures the full path (handshake + TLS + upstream), like v2rayN.
    /// `tun`: set while TUN mode runs, so the test connects around the TUN instead of through
    /// the current server.
    static func realDelay(store: AppStore,
                          targets: [Target],
                          xrayPath: String,
                          launchThroughHelper: Bool,
                          tun: TunContext? = nil,
                          log: @escaping (String) -> Void) async -> [UUID: LatencyResult] {
        var results: [UUID: LatencyResult] = [:]
        let batchSize = 32
        let url = URL(string: store.settings.latencyTestURL) ?? URL(string: "https://www.gstatic.com/generate_204")!
        let timeout = TimeInterval(max(2, store.settings.latencyTimeout))

        for batchStart in stride(from: 0, to: targets.count, by: batchSize) {
            let batch = Array(targets[batchStart..<min(batchStart + batchSize, targets.count)])
            let ports = NetUtil.freePorts(batch.count)
            guard ports.count == batch.count else {
                for target in batch { results[target.id] = .failure("No free local ports") }
                continue
            }
            let builder = XrayConfigBuilder(store: store)
            let items = zip(batch, ports).map { (target: $0.0, port: $0.1) }
            let built = builder.buildLatencyTest(items, tun: tun)
            for (index, message) in built.failures { results[batch[index].id] = .failure(message) }
            let testable = batch.indices.filter { built.failures[$0] == nil }
            guard !testable.isEmpty else { continue }

            let configURL = Paths.runDirectory.appendingPathComponent("test-\(UUID().uuidString).json")
            do {
                try Paths.writePrivate(built.config.serialized(), to: configURL)
            } catch {
                for index in testable { results[batch[index].id] = .failure("Couldn't write test config") }
                continue
            }
            defer { try? FileManager.default.removeItem(at: configURL) }

            let process = Process()
            if launchThroughHelper {
                process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
                process.arguments = ["-n", Paths.helperInstallPath, "launch-core", xrayPath, configURL.path, Paths.assetsDirectory.path]
            } else {
                process.executableURL = URL(fileURLWithPath: xrayPath)
                process.arguments = ["run", "-c", configURL.path]
                var environment = ProcessInfo.processInfo.environment
                environment["XRAY_LOCATION_ASSET"] = Paths.assetsDirectory.path
                process.environment = environment
            }
            let errorPipe = Pipe()
            process.standardOutput = errorPipe
            process.standardError = errorPipe
            process.standardInput = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                for index in testable { results[batch[index].id] = .failure("Couldn't start Xray") }
                continue
            }

            let firstPort = ports[testable[0]]
            let ready = await NetUtil.waitForPort(firstPort, timeout: 5)
            if !ready || !process.isRunning {
                await stop(process, configPath: configURL.path)
                let output = String(decoding: errorPipe.fileHandleForReading.availableData, as: UTF8.self)
                log("Latency test: Xray didn't start. \(output.trimmingCharacters(in: .whitespacesAndNewlines))")
                for index in testable { results[batch[index].id] = .failure("Test core failed to start") }
                continue
            }

            await withTaskGroup(of: (UUID, LatencyResult).self) { group in
                for index in testable {
                    let id = batch[index].id
                    let port = ports[index]
                    group.addTask { (id, await LatencyTester.measure(url: url, proxyPort: port, timeout: timeout)) }
                }
                for await (id, result) in group { results[id] = result }
            }

            await stop(process, configPath: configURL.path)
        }
        return results
    }

    /// The test core runs as the current user even when started through sudo, so it's also
    /// stopped by matching its unique config path.
    private static func stop(_ process: Process, configPath: String) async {
        if process.isRunning { process.terminate() }
        _ = await Shell.run("/usr/bin/pkill", ["-f", configPath], timeout: 5)
        let deadline = Date().addingTimeInterval(2)
        while process.isRunning && Date() < deadline { try? await Task.sleep(nanoseconds: 50_000_000) }
        if process.isRunning {
            _ = await Shell.run("/usr/bin/pkill", ["-9", "-f", configPath], timeout: 5)
            kill(process.processIdentifier, SIGKILL)
        }
    }

    static func measure(url: URL, proxyPort: Int, timeout: TimeInterval) async -> LatencyResult {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [
            "HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": proxyPort,
            "HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": proxyPort,
        ]
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let start = Date()
        do {
            let (_, response) = try await session.data(for: request)
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (200..<400).contains(code) ? .success(elapsed) : .failure("HTTP \(code)")
        } catch let error as URLError where error.code == .timedOut {
            return .failure("Timeout")
        } catch {
            return .failure("Failed")
        }
    }

    /// Plain TCP connect time to the server itself (no proxy). Cheap, but says nothing about the protocol.
    static func tcpPing(host: String, port: Int, timeout: TimeInterval) async -> LatencyResult {
        guard (1...65535).contains(port), let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            return .failure("Bad port")
        }
        let parameters = NWParameters.tcp
        parameters.preferNoProxies = true
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: parameters)
        let start = Date()
        let gate = OnceGate()
        return await withCheckedContinuation { continuation in
            let finish: (LatencyResult) -> Void = { result in
                guard gate.pass() else { return }
                connection.cancel()
                continuation.resume(returning: result)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(.success(Int(Date().timeIntervalSince(start) * 1000)))
                case .failed: finish(.failure("Unreachable"))
                case .waiting: finish(.failure("Unreachable"))
                default: break
                }
            }
            connection.start(queue: DispatchQueue.global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish(.failure("Timeout")) }
        }
    }
}

/// Lets exactly one caller through.
final class OnceGate {
    private let lock = NSLock()
    private var passed = false
    func pass() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if passed { return false }
        passed = true
        return true
    }
}
