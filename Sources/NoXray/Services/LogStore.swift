import Foundation
import Combine

/// In-memory ring buffer of log lines (Xray output + NoXray events).
/// Thread-safe to append from anywhere; publishes in small batches on the main thread.
final class LogStore: ObservableObject {
    enum Level: Int, CaseIterable, Comparable, Identifiable {
        case debug, info, warning, error
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .debug: return "Debug"
            case .info: return "Info"
            case .warning: return "Warning"
            case .error: return "Error"
            }
        }
        static func < (lhs: Level, rhs: Level) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    struct Line: Identifiable, Equatable {
        let id: Int
        let date: Date
        let text: String
        let level: Level
    }

    @Published private(set) var lines: [Line] = []

    private let capacity = 4000
    private let lock = NSLock()
    private var pending: [Line] = []
    private var nextID = 0
    private var flushScheduled = false

    func append(_ text: String, level: Level? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let resolved = level ?? Self.detectLevel(trimmed)
        lock.lock()
        let line = Line(id: nextID, date: Date(), text: trimmed, level: resolved)
        nextID += 1
        pending.append(line)
        let shouldSchedule = !flushScheduled
        flushScheduled = true
        lock.unlock()
        if shouldSchedule {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.flush() }
        }
    }

    func clear() {
        lock.lock()
        pending.removeAll()
        lock.unlock()
        lines.removeAll()
    }

    var plainText: String {
        lines.map { "\(Self.timeFormatter.string(from: $0.date))  \($0.text)" }.joined(separator: "\n")
    }

    private func flush() {
        lock.lock()
        let batch = pending
        pending.removeAll()
        flushScheduled = false
        lock.unlock()
        guard !batch.isEmpty else { return }
        lines.append(contentsOf: batch)
        if lines.count > capacity { lines.removeFirst(lines.count - capacity) }
    }

    static func detectLevel(_ text: String) -> Level {
        if text.contains("[Error]") || text.contains("failed to start") || text.hasPrefix("Failed") { return .error }
        if text.contains("[Warning]") { return .warning }
        if text.contains("[Debug]") { return .debug }
        return .info
    }

    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
