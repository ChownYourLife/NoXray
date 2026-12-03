import Foundation

struct ShellResult {
    let status: Int32
    let stdout: String
    let stderr: String
    var output: String { stdout + stderr }
    var succeeded: Bool { status == 0 }
}

/// Runs short-lived command line tools off the main thread.
enum Shell {
    static func run(_ path: String,
                    _ arguments: [String],
                    environment: [String: String]? = nil,
                    timeout: TimeInterval = 60) async -> ShellResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runSync(path, arguments, environment: environment, timeout: timeout))
            }
        }
    }

    static func runSync(_ path: String,
                        _ arguments: [String],
                        environment: [String: String]? = nil,
                        timeout: TimeInterval = 60) -> ShellResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        if let environment = environment { process.environment = environment }
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return ShellResult(status: -1, stdout: "", stderr: "Couldn't run \(path): \(error.localizedDescription)")
        }

        // Drain both pipes concurrently so a chatty process can't block on a full pipe.
        let box = OutputBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            box.setOut(outPipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            box.setErr(errPipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        process.waitUntilExit()
        timer.cancel()
        group.wait()
        return ShellResult(status: process.terminationStatus,
                           stdout: String(decoding: box.out, as: UTF8.self),
                           stderr: String(decoding: box.err, as: UTF8.self))
    }

    /// Quotes a string for /bin/sh.
    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

private final class OutputBox {
    private let lock = NSLock()
    private var _out = Data()
    private var _err = Data()

    func setOut(_ data: Data) { lock.lock(); _out = data; lock.unlock() }
    func setErr(_ data: Data) { lock.lock(); _err = data; lock.unlock() }
    var out: Data { lock.lock(); defer { lock.unlock() }; return _out }
    var err: Data { lock.lock(); defer { lock.unlock() }; return _err }
}
