import SwiftUI
import NoXrayCore

struct SubscriptionsView: View {
    @EnvironmentObject var state: AppState
    @State private var editing: ProxySubscription?
    @State private var pendingDelete: ProxySubscription?

    var body: some View {
        List {
            ForEach(state.store.subscriptions) { subscription in
                SubscriptionRow(subscription: subscription,
                                onEdit: { editing = subscription },
                                onDelete: { pendingDelete = subscription })
                    .padding(.vertical, 6)
            }
        }
        .navigationTitle("Subscriptions")
        .toolbar {
            ToolbarItemGroup {
                Button {
                    editing = ProxySubscription()
                } label: {
                    Label("Add Subscription", systemImage: "plus")
                }
                Button {
                    Task { await state.refreshAllSubscriptions() }
                } label: {
                    Label("Update All", systemImage: "arrow.clockwise")
                }
                .disabled(state.store.subscriptions.isEmpty)
            }
        }
        .overlay {
            if state.store.subscriptions.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 42)).foregroundStyle(.tertiary)
                    Text("No subscriptions").font(.title3.weight(.semibold))
                    Text("Add the subscription link from your provider. NoXray keeps it updated,\nshows remaining traffic and the expiry date.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    Button("Add Subscription") { editing = ProxySubscription() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(40)
            }
        }
        .sheet(item: $editing) { subscription in
            SubscriptionEditor(subscription: subscription, isNew: state.subscription(subscription.id) == nil)
                .environmentObject(state)
        }
        .confirmationDialog("Delete “\(pendingDelete?.name ?? "")” and its servers?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let subscription = pendingDelete { state.deleteSubscription(subscription.id) }
                pendingDelete = nil
            }
        }
    }
}

struct SubscriptionRow: View {
    @EnvironmentObject var state: AppState
    let subscription: ProxySubscription
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Toggle("Enabled", isOn: Binding(get: { subscription.enabled }, set: { value in
                    var updated = subscription
                    updated.enabled = value
                    state.saveSubscription(updated)
                }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)

                VStack(alignment: .leading, spacing: 2) {
                    Text(subscription.name.isEmpty ? "Subscription" : subscription.name).font(.headline)
                    Text(maskedURL)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Text("\(state.nodes(inSubscription: subscription.id).count) servers")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    Task { await state.refreshSubscription(subscription.id) }
                } label: {
                    if state.refreshing.contains(subscription.id) {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .help("Update now")
                Button(action: onEdit) { Image(systemName: "pencil") }.help("Edit")
                Button {
                    if let link = URL(string: subscription.url) { Pasteboard.copy(link.absoluteString) }
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .help("Copy URL")
                Button(action: onDelete) { Image(systemName: "trash") }.help("Delete")
            }
            .buttonStyle(.borderless)

            if let total = subscription.totalBytes, total > 0 {
                let used = subscription.usedBytes ?? 0
                ProgressView(value: Double(min(used, total)), total: Double(total))
                    .tint(used >= total * 9 / 10 ? Color.red : Color.accentColor)
                HStack {
                    Text("\(Format.bytes(used)) of \(Format.bytes(total)) used · \(Format.bytes(max(0, total - used))) left")
                    Spacer()
                    expiryText
                }
                .font(.caption)
            } else if subscription.expiresAt != nil {
                HStack { Spacer(); expiryText }.font(.caption)
            }

            HStack(spacing: 6) {
                if let error = subscription.lastError {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(error).foregroundStyle(.orange).lineLimit(2).textSelection(.enabled)
                } else if let updated = subscription.lastUpdated {
                    Text("Updated \(Format.relative(updated))").foregroundStyle(.secondary)
                } else {
                    Text("Never updated").foregroundStyle(.secondary)
                }
                Spacer()
                Text(subscription.autoUpdateHours > 0 ? "Auto-update every \(subscription.autoUpdateHours) h" : "Manual updates")
                    .foregroundStyle(.tertiary)
            }
            .font(.caption)
        }
    }

    @ViewBuilder
    private var expiryText: some View {
        if let expiry = subscription.expiresAt {
            let days = Int(expiry.timeIntervalSinceNow / 86_400)
            if expiry < Date() {
                Text("Expired").foregroundStyle(.red)
            } else {
                Text(days > 0 ? "Expires in \(days) day\(days == 1 ? "" : "s")" : "Expires today")
                    .foregroundStyle(days < 3 ? Color.orange : Color.secondary)
            }
        }
    }

    private var maskedURL: String {
        guard let url = URL(string: subscription.url), let host = url.host else { return subscription.url }
        return "\(url.scheme ?? "https")://\(host)/…"
    }
}

struct SubscriptionEditor: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var subscription: ProxySubscription
    let isNew: Bool
    @State private var errorMessage: String?

    init(subscription: ProxySubscription, isNew: Bool) {
        _subscription = State(initialValue: subscription)
        self.isNew = isNew
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $subscription.name, prompt: Text("My provider"))
                    TextField("URL", text: $subscription.url, prompt: Text("https://…"))
                    Toggle("Enabled", isOn: $subscription.enabled)
                    Picker("Auto-update", selection: $subscription.autoUpdateHours) {
                        Text("Off").tag(0)
                        ForEach([1, 3, 6, 12, 24, 48], id: \.self) { hours in Text("Every \(hours) h").tag(hours) }
                    }
                }
                Section {
                    TextField("User-Agent", text: $subscription.userAgent, prompt: Text(state.store.settings.subscriptionUserAgent))
                    TextField("Only names matching", text: $subscription.includeFilter, prompt: Text("regex, optional"))
                    TextField("Skip names matching", text: $subscription.excludeFilter, prompt: Text("regex, optional"))
                } header: {
                    Text("Advanced")
                } footer: {
                    Text("Some panels return a different format depending on the User-Agent. The default asks for v2rayN-style links.")
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if let message = errorMessage {
                    Text(message).foregroundStyle(.red).font(.caption)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add & Update" : "Save") { save() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 520, height: 460)
    }

    private func save() {
        var value = subscription
        value.url = value.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value.url), url.scheme == "http" || url.scheme == "https", url.host != nil else {
            errorMessage = "Enter a valid http(s) URL."
            return
        }
        for pattern in [value.includeFilter, value.excludeFilter] where !pattern.trimmingCharacters(in: .whitespaces).isEmpty {
            if (try? NSRegularExpression(pattern: pattern)) == nil {
                errorMessage = "Invalid regular expression: \(pattern)"
                return
            }
        }
        if value.name.trimmingCharacters(in: .whitespaces).isEmpty { value.name = url.host ?? "Subscription" }
        state.saveSubscription(value)
        if !isNew { Task { await state.refreshSubscription(value.id) } }
        dismiss()
    }
}
