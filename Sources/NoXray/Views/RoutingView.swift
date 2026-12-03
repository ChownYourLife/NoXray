import AppKit
import SwiftUI
import NoXrayCore

struct RoutingView: View {
    @EnvironmentObject var state: AppState
    @State private var editing: RoutingRule?

    var body: some View {
        Form {
            Section {
                Picker("Mode", selection: Binding(get: { state.store.routing.mode }, set: { state.setMode($0) })) {
                    ForEach(RoutingMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                .pickerStyle(.segmented)
                Text(modeHelp).font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Mode")
            }

            Section {
                Toggle("Bypass LAN and private addresses", isOn: $state.store.routing.bypassLAN)
                Toggle("Bypass Iranian sites (.ir domains, Iranian geosite and IPs)", isOn: $state.store.routing.bypassIran)
                Toggle("Block ads (geosite:category-ads-all)", isOn: $state.store.routing.blockAds)
                Toggle("Block QUIC (UDP 443) so browsers use TCP", isOn: $state.store.routing.blockQUIC)
                Picker("Domain strategy", selection: $state.store.routing.domainStrategy) {
                    Text("IPIfNonMatch — resolve when no domain rule matches").tag("IPIfNonMatch")
                    Text("AsIs — fastest, IP rules only match raw IPs").tag("AsIs")
                    Text("IPOnDemand — resolve for every IP rule").tag("IPOnDemand")
                }
            } header: {
                Text("Built-in rules")
            } footer: {
                Text("Built-in rules apply after your custom rules. Bypass rules only apply in Rules mode.")
            }

            Section {
                if state.store.routing.rules.isEmpty {
                    Text("No custom rules. Add one to send specific sites through a different server, directly, or to block them.")
                        .foregroundStyle(.secondary)
                }
                ForEach(state.store.routing.rules) { rule in
                    RuleRow(rule: rule,
                            onEdit: { editing = rule },
                            onMove: { move(rule.id, by: $0) },
                            onDelete: { state.store.routing.rules.removeAll { $0.id == rule.id } })
                }
                .onMove { from, to in state.store.routing.rules.move(fromOffsets: from, toOffset: to) }
            } header: {
                HStack {
                    Text("Custom rules — first match wins")
                    Spacer()
                    templatesMenu
                    Button("Export") { exportRules() }
                        .disabled(state.store.routing.rules.isEmpty)
                    Button("Import") { importRules() }
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Routing")
        .sheet(item: $editing) { rule in
            RuleEditor(rule: rule, isNew: !state.store.routing.rules.contains { $0.id == rule.id })
                .environmentObject(state)
        }
    }

    private var modeHelp: String {
        switch state.store.routing.mode {
        case .rule: return "Rules mode: custom and built-in rules decide where each connection goes; anything else uses the selected server."
        case .global: return "Global mode: every connection uses the selected server. Custom rules are ignored."
        case .direct: return "Direct mode: nothing is proxied."
        }
    }

    private var templatesMenu: some View {
        Menu {
            Button("Empty rule") { editing = template(name: "New rule", outbound: .direct) }
            Divider()
            Button("Send domains through the proxy") {
                editing = template(name: "Always proxy", domains: ["example.com"], outbound: .proxy)
            }
            Button("Send domains directly") {
                editing = template(name: "Always direct", domains: ["example.com"], outbound: .direct)
            }
            Button("Block domains") {
                editing = template(name: "Block", domains: ["example.com"], outbound: .block)
            }
            Divider()
            Button("Telegram through the proxy") {
                editing = template(name: "Telegram", domains: ["geosite:telegram"], ips: ["geoip:telegram"], outbound: .proxy)
            }
            Button("BitTorrent directly") {
                var rule = template(name: "BitTorrent", outbound: .direct)
                rule.protocols = ["bittorrent"]
                editing = rule
            }
            Button("Route sites through a specific server…") {
                let first = state.store.nodes.first.map { RuleOutbound.node($0.id) } ?? .proxy
                editing = template(name: "Via server", domains: ["example.com"], outbound: first)
            }
        } label: {
            Label("Add rule", systemImage: "plus")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func template(name: String, domains: [String] = [], ips: [String] = [], outbound: RuleOutbound) -> RoutingRule {
        var rule = RoutingRule()
        rule.name = name
        rule.domains = domains
        rule.ips = ips
        rule.outbound = outbound
        return rule
    }

    private func move(_ id: UUID, by offset: Int) {
        guard let index = state.store.routing.rules.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard state.store.routing.rules.indices.contains(target) else { return }
        state.store.routing.rules.swapAt(index, target)
    }

    private func exportRules() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(state.store.routing.rules) else { return }
        Pasteboard.copy(String(decoding: data, as: UTF8.self))
        state.show("Copied \(state.store.routing.rules.count) rules to the clipboard.", error: false)
    }

    private func importRules() {
        guard let text = NSPasteboard.general.string(forType: .string),
              let rules = try? JSONDecoder().decode([RoutingRule].self, from: Data(text.utf8)), !rules.isEmpty else {
            state.show("The clipboard doesn't contain exported NoXray rules.", error: true)
            return
        }
        let imported = rules.map { rule -> RoutingRule in
            var copy = rule
            copy.id = UUID()
            return copy
        }
        state.store.routing.rules.append(contentsOf: imported)
        state.show("Imported \(imported.count) rules.", error: false)
    }
}

struct RuleRow: View {
    @EnvironmentObject var state: AppState
    let rule: RoutingRule
    let onEdit: () -> Void
    let onMove: (Int) -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Toggle("Enabled", isOn: Binding(
                get: { rule.enabled },
                set: { value in
                    if let index = state.store.routing.rules.firstIndex(where: { $0.id == rule.id }) {
                        state.store.routing.rules[index].enabled = value
                    }
                }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.name.isEmpty ? "Untitled rule" : rule.name)
                    .foregroundStyle(rule.enabled ? Color.primary : Color.secondary)
                Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Pill(text: rule.outbound.title(in: state), color: rule.outbound.color)
            Button { onMove(-1) } label: { Image(systemName: "chevron.up") }.help("Move up")
            Button { onMove(1) } label: { Image(systemName: "chevron.down") }.help("Move down")
            Button(action: onEdit) { Image(systemName: "pencil") }.help("Edit")
            Button(action: onDelete) { Image(systemName: "trash") }.help("Delete")
        }
        .buttonStyle(.borderless)
    }

    private var summary: String {
        var parts: [String] = []
        if !rule.domains.isEmpty { parts.append(rule.domains.count == 1 ? rule.domains[0] : "\(rule.domains.count) domains") }
        if !rule.ips.isEmpty { parts.append(rule.ips.count == 1 ? rule.ips[0] : "\(rule.ips.count) IP ranges") }
        if !rule.ports.isEmpty { parts.append("port \(rule.ports)") }
        if !rule.network.isEmpty { parts.append(rule.network) }
        if !rule.protocols.isEmpty { parts.append(rule.protocols.joined(separator: "/")) }
        if !rule.processes.isEmpty { parts.append("\(rule.processes.count) apps") }
        return parts.isEmpty ? "Matches nothing yet" : parts.joined(separator: " · ")
    }
}

struct RuleEditor: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var rule: RoutingRule
    let isNew: Bool

    init(rule: RoutingRule, isNew: Bool) {
        _rule = State(initialValue: rule)
        self.isNew = isNew
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $rule.name)
                    Picker("Send to", selection: $rule.outbound) {
                        Text("Proxy (selected server)").tag(RuleOutbound.proxy)
                        Text("Direct").tag(RuleOutbound.direct)
                        Text("Block").tag(RuleOutbound.block)
                        if !state.store.chains.isEmpty {
                            Divider()
                            ForEach(state.store.chains) { chain in
                                Text("⛓ " + (chain.name.isEmpty ? "Chain" : chain.name)).tag(RuleOutbound.chain(chain.id))
                            }
                        }
                        if !state.store.nodes.isEmpty {
                            Divider()
                            ForEach(state.store.nodes) { node in
                                Text(node.displayName).tag(RuleOutbound.node(node.id))
                            }
                        }
                    }
                }
                Section {
                    LinesEditor(lines: $rule.domains, placeholder: "google.com\ngeosite:telegram\nkeyword:shop\nregexp:\\.ir$")
                } header: {
                    Text("Domains (one per line)")
                } footer: {
                    Text("A bare domain also matches its subdomains. Prefixes: full:, keyword:, regexp:, geosite:, ext:file.dat:tag.")
                }
                Section {
                    LinesEditor(lines: $rule.ips, placeholder: "geoip:ir\n91.108.4.0/22\n2001:db8::/32")
                } header: {
                    Text("IP addresses (one per line)")
                } footer: {
                    Text("A domain OR an IP match is enough. The conditions below must also match.")
                }
                Section("Extra conditions") {
                    TextField("Ports", text: $rule.ports, prompt: Text("e.g. 443 or 1000-2000,8443"))
                    Picker("Network", selection: $rule.network) {
                        Text("Any").tag("")
                        Text("TCP").tag("tcp")
                        Text("UDP").tag("udp")
                    }
                    HStack {
                        Text("Sniffed protocol")
                        Spacer()
                        ForEach(["http", "tls", "quic", "bittorrent"], id: \.self) { name in
                            Toggle(name, isOn: Binding(
                                get: { rule.protocols.contains(name) },
                                set: { on in
                                    rule.protocols.removeAll { $0 == name }
                                    if on { rule.protocols.append(name) }
                                }))
                                .toggleStyle(.checkbox)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Apps (process name or full path, needs a recent Xray core)").font(.caption).foregroundStyle(.secondary)
                        LinesEditor(lines: $rule.processes, placeholder: "Telegram\n/Applications/Safari.app/")
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Toggle("Enabled", isOn: $rule.enabled)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add Rule" : "Save") { save() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 560, height: 640)
    }

    private func save() {
        var value = rule
        value.name = value.name.trimmingCharacters(in: .whitespaces)
        if let index = state.store.routing.rules.firstIndex(where: { $0.id == value.id }) {
            state.store.routing.rules[index] = value
        } else {
            state.store.routing.rules.insert(value, at: 0)
        }
        dismiss()
    }
}
