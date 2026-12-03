import AppKit
import SwiftUI

struct LogsView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var logs: LogStore
    @State private var minimumLevel: LogStore.Level = .info
    @State private var search = ""
    @State private var follow = true
    @State private var configText: String?

    var body: some View {
        let visible = logs.lines.filter { line in
            line.level >= minimumLevel && (search.isEmpty || line.text.localizedCaseInsensitiveContains(search))
        }
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(visible) { line in
                        LogLineView(line: line).id(line.id)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .onChange(of: logs.lines.last?.id) { _ in
                guard follow, let last = visible.last else { return }
                proxy.scrollTo(last.id, anchor: .bottom)
            }
            .onAppear {
                if let last = visible.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
        .overlay {
            if visible.isEmpty {
                Text(logs.lines.isEmpty ? "No log output yet." : "Nothing matches the filter.")
                    .foregroundStyle(.secondary)
            }
        }
        .searchable(text: $search, placement: .toolbar, prompt: "Filter logs")
        .navigationTitle("Logs")
        .toolbar {
            ToolbarItemGroup {
                Picker("Level", selection: $minimumLevel) {
                    ForEach(LogStore.Level.allCases) { level in Text(level.title).tag(level) }
                }
                .pickerStyle(.menu)
                .help("Minimum level to show. Xray's own verbosity is set in Settings › Proxy.")
                Toggle(isOn: $follow) {
                    Label("Follow", systemImage: "arrow.down.to.line")
                }
                .help("Keep scrolled to the newest line")
                Button {
                    configText = state.previewConfig()
                } label: {
                    Label("Config", systemImage: "curlybraces")
                }
                .help("Show the generated Xray config")
                Button {
                    Pasteboard.copy(logs.plainText)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .help("Copy all log lines")
                Button {
                    logs.clear()
                } label: {
                    Label("Clear", systemImage: "trash")
                }
            }
        }
        .sheet(isPresented: Binding(get: { configText != nil }, set: { if !$0 { configText = nil } })) {
            ConfigPreviewSheet(text: configText ?? "")
        }
    }
}

struct LogLineView: View {
    let line: LogStore.Line

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(LogStore.timeFormatter.string(from: line.date))
                .foregroundStyle(.tertiary)
            Text(line.text)
                .foregroundStyle(color)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(.caption, design: .monospaced))
    }

    private var color: Color {
        switch line.level {
        case .error: return .red
        case .warning: return .orange
        case .debug: return .secondary
        case .info: return .primary
        }
    }
}
