import SwiftUI
import NoXrayCore

struct DashboardView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var traffic: TrafficMonitor
    @State private var configText: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                HStack(alignment: .top, spacing: 16) {
                    modeCard
                    protectionCard
                }
                trafficCard
                endpointsCard
                if !state.warnings.isEmpty { warningsCard }
            }
            .padding(20)
        }
        .navigationTitle("Dashboard")
        .sheet(isPresented: Binding(get: { configText != nil }, set: { if !$0 { configText = nil } })) {
            ConfigPreviewSheet(text: configText ?? "")
        }
    }

    // MARK: Hero

    private var hero: some View {
        Card {
            HStack(alignment: .center, spacing: 22) {
                PowerButton(status: state.status) { state.toggleConnection() }
                VStack(alignment: .leading, spacing: 5) {
                    Text(statusTitle).font(.title2.weight(.bold))
                    Text(state.name(of: state.activeTarget))
                        .font(.headline)
                        .lineLimit(1)
                    let detail = state.detail(of: state.activeTarget)
                    if !detail.isEmpty {
                        Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                    if case .failed(let message) = state.status {
                        Text(message).font(.callout).foregroundStyle(.red).textSelection(.enabled)
                    }
                    if case .connected(let since) = state.status {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text("Connected for \(Format.duration(since: since))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
                if let target = state.activeTarget {
                    VStack(alignment: .trailing, spacing: 6) {
                        LatencyBadge(result: state.latencies[target.id], testing: state.testing.contains(target.id))
                        Button("Test delay") { Task { await state.testLatency([target]) } }
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    private var statusTitle: String {
        switch state.status {
        case .connected: return "Connected"
        case .connecting: return "Connecting…"
        case .disconnecting: return "Disconnecting…"
        case .failed: return "Connection problem"
        case .disconnected: return state.killSwitchEngaged ? "Blocked by kill switch" : "Not connected"
        }
    }

    // MARK: Mode

    private var modeCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label("Routing mode", systemImage: "arrow.triangle.branch").font(.headline)
                Picker("Mode", selection: Binding(get: { state.store.routing.mode }, set: { state.setMode($0) })) {
                    ForEach(RoutingMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(modeDescription).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var modeDescription: String {
        switch state.store.routing.mode {
        case .rule: return "Your routing rules decide; everything else goes through the proxy."
        case .global: return "Everything goes through the proxy (LAN still bypasses if enabled)."
        case .direct: return "Nothing is proxied. The local ports stay up for testing."
        }
    }

    // MARK: Protection

    private var protectionCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label("Protection", systemImage: "lock.shield").font(.headline)
                CaptureModePicker()
                Text(state.captureSummary)
                    .font(.caption)
                    .foregroundStyle(state.tunRunning ? Color.green : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Kill switch", isOn: Binding(
                    get: { state.store.settings.killSwitch.enabled },
                    set: { value in Task { await state.setKillSwitch(value) } }))
                Text(state.killSwitchEngaged
                     ? "Engaged: only Xray (and LAN/DNS if allowed) can reach the internet."
                     : "Blocks all traffic that doesn't go through Xray, even if Xray crashes.")
                    .font(.caption)
                    .foregroundStyle(state.killSwitchEngaged ? Color.green : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Traffic

    private var trafficCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Label("Traffic", systemImage: "arrow.up.arrow.down").font(.headline)
                HStack(spacing: 12) {
                    StatTile(title: "Upload", value: Format.speed(traffic.upload), icon: "arrow.up", tint: .blue)
                    StatTile(title: "Download", value: Format.speed(traffic.download), icon: "arrow.down", tint: .purple)
                    StatTile(title: "Direct", value: Format.speed(traffic.directUpload + traffic.directDownload), icon: "arrow.right", tint: .green)
                    StatTile(title: "Session", value: Format.bytes(traffic.totalUpload + traffic.totalDownload), icon: "sum", tint: .orange)
                }
            }
        }
    }

    // MARK: Endpoints

    private var endpointsCard: some View {
        let inbound = state.store.settings.inbound
        let host = inbound.allowLAN ? "0.0.0.0" : "127.0.0.1"
        let exports = "export https_proxy=http://127.0.0.1:\(inbound.httpPort) http_proxy=http://127.0.0.1:\(inbound.httpPort) all_proxy=socks5://127.0.0.1:\(inbound.socksPort)"
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                Label("Local proxy", systemImage: "network").font(.headline)
                EndpointRow(title: "SOCKS5", value: "\(host):\(inbound.socksPort)")
                EndpointRow(title: "HTTP", value: "\(host):\(inbound.httpPort)")
                HStack {
                    Button("Copy terminal exports") {
                        Pasteboard.copy(exports)
                        state.show("Copied. Paste it into Terminal to proxy command line tools.", error: false)
                    }
                    Button("Show generated config") { configText = state.previewConfig() }
                }
                .controlSize(.small)
            }
        }
    }

    private var warningsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Label("Notes from the last start", systemImage: "exclamationmark.triangle").font(.headline)
                ForEach(state.warnings, id: \.self) { warning in
                    Text("• " + warning).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct PowerButton: View {
    let status: ConnectionStatus
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: colors.last?.opacity(0.45) ?? .clear, radius: 10, y: 4)
                if status.isTransitioning {
                    ProgressView().controlSize(.regular)
                } else {
                    Image(systemName: "power")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 92, height: 92)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(status.isTransitioning)
        .help(status.isOn ? "Disconnect" : "Connect")
    }

    private var colors: [Color] {
        switch status {
        case .connected: return [Color(red: 0.20, green: 0.78, blue: 0.55), Color(red: 0.05, green: 0.55, blue: 0.45)]
        case .connecting, .disconnecting: return [Color.orange, Color(red: 0.85, green: 0.45, blue: 0.10)]
        case .failed: return [Color(red: 0.95, green: 0.35, blue: 0.35), Color(red: 0.70, green: 0.15, blue: 0.20)]
        case .disconnected: return [Color(red: 0.36, green: 0.42, blue: 0.56), Color(red: 0.18, green: 0.22, blue: 0.33)]
        }
    }
}

struct StatTile: View {
    let title: String
    let value: String
    let icon: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon)
                .font(.caption)
                .foregroundStyle(tint)
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.08)))
    }
}

struct EndpointRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title).frame(width: 64, alignment: .leading).foregroundStyle(.secondary)
            Text(value).font(.system(.body, design: .monospaced)).textSelection(.enabled)
            Spacer()
            Button {
                Pasteboard.copy(value)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Copy")
        }
    }
}
