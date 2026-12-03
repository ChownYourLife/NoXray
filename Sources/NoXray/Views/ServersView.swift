import SwiftUI
import NoXrayCore

struct QRItem: Identifiable {
    let id = UUID()
    let title: String
    let link: String
}

struct ServersView: View {
    @EnvironmentObject var state: AppState
    @State private var search = ""
    @State private var selection = Set<UUID>()
    @State private var editing: Node?
    @State private var qrItem: QRItem?
    @State private var pendingDelete: Set<UUID>?

    var body: some View {
        List(selection: $selection) {
            if !state.store.chains.isEmpty && search.isEmpty {
                Section("Proxy chains") {
                    ForEach(state.store.chains) { chain in
                        ChainListRow(chain: chain)
                    }
                }
            }
            group(title: "Manual", subscriptionID: nil)
            ForEach(state.store.subscriptions) { subscription in
                group(title: subscription.name.isEmpty ? "Subscription" : subscription.name, subscriptionID: subscription.id)
            }
        }
        .searchable(text: $search, placement: .toolbar, prompt: "Search servers")
        .navigationTitle("Servers")
        .toolbar { toolbarItems }
        .onDeleteCommand { if !selection.isEmpty { pendingDelete = selection } }
        .overlay {
            if state.store.nodes.isEmpty && state.store.chains.isEmpty { EmptyServers(onAdd: { editing = newNode(.vless) }) }
        }
        .sheet(item: $editing) { node in
            NodeEditor(node: node, isNew: state.node(node.id) == nil)
                .environmentObject(state)
        }
        .sheet(item: $qrItem) { item in QRSheet(title: item.title, link: item.link) }
        .confirmationDialog(deleteTitle, isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) { performDelete() }
        } message: {
            Text("Servers that belong to a subscription come back on its next update.")
        }
    }

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItemGroup {
            Button {
                state.importFromClipboard()
            } label: {
                Label("Import", systemImage: "doc.on.clipboard")
            }
            .help("Import share links, base64, Xray JSON or a subscription URL from the clipboard (⇧⌘V)")

            Menu {
                ForEach(ProxyProtocol.allCases) { proto in
                    Button(proto.displayName) { editing = newNode(proto) }
                }
            } label: {
                Label("Add Server", systemImage: "plus")
            }
            .help("Add a server manually")

            Button {
                Task { await state.testAll() }
            } label: {
                Label("Test All", systemImage: "speedometer")
            }
            .help("Measure real delay for every server")

            Button(role: .destructive) {
                pendingDelete = selection
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .disabled(selection.isEmpty)
            .help("Delete the selected servers")
        }
    }

    @ViewBuilder
    private func group(title: String, subscriptionID: UUID?) -> some View {
        let all = state.nodes(inSubscription: subscriptionID)
        let nodes = filtered(all)
        if !nodes.isEmpty {
            Section {
                ForEach(nodes) { node in
                    NodeRow(node: node)
                        .contextMenu { contextMenu(for: node) }
                        .simultaneousGesture(TapGesture(count: 2).onEnded { state.selectAndConnect(.node(node.id)) })
                }
            } header: {
                HStack(spacing: 8) {
                    Text(title)
                    Text("\(all.count)").foregroundStyle(.secondary)
                    Spacer()
                    Button("Test") { Task { await state.testGroup(subscriptionID) } }
                    Button("Use fastest") { Task { await state.selectFastest(in: subscriptionID) } }
                    Button("Sort") { state.sortNodesByLatency(subscriptionID: subscriptionID) }
                        .help("Sort this group by measured delay")
                    if let id = subscriptionID {
                        Button {
                            Task { await state.refreshSubscription(id) }
                        } label: {
                            if state.refreshing.contains(id) {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .help("Update this subscription")
                    }
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for node: Node) -> some View {
        Button("Use This Server") { state.select(.node(node.id)) }
        Button("Use and Connect") { state.selectAndConnect(.node(node.id)) }
        Button("Test Delay") { Task { await state.testLatency([.node(node.id)]) } }
        Divider()
        Button("Edit…") { editing = node }
        Button("Duplicate") { state.duplicate(node) }
        if let link = ProxyLink.export(node) {
            Button("Copy Share Link") { Pasteboard.copy(link) }
            Button("Show QR Code") { qrItem = QRItem(title: node.displayName, link: link) }
        }
        Divider()
        Button("Delete", role: .destructive) {
            pendingDelete = selection.contains(node.id) ? selection : [node.id]
        }
    }

    private func filtered(_ nodes: [Node]) -> [Node] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return nodes }
        return nodes.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.address.localizedCaseInsensitiveContains(query)
                || $0.summary.localizedCaseInsensitiveContains(query)
        }
    }

    private func newNode(_ proto: ProxyProtocol) -> Node {
        var node = Node()
        node.proto = proto
        switch proto {
        case .trojan, .hysteria2:
            node.tls.security = "tls"
        case .shadowsocks:
            node.method = "aes-256-gcm"
            node.port = 8388
        case .socks:
            node.port = 1080
        case .http:
            node.port = 8080
        case .wireguard:
            node.port = 51820
        case .vmess:
            node.method = "auto"
        case .custom:
            node.customJSON = "{\n  \"tag\": \"proxy\",\n  \"protocol\": \"vless\",\n  \"settings\": {}\n}"
        case .vless:
            break
        }
        return node
    }

    private var deleteTitle: String {
        let count = pendingDelete?.count ?? 0
        return count == 1 ? "Delete this item?" : "Delete \(count) items?"
    }

    private func performDelete() {
        guard let ids = pendingDelete else { return }
        let nodeIDs = Set(ids.filter { state.node($0) != nil })
        state.deleteNodes(nodeIDs)
        for id in ids where state.chain(id) != nil { state.deleteChain(id) }
        selection.subtract(ids)
        pendingDelete = nil
    }
}

struct NodeRow: View {
    @EnvironmentObject var state: AppState
    let node: Node

    var body: some View {
        let target = Target.node(node.id)
        let isSelected = state.store.selected == target
        let isActive = isSelected && state.status.isConnected
        HStack(spacing: 10) {
            Button {
                state.select(target)
            } label: {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isActive ? Color.green : (isSelected ? Color.accentColor : Color.secondary))
            }
            .buttonStyle(.plain)
            .help("Use this server")

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(node.displayName).lineLimit(1)
                    if let reason = node.unsupportedReason {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .help(reason)
                    }
                    if node.tls.allowInsecure && node.tls.pinnedPeerCertSha256.isEmpty && !state.store.settings.legacyAllowInsecure {
                        Pill(text: "needs cert pin", color: .orange)
                            .help("This link asks to skip certificate checks (allowInsecure), which current Xray no longer supports. Edit the server and use “Fetch from server” to pin its certificate.")
                    }
                }
                Text("\(node.summary)  ·  \(node.endpoint)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            LatencyBadge(result: state.latencies[node.id], testing: state.testing.contains(node.id))
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

struct ChainListRow: View {
    @EnvironmentObject var state: AppState
    let chain: ProxyChain

    var body: some View {
        let target = Target.chain(chain.id)
        let isSelected = state.store.selected == target
        HStack(spacing: 10) {
            Button {
                state.select(target)
            } label: {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 2) {
                Text("⛓ " + (chain.name.isEmpty ? "Chain" : chain.name)).lineLimit(1)
                Text(state.detail(of: target)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            LatencyBadge(result: state.latencies[chain.id], testing: state.testing.contains(chain.id))
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button("Use This Chain") { state.select(target) }
            Button("Test Delay") { Task { await state.testLatency([target]) } }
        }
    }
}

struct EmptyServers: View {
    @EnvironmentObject var state: AppState
    let onAdd: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "server.rack")
                .font(.system(size: 44))
                .foregroundStyle(.tertiary)
            Text("No servers yet").font(.title3.weight(.semibold))
            Text("Copy a vless://, vmess://, trojan://, ss://, hy2:// link, a base64 list,\nan Xray JSON config or a subscription URL, then import it.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            HStack {
                Button("Import from Clipboard") { state.importFromClipboard() }
                    .buttonStyle(.borderedProminent)
                Button("Add Manually", action: onAdd)
            }
        }
        .padding(40)
    }
}
