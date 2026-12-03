import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI
import NoXrayCore

// MARK: - Formatting

enum Format {
    static func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        return formatter.string(fromByteCount: value)
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        if bytesPerSecond < 1 { return "0 B/s" }
        let units = ["B/s", "KB/s", "MB/s", "GB/s"]
        var value = bytesPerSecond
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        return unit == 0 ? "\(Int(value)) \(units[unit])" : String(format: "%.1f %@", value, units[unit])
    }

    static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    static func duration(since date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

enum Pasteboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

func qrImage(for text: String, scale: CGFloat = 10) -> NSImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) else { return nil }
    let representation = NSCIImageRep(ciImage: output)
    let image = NSImage(size: representation.size)
    image.addRepresentation(representation)
    return image
}

// MARK: - Small views

struct LatencyBadge: View {
    let result: LatencyResult?
    var testing = false

    var body: some View {
        Group {
            if testing {
                ProgressView().controlSize(.small)
            } else if let ms = result?.milliseconds {
                Text("\(ms) ms")
                    .foregroundStyle(ms < 400 ? Color.green : (ms < 1000 ? Color.orange : Color.red))
            } else if let error = result?.error {
                Text(error).foregroundStyle(Color.red)
            } else {
                Text("—").foregroundStyle(.tertiary)
            }
        }
        .font(.system(.caption, design: .monospaced))
        .frame(minWidth: 56, alignment: .trailing)
        .help(result.map { "Tested \(Format.relative($0.date))" } ?? "Not tested yet")
    }
}

struct Pill: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.15)))
            .foregroundStyle(color)
    }
}

struct StatusDot: View {
    let status: ConnectionStatus
    var killSwitch = false

    var color: Color {
        switch status {
        case .connected: return .green
        case .connecting, .disconnecting: return .orange
        case .failed: return .red
        case .disconnected: return killSwitch ? .red : .secondary
        }
    }

    var body: some View {
        Circle().fill(color).frame(width: 8, height: 8)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }
}

struct BannerView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        if let banner = state.banner {
            HStack(spacing: 8) {
                Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(banner.isError ? Color.orange : Color.green)
                Text(banner.message)
                    .font(.callout)
                    .lineLimit(3)
                    .textSelection(.enabled)
                Button {
                    state.banner = nil
                } label: {
                    Image(systemName: "xmark").font(.caption)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
            .padding(.top, 10)
            .transition(.move(edge: .top).combined(with: .opacity))
            .id(banner.id)
        }
    }
}

struct QRSheet: View {
    let title: String
    let link: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            Text(title).font(.headline)
            if let image = qrImage(for: link) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 260, height: 260)
                    .padding(8)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            Text(link)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(4)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: 360)
            HStack {
                Button("Copy Link") { Pasteboard.copy(link) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}

/// A multi-line text field backed by a list of strings (one per line).
struct LinesEditor: View {
    @Binding var lines: [String]
    var placeholder: String
    @State private var text = ""

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 80)
                .onChange(of: text) { newValue in
                    lines = newValue.components(separatedBy: .newlines)
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                }
            if text.isEmpty {
                Text(placeholder)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .allowsHitTesting(false)
            }
        }
        .onAppear { text = lines.joined(separator: "\n") }
    }
}

/// Plain monospaced editor for JSON blobs.
struct CodeEditor: View {
    @Binding var text: String
    var minHeight: CGFloat = 120

    var body: some View {
        TextEditor(text: $text)
            .font(.system(.callout, design: .monospaced))
            .frame(minHeight: minHeight)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.1)))
    }
}

struct ConfigPreviewSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Generated Xray config").font(.headline)
                Spacer()
                Button("Copy") { Pasteboard.copy(text) }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            ScrollView([.vertical, .horizontal]) {
                Text(text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .padding(16)
        .frame(width: 720, height: 560)
    }
}

extension RuleOutbound {
    @MainActor
    func title(in state: AppState) -> String {
        switch self {
        case .proxy: return "Proxy"
        case .direct: return "Direct"
        case .block: return "Block"
        case .node(let id): return state.node(id)?.displayName ?? "Deleted server"
        case .chain(let id): return state.chain(id).map { "⛓ \($0.name)" } ?? "Deleted chain"
        }
    }

    var color: Color {
        switch self {
        case .proxy, .node, .chain: return .blue
        case .direct: return .green
        case .block: return .red
        }
    }
}

// MARK: - Capture mode

/// System Proxy | TUN | Manual. Picking TUN may show the admin prompt once (helper + protected core).
struct CaptureModePicker: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Picker("Capture", selection: Binding(
            get: { state.store.settings.captureMode },
            set: { mode in Task { await state.setCaptureMode(mode) } })) {
            ForEach(CaptureMode.allCases) { mode in Text(mode.title).tag(mode) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .disabled(state.status.isTransitioning)
        .help("How apps' traffic reaches Xray while connected")
    }
}

extension AppState {
    /// One line about the current capture mode, for the dashboard and menu bar.
    var captureSummary: String {
        switch store.settings.captureMode {
        case .systemProxy:
            return "Apps that follow the macOS proxy settings (browsers, most apps) go through Xray."
        case .tun:
            if tunRunning, let interface = tunInterface {
                return "TUN on \(interface): every app's IPv4 traffic and DNS go through Xray."
            }
            return "Every app's IPv4 traffic and DNS, including games and command line tools."
        case .manual:
            return "Nothing is redirected. Point apps at the local SOCKS/HTTP ports yourself."
        }
    }
}
