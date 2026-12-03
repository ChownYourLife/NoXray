import SwiftUI
import NoXrayCore

struct ChainsView: View {
    @EnvironmentObject var state: AppState
    @State private var editing: ProxyChain?
    @State private var pendingDelete: ProxyChain?

    var body: some View {
        List {
            Section {
                Text("A chain sends your traffic through several servers in order: it enters the first and reaches the internet from the last. Use it to hide your real IP from the exit server, to reach a server that's blocked in your country through one that isn't, or to get a clean exit IP. Each hop dials the next through Xray's dialerProxy, so every hop keeps its own transport and TLS.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
            }
            ForEach(state.store.chains) { chain in
                ChainCard(chain: chain, onEdit: { editing = chain }, onDelete: { pendingDelete = chain })
                    .padding(.vertical, 6)
            }
        }
        .navigationTitle("Proxy Chains")
        .toolbar {
            ToolbarItem {
                Button {
                    var chain = ProxyChain()
                    chain.name = "Chain \(state.store.chains.count + 1)"
                    editing = chain
                } label: {
                    Label("New Chain", systemImage: "plus")
                }
                .disabled(state.store.nodes.count < 2)
                .help(state.store.nodes.count < 2 ? "Add at least two servers first" : "Create a chain")
            }
        }
        .sheet(item: $editing) { chain in
            ChainEditor(chain: chain, isNew: state.chain(chain.id) == nil)
                .environmentObject(state)
        }
        .confirmationDialog("Delete “\(pendingDelete?.name ?? "")”?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let chain = pendingDelete { state.deleteChain(chain.id) }
                pendingDelete = nil
            }
        }
    }
}

struct ChainCard: View {
    @EnvironmentObject var state: AppState
    let chain: ProxyChain
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        let target = Target.chain(chain.id)
        let isSelected = state.store.selected == target
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(chain.name.isEmpty ? "Chain" : chain.name).font(.headline)
                if isSelected { Pill(text: state.status.isConnected ? "Active" : "Selected", color: .green) }
                Spacer()
                LatencyBadge(result: state.latencies[chain.id], testing: state.testing.contains(chain.id))
                Button("Test") { Task { await state.testLatency([target]) } }
                Button(isSelected ? "Selected" : "Use") { state.select(target) }.disabled(isSelected)
                Button(action: onEdit) { Image(systemName: "pencil") }.help("Edit")
                Button(action: onDelete) { Image(systemName: "trash") }.help("Delete")
            }
            .buttonStyle(.borderless)
            ChainPath(hops: chain.hops)
        }
    }
}

struct ChainPath: View {
    @EnvironmentObject var state: AppState
    let hops: [UUID]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Pill(text: "This Mac", color: .secondary)
                ForEach(hops.indices, id: \.self) { index in
                    Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                    Pill(text: (hops.indices.contains(index) ? state.node(hops[index])?.displayName : nil) ?? "Deleted", color: .blue)
                }
                Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                Pill(text: "Internet", color: .green)
            }
        }
    }
}

struct ChainEditor: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var chain: ProxyChain
    let isNew: Bool

    init(chain: ProxyChain, isNew: Bool) {
        _chain = State(initialValue: chain)
        self.isNew = isNew
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $chain.name)
                }
                Section {
                    if chain.hops.isEmpty {
                        Text("Add servers in the order traffic should pass through them.").foregroundStyle(.secondary)
                    }
                    ForEach(chain.hops.indices, id: \.self) { index in
                        HStack {
                            Text(index == 0 ? "Entry" : (index == chain.hops.count - 1 ? "Exit" : "Hop \(index + 1)"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .leading)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(hop(index)?.displayName ?? "Deleted server")
                                Text(hop(index)?.summary ?? "")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button { move(index, by: -1) } label: { Image(systemName: "chevron.up") }
                                .disabled(index == 0)
                            Button { move(index, by: 1) } label: { Image(systemName: "chevron.down") }
                                .disabled(index == chain.hops.count - 1)
                            Button {
                                if chain.hops.indices.contains(index) { chain.hops.remove(at: index) }
                            } label: { Image(systemName: "minus.circle") }
                        }
                        .buttonStyle(.borderless)
                    }
                    addMenu
                } header: {
                    Text("Servers (entry → exit)")
                }
                Section("Path") {
                    ChainPath(hops: chain.hops)
                    ForEach(issues, id: \.self) { issue in
                        Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption)
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Create Chain" : "Save") {
                    state.saveChain(chain)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chain.hops.count < 2 || Set(chain.hops).count != chain.hops.count)
            }
            .padding(12)
        }
        .frame(width: 560, height: 560)
    }

    private var addMenu: some View {
        Menu {
            let manual = state.nodes(inSubscription: nil)
            if !manual.isEmpty {
                Section("Manual") {
                    ForEach(manual) { node in Button(node.displayName) { chain.hops.append(node.id) } }
                }
            }
            ForEach(state.store.subscriptions) { subscription in
                let list = state.nodes(inSubscription: subscription.id)
                if !list.isEmpty {
                    Section(subscription.name.isEmpty ? "Subscription" : subscription.name) {
                        ForEach(list) { node in Button(node.displayName) { chain.hops.append(node.id) } }
                    }
                }
            }
        } label: {
            Label("Add server", systemImage: "plus")
        }
    }

    private var issues: [String] {
        var result: [String] = []
        if chain.hops.count < 2 { result.append("A chain needs at least two servers.") }
        if Set(chain.hops).count != chain.hops.count { result.append("The same server appears twice.") }
        for (index, id) in chain.hops.enumerated() {
            guard let node = state.node(id) else { continue }
            if let reason = node.unsupportedReason { result.append("\(node.displayName): \(reason)") }
            if index > 0, node.proto == .hysteria2 || node.proto == .wireguard {
                result.append("\(node.displayName) uses UDP, so the hop before it must be able to carry UDP.")
            }
        }
        return result
    }

    private func hop(_ index: Int) -> Node? {
        chain.hops.indices.contains(index) ? state.node(chain.hops[index]) : nil
    }

    private func move(_ index: Int, by offset: Int) {
        let target = index + offset
        guard chain.hops.indices.contains(index), chain.hops.indices.contains(target) else { return }
        chain.hops.swapAt(index, target)
    }
}
