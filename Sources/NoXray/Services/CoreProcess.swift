import Foundation

/// Owns the long-running Xray process and streams its output line by line.
final class CoreProcess {
    /// Called on the main queue for every output line.
    var onLine: ((String) -> Void)?
    /// Called on the main queue when the process exits: (status, stopWasRequested).
    var onExit: ((Int32, Bool) -> Void)?

    private var process: Process?
    private var stopRequested = false

    var isRunning: Bool { process?.isRunning ?? false }
    var processIdentifier: Int32? { process?.processIdentifier }

    func start(executable: String, arguments: [String], environment: [String: String]) throws {
        if let existing = process, existing.isRunning {
            stopRequested = true
            existing.terminate()
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        let splitter = LineSplitter { [weak self] line in
            DispatchQueue.main.async { self?.onLine?(line) }
        }
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                splitter.finish()
            } else {
                splitter.feed(data)
            }
        }
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            DispatchQueue.main.async {
                guard let self = self else { return }
                // Ignore exits of a process that has already been replaced.
                guard self.process === finished else { return }
                let requested = self.stopRequested
                self.process = nil
                self.onExit?(status, requested)
            }
        }
        stopRequested = false
        try process.run()
        self.process = process
    }

    /// Marks the next exit as intentional (call before killing Xray by other means).
    func prepareToStop() {
        stopRequested = true
    }

    /// Stops the process: SIGTERM, then SIGKILL after `timeout`.
    func stop(timeout: TimeInterval = 2.5) async {
        guard let process = process else { return }
        stopRequested = true
        if process.isRunning { process.terminate() }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
}

/// Accumulates bytes and emits complete lines.
private final class LineSplitter {
    private var buffer = Data()
    private let emit: (String) -> Void

    init(emit: @escaping (String) -> Void) { self.emit = emit }

    func feed(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer.subdata(in: buffer.startIndex..<newline)
            buffer.removeSubrange(buffer.startIndex...newline)
            emit(String(decoding: lineData, as: UTF8.self))
        }
        if buffer.count > 64 * 1024 { // a pathological line without newlines
            emit(String(decoding: buffer, as: UTF8.self))
            buffer.removeAll()
        }
    }

    func finish() {
        if !buffer.isEmpty { emit(String(decoding: buffer, as: UTF8.self)) }
        buffer.removeAll()
    }
}
