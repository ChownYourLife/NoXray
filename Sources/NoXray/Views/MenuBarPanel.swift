import AppKit
import SwiftUI
import NoXrayCore

struct MenuBarPanel: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var traffic: TrafficMonitor
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                StatusDot(status: state.status, killSwitch: state.killSwitchEngaged)
                Text("NoXray").font(.headline)
                Spacer()
                Toggle("Connected", isOn: Binding(
                    get: { state.status.isOn },
                    set: { on in Task { if on { await state.connect() } else { await state.disconnect() } } }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(state.status.isTransitioning)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(state.name(of: state.activeTarget))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(statusLine)
                    .font(.caption)
                    .foregroundStyle(statusColor)
                    .lineLimit(2)
            }

            Picker("Mode", selection: Binding(get: { state.store.routing.mode }, set: { state.setMode($0) })) {
                ForEach(RoutingMode.allCases) { mode in Text(mode.title).tag(mode) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            CaptureModePicker()

            HStack {
                Toggle("Kill switch", isOn: Binding(
                    get: { state.store.settings.killSwitch.enabled },
                    set: { value in Task { await state.setKillSwitch(value) } }))
                Spacer()
                if state.tunRunning, let interface = state.tunInterface {
                    Label("TUN · \(interface)", systemImage: "point.3.connected.trianglepath.dotted")
                        .foregroundStyle(.green)
                        .font(.caption)
                }
            }
            .toggleStyle(.checkbox)
            .font(.callout)

            if state.status.isConnected {
                HStack(spacing: 16) {
                    Label(Format.speed(traffic.upload), systemImage: "arrow.up")
                    Label(Format.speed(traffic.download), systemImage: "arrow.down")
                    Spacer()
                    Text(Format.bytes(traffic.totalUpload + traffic.totalDownload)).foregroundStyle(.secondary)
                }
                .font(.caption.monospacedDigit())
            }

            serverMenu

            Divider()

            HStack(spacing: 10) {
                Button("Open NoXray") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button {
                    state.importFromClipboard()
                } label: {
                    Image(systemName: "doc.on.clipboard")
                }
                .help("Import from clipboard")
                Button {
                    Task { await state.refreshAllSubscriptions() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Update subscriptions")
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .help("Quit NoXray")
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 330)
    }

    private var statusLine: String {
        switch state.status {
        case .connected(let since): return "Connected · \(Format.duration(since: since))"
        case .connecting: return "Connecting…"
        case .disconnecting: return "Disconnecting…"
        case .failed(let message): return message
        case .disconnected: return state.killSwitchEngaged ? "Disconnected — kill switch is blocking traffic" : "Disconnected"
        }
    }

    private var statusColor: Color {
        switch state.status {
        case .failed: return .red
        case .connected: return .green
        default: return .secondary
        }
    }

    private var serverMenu: some View {
        Menu {
            if !state.store.chains.isEmpty {
                Section("Proxy chains") {
                    ForEach(state.store.chains) { chain in
                        targetToggle(.chain(chain.id), title: "⛓ " + (chain.name.isEmpty ? "Chain" : chain.name))
                    }
                }
            }
            let manual = state.nodes(inSubscription: nil)
            if !manual.isEmpty {
                Section("Manual") {
                    ForEach(manual) { node in targetToggle(.node(node.id), title: node.displayName) }
                }
            }
            ForEach(state.store.subscriptions) { subscription in
                let list = state.nodes(inSubscription: subscription.id)
                if !list.isEmpty {
                    Section(subscription.name.isEmpty ? "Subscription" : subscription.name) {
                        ForEach(list) { node in targetToggle(.node(node.id), title: node.displayName) }
                    }
                }
            }
        } label: {
            Label("Switch server", systemImage: "server.rack")
        }
        .menuStyle(.borderlessButton)
    }

    private func targetToggle(_ target: Target, title: String) -> some View {
        let latency = state.latencies[target.id]?.milliseconds.map { "  ·  \($0) ms" } ?? ""
        return Toggle(title + latency, isOn: Binding(
            get: { state.store.selected == target },
            set: { _ in state.select(target) }))
    }
}
