import AppKit
import SwiftUI
import NoXrayCore

enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case dashboard, servers, subscriptions, chains, routing, logs, settings

    var id: SidebarItem { self }

    var title: String {
        switch self {
        case .dashboard: return "Dashboard"
        case .servers: return "Servers"
        case .subscriptions: return "Subscriptions"
        case .chains: return "Proxy Chains"
        case .routing: return "Routing"
        case .logs: return "Logs"
        case .settings: return "Settings"
        }
    }

    var icon: String {
        switch self {
        case .dashboard: return "gauge.with.dots.needle.67percent"
        case .servers: return "server.rack"
        case .subscriptions: return "arrow.triangle.2.circlepath"
        case .chains: return "link"
        case .routing: return "arrow.triangle.branch"
        case .logs: return "text.alignleft"
        case .settings: return "gearshape"
        }
    }
}

struct MainWindow: View {
    @EnvironmentObject var state: AppState
    @State private var selection: SidebarItem? = .dashboard

    var body: some View {
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $selection) { item in
                Label(item.title, systemImage: item.icon)
                    .badge(badgeCount(for: item))
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
            .safeAreaInset(edge: .bottom) { SidebarStatus() }
        } detail: {
            detail
                .frame(minWidth: 640, minHeight: 500)
        }
        .overlay(alignment: .top) {
            BannerView().animation(.easeInOut(duration: 0.25), value: state.banner)
        }
        .onAppear {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        .onDisappear {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection ?? .dashboard {
        case .dashboard: DashboardView(traffic: state.traffic)
        case .servers: ServersView()
        case .subscriptions: SubscriptionsView()
        case .chains: ChainsView()
        case .routing: RoutingView()
        case .logs: LogsView(logs: state.logs)
        case .settings: SettingsView()
        }
    }

    private func badgeCount(for item: SidebarItem) -> Int {
        switch item {
        case .servers: return state.store.nodes.count
        case .subscriptions: return state.store.subscriptions.count
        case .chains: return state.store.chains.count
        default: return 0
        }
    }
}

struct SidebarStatus: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(spacing: 8) {
                StatusDot(status: state.status, killSwitch: state.killSwitchEngaged)
                VStack(alignment: .leading, spacing: 1) {
                    Text(statusText).font(.caption.weight(.semibold))
                    Text(state.name(of: state.activeTarget))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    state.toggleConnection()
                } label: {
                    Image(systemName: "power")
                }
                .buttonStyle(.borderless)
                .disabled(state.status.isTransitioning)
                .help(state.status.isOn ? "Disconnect" : "Connect")
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
    }

    private var statusText: String {
        switch state.status {
        case .connected: return "Connected"
        case .connecting: return "Connecting…"
        case .disconnecting: return "Disconnecting…"
        case .failed: return "Error"
        case .disconnected: return state.killSwitchEngaged ? "Blocked (kill switch)" : "Disconnected"
        }
    }
}
