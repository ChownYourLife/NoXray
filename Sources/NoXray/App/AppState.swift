import AppKit
import Combine
import Network
import ServiceManagement
import SwiftUI
import NoXrayCore

enum ConnectionStatus: Equatable {
    case disconnected
    case connecting
    case connected(since: Date)
    case disconnecting
    case failed(String)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var isTransitioning: Bool {
        switch self {
        case .connecting, .disconnecting: return true
        default: return false
        }
    }

    /// On, or on the way to being on.
    var isOn: Bool {
        switch self {
        case .connected, .connecting: return true
        default: return false
        }
    }
}

struct Banner: Equatable, Identifiable {
    let id = UUID()
    let message: String
    let isError: Bool
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var store: AppStore {
        didSet { storeDidChange() }
    }
    @Published private(set) var status: ConnectionStatus = .disconnected
    @Published private(set) var killSwitchEngaged = false
    @Published private(set) var helperState: HelperState = .unknown
    @Published private(set) var core: CoreInfo?
    @Published private(set) var latencies: [UUID: LatencyResult] = [:]
    @Published private(set) var testing: Set<UUID> = []
    @Published private(set) var refreshing: Set<UUID> = []
    @Published private(set) var activity: String?
    @Published private(set) var systemProxyApplied = false
    @Published private(set) var warnings: [String] = []
    @Published var banner: Banner?
    /// TUN mode: the root frontend is up and the system DNS points at it.
    @Published private(set) var tunRunning = false
    /// The utun interface TUN mode uses (or is about to use).
    @Published private(set) var tunInterface: String?
    /// Version of the protected Xray copy the TUN frontend runs.
    @Published private(set) var tunCoreVersion: String?

    let logs = LogStore()
    let traffic = TrafficMonitor()

    private let coreProcess = CoreProcess()
    private var metricsPort: Int?
    private var runningConfigText: String?
    private var runningTarget: Target?
    private var runningThroughHelper = false
    private var appliedProxySignature: String?
    private var restartAttempts = 0
    private var saveTask: Task<Void, Never>?
    private var applyTask: Task<Void, Never>?
    private var bannerTask: Task<Void, Never>?
    private var networkTask: Task<Void, Never>?
    private var autoUpdateTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private var lastServices: [String] = []
    private var assetIndex: GeoAssetIndex?
    private var cancellables = Set<AnyCancellable>()

    // TUN mode
    /// Local SOCKS port the TUN frontend forwards to (stable while the frontend runs).
    private var tunPort: Int?
    /// Physical interface Xray's own connections are bound to.
    private var tunBindInterface: String?
    private var tunBootstrapDNS: [String] = []
    /// The preferred interface name `tunInterface` was chosen for.
    private var tunPreferredName: String?
    /// Physical interface + network-provided DNS when Xray was last configured for TUN mode.
    private var tunNetworkFingerprint: String?
    private var tunSignature: String?
    private var tunMonitorTask: Task<Void, Never>?
    private var tunRestartAttempts = 0

    private static let proxyMarkerKey = "systemProxyApplied"

    private init() {
        store = Persistence.load()
        let logs = self.logs
        coreProcess.onLine = { line in logs.append(line) }
        coreProcess.onExit = { [weak self] status, requested in
            Task { @MainActor in self?.coreDidExit(code: status, requested: requested) }
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        logs.append("NoXray \(version) started.", level: .info)
        observeSystem()
        Task { await bootstrap() }
    }

    // MARK: - Derived data

    var nodes: [Node] { store.nodes }
    var settings: AppSettings { store.settings }

    func node(_ id: UUID) -> Node? { store.nodes.first { $0.id == id } }
    func chain(_ id: UUID) -> ProxyChain? { store.chains.first { $0.id == id } }
    func subscription(_ id: UUID) -> ProxySubscription? { store.subscriptions.first { $0.id == id } }
    func nodes(inSubscription id: UUID?) -> [Node] { store.nodes.filter { $0.subscriptionID == id } }

    func name(of target: Target?) -> String {
        switch target {
        case .node(let id)?: return node(id)?.displayName ?? "Deleted server"
        case .chain(let id)?: return chain(id).map { "⛓ " + ($0.name.isEmpty ? "Chain" : $0.name) } ?? "Deleted chain"
        case nil: return "No server selected"
        }
    }

    func detail(of target: Target?) -> String {
        switch target {
        case .node(let id)?: return node(id)?.summary ?? ""
        case .chain(let id)?:
            guard let found = chain(id) else { return "" }
            return found.hops.map { node($0)?.displayName ?? "?" }.joined(separator: " → ")
        case nil: return ""
        }
    }

    var activeTarget: Target? { status.isOn ? (runningTarget ?? store.selected) : store.selected }

    var menuBarSymbol: String {
        switch status {
        case .connected: return "bolt.shield.fill"
        case .connecting, .disconnecting: return "bolt.horizontal.circle"
        case .failed: return killSwitchEngaged ? "exclamationmark.shield.fill" : "exclamationmark.shield"
        case .disconnected: return killSwitchEngaged ? "lock.shield" : "bolt.shield"
        }
    }

    var needsCleanupOnQuit: Bool {
        status != .disconnected || systemProxyApplied || killSwitchEngaged || coreProcess.isRunning || tunRunning
    }

    // MARK: - Startup

    private func bootstrap() async {
        await refreshCoreInfo()
        helperState = await PrivilegedHelper.status()

        // Clean up after a crash or force quit.
        _ = await Shell.run("/usr/bin/pkill", ["-f", Paths.mainConfig.path], timeout: 5)
        if TunFrontend.isRunning() || TunFrontend.dnsTakenOver {
            if helperState.isUsable {
                do {
                    try await TunFrontend.stop()
                    logs.append("Stopped TUN mode left over from the last session and restored the system DNS.")
                } catch {
                    logs.append("Couldn't stop the TUN mode left over from the last session: \(error.localizedDescription)", level: .error)
                }
            } else {
                logs.append("TUN mode from the last session is still active, but the helper can't be used. Reinstall it in Settings › Kill Switch.", level: .error)
            }
        }
        tunCoreVersion = await TunFrontend.protectedCoreVersion()
        if UserDefaults.standard.bool(forKey: Self.proxyMarkerKey) {
            logs.append("Restoring the system proxy settings left over from the last session.")
            try? await SystemProxy.clear(helperAvailable: helperState.isUsable)
            UserDefaults.standard.set(false, forKey: Self.proxyMarkerKey)
        }
        if helperState.isUsable, await KillSwitch.isActive() {
            let ks = store.settings.killSwitch
            if ks.enabled && ks.keepOnDisconnect {
                killSwitchEngaged = true
                logs.append("Kill switch is active (lockdown mode).", level: .warning)
            } else {
                try? await KillSwitch.disable()
                logs.append("Removed kill switch rules left over from the last session.")
            }
        }

        if store.selected == nil, let first = store.nodes.first { store.selected = .node(first.id) }
        if store.settings.autoConnectOnLaunch, store.selected != nil { await connect() }
        startAutoUpdateLoop()
    }

    func refreshCoreInfo() async {
        if let path = CoreLocator.locate(customPath: store.settings.xrayPath) {
            core = CoreInfo(path: path, version: await CoreLocator.version(of: path))
            CoreLocator.ensureAssets(corePath: path)
        } else {
            core = nil
            logs.append("Xray core not found. Download it in Settings › Core.", level: .warning)
        }
        assetIndex = nil
    }

    private func currentAssetIndex() -> GeoAssetIndex? {
        guard CoreLocator.assetsPresent else { return nil }
        if let index = assetIndex { return index }
        let index = GeoAssetIndex(directory: Paths.assetsDirectory)
        assetIndex = index
        return index
    }

    // MARK: - Connect / disconnect

    func toggleConnection() {
        Task {
            if status.isOn { await disconnect() } else { await connect() }
        }
    }

    func connect() async {
        guard !status.isTransitioning, !status.isConnected else { return }
        guard let target = store.selected else {
            show("Choose a server first.", error: true)
            return
        }
        status = .connecting
        restartAttempts = 0
        tunRestartAttempts = 0
        do {
            try await startCore(target: target)
            try await applyProtection()
            status = .connected(since: Date())
            traffic.start(port: metricsPort)
            logs.append("Connected — \(name(of: target)).")
        } catch {
            logs.append("Connect failed: \(error.localizedDescription)", level: .error)
            await teardown(keepKillSwitch: false)
            status = .failed(error.localizedDescription)
            show(error.localizedDescription, error: true)
        }
    }

    func disconnect() async {
        switch status {
        case .disconnected, .disconnecting: return
        default: break
        }
        status = .disconnecting
        let ks = store.settings.killSwitch
        await teardown(keepKillSwitch: ks.enabled && ks.keepOnDisconnect)
        status = .disconnected
        logs.append("Disconnected.")
    }

    private func xrayEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["XRAY_LOCATION_ASSET"] = Paths.assetsDirectory.path
        return environment
    }

    private func buildConfig(target: Target) throws -> String {
        let builder = XrayConfigBuilder(store: store, assets: currentAssetIndex())
        let config = try builder.buildMain(target: target, metricsPort: metricsPort, tun: tunContext)
        warnings = builder.warnings
        for warning in builder.warnings { logs.append("⚠️ \(warning)", level: .warning) }
        return config.serialized()
    }

    /// What the config builder needs in TUN mode (nil when TUN is off or not prepared).
    private var tunContext: TunContext? {
        guard store.settings.tun.enabled, let port = tunPort, let interface = tunBindInterface else { return nil }
        return TunContext(inboundPort: port, bindInterface: interface, bootstrapDNS: tunBootstrapDNS)
    }

    /// The network's DNS servers for looking up server addresses in TUN mode.
    private func currentBootstrapDNS() -> [String] {
        let custom = store.settings.tun.bootstrapDNS.splitList(separators: ", \n").filter { $0.isIPAddress }
        if !custom.isEmpty { return custom }
        return Array(NetworkInfo.dnsServers(excluding: [TunFrontend.dnsAddress]).prefix(2))
    }

    /// Identifies the network TUN mode is configured for; nil while offline.
    private func currentNetworkFingerprint() -> String? {
        guard let interface = NetworkInfo.primaryInterface(), interface != tunInterface else { return nil }
        let customDNS = !store.settings.tun.bootstrapDNS.trimmed.isEmpty
        return interface + "|" + (customDNS ? "" : NetworkInfo.networkProvidedDNS().joined(separator: ","))
    }

    /// Reads the physical interface and DNS servers TUN mode builds on, and picks the local port
    /// the frontend forwards to (kept while the frontend runs).
    private func prepareTunEnvironment() throws {
        guard let interface = NetworkInfo.primaryInterface(), interface != tunInterface else {
            throw AppError("TUN mode needs an active network connection (Wi-Fi or Ethernet).")
        }
        tunBindInterface = interface
        let fingerprint = currentNetworkFingerprint()
        // While the TUN owns the system DNS, the network's servers can't be read from the global
        // settings any more: keep the ones found at the start unless the network changed.
        let sameNetwork = tunRunning && fingerprint == tunNetworkFingerprint && !tunBootstrapDNS.isEmpty
        let custom = !store.settings.tun.bootstrapDNS.trimmed.isEmpty
        if custom || !sameNetwork {
            let dns = currentBootstrapDNS()
            if !dns.isEmpty {
                tunBootstrapDNS = dns
            } else if tunBootstrapDNS.isEmpty {
                tunBootstrapDNS = ["1.1.1.1"]
            }
        }
        tunNetworkFingerprint = fingerprint
        let inbound = store.settings.inbound
        if let port = tunPort, port != inbound.socksPort, port != inbound.httpPort, !NetUtil.isPortOpen(port) {
            return
        }
        guard let port = NetUtil.freePorts(3).first(where: { $0 != inbound.socksPort && $0 != inbound.httpPort }) else {
            throw AppError("No free local port for TUN mode.")
        }
        tunPort = port
    }

    private func startCore(target: Target) async throws {
        guard let xray = CoreLocator.locate(customPath: store.settings.xrayPath) else {
            throw AppError("Xray core not found. Download it in Settings › Core.")
        }
        CoreLocator.ensureAssets(corePath: xray)
        if store.settings.tun.enabled {
            try prepareTunEnvironment()
        } else {
            tunBindInterface = nil
        }
        metricsPort = NetUtil.freePorts(2).first { $0 != tunPort }
        let text = try buildConfig(target: target)
        try Paths.writePrivate(text, to: Paths.mainConfig)

        let check = await Shell.run(xray, ["run", "-test", "-c", Paths.mainConfig.path],
                                    environment: xrayEnvironment(), timeout: 30)
        guard check.succeeded else {
            let detail = check.output.split(separator: "\n").suffix(4).joined(separator: "\n")
            throw AppError("Xray rejected the configuration:\n\(detail)")
        }

        let inbound = store.settings.inbound
        for port in [inbound.socksPort, inbound.httpPort] where NetUtil.isPortOpen(port) {
            throw AppError("Port \(port) is already in use by another app. Change it in Settings › Proxy.")
        }

        let throughHelper = store.settings.killSwitch.enabled
        if throughHelper {
            try await ensureHelperReady()
            try coreProcess.start(executable: "/usr/bin/sudo",
                                  arguments: ["-n", Paths.helperInstallPath, "launch-core", xray,
                                              Paths.mainConfig.path, Paths.assetsDirectory.path],
                                  environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"])
        } else {
            try coreProcess.start(executable: xray, arguments: ["run", "-c", Paths.mainConfig.path],
                                  environment: xrayEnvironment())
        }
        runningThroughHelper = throughHelper
        runningConfigText = text
        runningTarget = target

        let ready = await NetUtil.waitForPort(inbound.socksPort, timeout: 8)
        guard ready, coreProcess.isRunning else {
            await stopCore()
            throw AppError("Xray didn't start. Open the Logs tab for details.")
        }
    }

    /// Stops Xray. Xray always runs as the current user, so it's signalled directly too:
    /// when it was started through sudo, the root-owned sudo process may refuse our signals.
    private func stopCore() async {
        coreProcess.prepareToStop()
        _ = await Shell.run("/usr/bin/pkill", ["-f", Paths.mainConfig.path], timeout: 5)
        await coreProcess.stop()
    }

    /// Kill switch, TUN mode and system proxy, according to the current settings.
    private func applyProtection() async throws {
        let tunMode = store.settings.tun.enabled
        if tunMode {
            // Settle the interface name first: the kill switch has to let traffic into it.
            let preferred = store.settings.tun.interfaceName
            if !tunRunning || tunPreferredName != preferred {
                if tunRunning { await stopTun() }
                tunInterface = TunFrontend.freeInterfaceName(preferred: preferred)
                tunPreferredName = preferred
            }
        }

        let ks = store.settings.killSwitch
        if ks.enabled {
            try await KillSwitch.enable(allowLAN: ks.allowLAN, allowDNS: ks.allowDNS,
                                        tunInterface: tunMode ? tunInterface : nil)
            if !killSwitchEngaged { logs.append("Kill switch engaged.") }
            killSwitchEngaged = true
        } else if killSwitchEngaged {
            try? await KillSwitch.disable()
            killSwitchEngaged = false
            logs.append("Kill switch released.")
        }

        if tunMode {
            if systemProxyApplied {
                try? await SystemProxy.clear(helperAvailable: helperState.isUsable)
                markProxy(applied: false)
            }
            try await startTunIfNeeded()
            return
        }
        if tunRunning || TunFrontend.dnsTakenOver { await stopTun() }

        let proxy = store.settings.systemProxy
        if proxy.enabled {
            let signature = proxySignature()
            if !systemProxyApplied || signature != appliedProxySignature {
                try await applySystemProxy()
            }
        } else if systemProxyApplied {
            try? await SystemProxy.clear(helperAvailable: helperState.isUsable)
            markProxy(applied: false)
        }
    }

    private func proxySignature() -> String {
        let s = store.settings
        return "\(s.inbound.httpPort)|\(s.inbound.socksPort)|\(s.systemProxy.setSOCKS)|\(s.systemProxy.bypass)"
    }

    private func applySystemProxy() async throws {
        let s = store.settings
        let bypass = s.systemProxy.bypass.splitList(separators: ",\n ")
        try await SystemProxy.apply(httpPort: s.inbound.httpPort,
                                    socksPort: s.systemProxy.setSOCKS ? s.inbound.socksPort : nil,
                                    bypass: bypass,
                                    helperAvailable: helperState.isUsable)
        markProxy(applied: true)
        appliedProxySignature = proxySignature()
        lastServices = await SystemProxy.services()
    }

    private func markProxy(applied: Bool) {
        systemProxyApplied = applied
        if !applied { appliedProxySignature = nil }
        UserDefaults.standard.set(applied, forKey: Self.proxyMarkerKey)
    }

    private func teardown(keepKillSwitch: Bool) async {
        traffic.stop()
        if systemProxyApplied {
            do {
                try await SystemProxy.clear(helperAvailable: helperState.isUsable)
            } catch {
                logs.append("Couldn't reset the system proxy: \(error.localizedDescription)", level: .error)
            }
            markProxy(applied: false)
        }
        await stopTun()
        await stopCore()
        runningConfigText = nil
        runningTarget = nil
        tunPort = nil
        tunBindInterface = nil
        tunNetworkFingerprint = nil
        if killSwitchEngaged && !keepKillSwitch {
            do {
                try await KillSwitch.disable()
                killSwitchEngaged = false
                logs.append("Kill switch released.")
            } catch {
                logs.append("Couldn't release the kill switch: \(error.localizedDescription)", level: .error)
            }
        }
    }

    private func coreDidExit(code: Int32, requested: Bool) {
        guard !requested, status.isConnected else { return }
        logs.append("Xray stopped unexpectedly (exit code \(code)).", level: .error)
        traffic.stop()
        if store.settings.autoReconnect && restartAttempts < 3 {
            restartAttempts += 1
            let attempt = restartAttempts
            status = .connecting
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(attempt) * 2_000_000_000)
                await self?.recoverFromCrash()
            }
            return
        }
        if killSwitchEngaged {
            status = .failed("Xray stopped. The kill switch is blocking traffic until you reconnect or turn it off.")
            // Nothing can pass a dead core anyway; give the system its DNS back.
            Task { [weak self] in await self?.stopTun() }
        } else {
            Task { [weak self] in
                await self?.teardown(keepKillSwitch: false)
                self?.status = .failed("Xray stopped unexpectedly.")
            }
        }
    }

    private func recoverFromCrash() async {
        guard case .connecting = status, let target = runningTarget ?? store.selected else { return }
        do {
            try await startCore(target: target)
            try await applyProtection()
            status = .connected(since: Date())
            traffic.start(port: metricsPort)
            logs.append("Reconnected.")
        } catch {
            logs.append("Reconnect failed: \(error.localizedDescription)", level: .error)
            if killSwitchEngaged {
                await stopTun()
                status = .failed("Reconnect failed. The kill switch is blocking traffic.")
            } else {
                await teardown(keepKillSwitch: false)
                status = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - TUN mode

    /// Starts the TUN frontend, or restarts it when its settings changed.
    private func startTunIfNeeded() async throws {
        guard let port = tunPort, let name = tunInterface else {
            throw AppError("TUN mode isn't ready. Check your network connection and try again.")
        }
        let tun = store.settings.tun
        let level = store.settings.inbound.logLevel
        let signature = "\(name)|\(port)|\(tun.mtu)|\(level)"
        if tunRunning, signature == tunSignature, TunFrontend.isRunning(interface: name) { return }
        try await ensureTunReady()
        logs.append("Starting TUN mode on \(name)…")
        do {
            try await TunFrontend.start(socksPort: port, interface: name, mtu: tun.mtu, logLevel: level)
        } catch {
            tunRunning = false
            tunSignature = nil
            throw AppError("TUN mode couldn't start: \(error.localizedDescription)")
        }
        tunRunning = true
        tunSignature = signature
        lastServices = await SystemProxy.services()
        startTunMonitor()
        logs.append("TUN mode on: IPv4 traffic goes through \(name) and the system DNS points at \(TunFrontend.dnsAddress).")
    }

    /// Stops the TUN frontend and restores the system DNS (also after a crash of either side).
    private func stopTun() async {
        tunMonitorTask?.cancel()
        tunMonitorTask = nil
        let needed = tunRunning || TunFrontend.isRunning() || TunFrontend.dnsTakenOver
        let wasRunning = tunRunning
        tunRunning = false
        tunSignature = nil
        tunInterface = nil
        tunPreferredName = nil
        guard needed else { return }
        do {
            try await TunFrontend.stop()
            if wasRunning { logs.append("TUN mode off; system DNS restored.") }
        } catch {
            logs.append("Couldn't stop TUN mode cleanly: \(error.localizedDescription)", level: .error)
        }
    }

    /// The frontend runs as root, so it's watched by polling its pid and interface.
    private func startTunMonitor() {
        tunMonitorTask?.cancel()
        tunMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled, let self = self else { return }
                if self.tunRunning, !TunFrontend.isRunning(interface: self.tunInterface) {
                    await self.tunDidExit()
                    return
                }
            }
        }
    }

    private func tunDidExit() async {
        guard tunRunning else { return }
        tunRunning = false
        tunSignature = nil
        logs.append("The TUN interface stopped unexpectedly.", level: .error)
        for line in TunFrontend.logTail(6) { logs.append("[tun] " + line, level: .error) }
        guard status.isConnected else { return }
        if store.settings.autoReconnect, tunRestartAttempts < 3 {
            tunRestartAttempts += 1
            do {
                try await startTunIfNeeded()
                logs.append("TUN mode restarted.")
                return
            } catch {
                logs.append(error.localizedDescription, level: .error)
            }
        }
        if killSwitchEngaged {
            traffic.stop()
            await stopTun()
            status = .failed("TUN mode stopped. The kill switch is blocking traffic until you reconnect or turn it off.")
        } else {
            await teardown(keepKillSwitch: false)
            status = .failed("TUN mode stopped unexpectedly.")
        }
    }

    /// Wi-Fi ↔ Ethernet, another Wi-Fi network, wake from sleep: new services get the TUN's DNS,
    /// and Xray is restarted when the physical interface or the network's DNS changed.
    private func tunNetworkChanged(force: Bool) async {
        guard status.isConnected, tunRunning else { return }
        guard let fingerprint = currentNetworkFingerprint() else { return } // offline for now
        let services = await SystemProxy.services()
        if force || services != lastServices {
            lastServices = services
            do {
                try await TunFrontend.reapplyDNS()
            } catch {
                logs.append("Couldn't point new network services at the TUN's DNS: \(error.localizedDescription)", level: .warning)
            }
        }
        guard fingerprint != tunNetworkFingerprint, let target = runningTarget ?? store.selected else { return }
        let interface = fingerprint.split(separator: "|").first.map(String.init) ?? "?"
        logs.append("Network changed (now on \(interface)); restarting Xray for it.")
        await restart(target: target)
    }

    /// Restarts the core when something that affects the generated config changed.
    private func applyChangesIfNeeded() async {
        guard status.isConnected, let target = store.selected ?? runningTarget else { return }
        let builder = XrayConfigBuilder(store: store, assets: currentAssetIndex())
        let text: String
        do {
            // TUN mode was just switched on: the config needs its interface, DNS and port.
            if store.settings.tun.enabled, tunContext == nil { try prepareTunEnvironment() }
            text = try builder.buildMain(target: target, metricsPort: metricsPort, tun: tunContext).serialized()
        } catch {
            show(error.localizedDescription, error: true)
            return
        }
        let modeChanged = runningThroughHelper != store.settings.killSwitch.enabled
        if text == runningConfigText && !modeChanged && target == runningTarget {
            // Nothing for Xray changed; maybe the protection settings did.
            do { try await applyProtection() } catch { show(error.localizedDescription, error: true) }
            return
        }
        await restart(target: target)
    }

    private func restart(target: Target) async {
        status = .connecting
        traffic.stop()
        await stopCore()
        do {
            try await startCore(target: target)
            try await applyProtection()
            status = .connected(since: Date())
            traffic.start(port: metricsPort)
            logs.append("Applied changes — \(name(of: target)).")
        } catch {
            logs.append("Restart failed: \(error.localizedDescription)", level: .error)
            if killSwitchEngaged {
                await stopTun()
                status = .failed(error.localizedDescription)
            } else {
                await teardown(keepKillSwitch: false)
                status = .failed(error.localizedDescription)
            }
            show(error.localizedDescription, error: true)
        }
    }

    func restartIfConnected() {
        guard status.isConnected, let target = store.selected ?? runningTarget else { return }
        Task { await restart(target: target) }
    }

    // MARK: - Store changes

    private func storeDidChange() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
        if status.isConnected {
            applyTask?.cancel()
            applyTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard !Task.isCancelled else { return }
                await self?.applyChangesIfNeeded()
            }
        }
    }

    func saveNow() {
        do {
            try Persistence.save(store)
        } catch {
            logs.append("Couldn't save settings: \(error.localizedDescription)", level: .error)
        }
    }

    // MARK: - Selection & servers

    func select(_ target: Target) {
        guard store.selected != target else { return }
        store.selected = target
        if !status.isOn { logs.append("Selected \(name(of: target)).") }
    }

    func selectAndConnect(_ target: Target) {
        select(target)
        if !status.isOn { Task { await connect() } }
    }

    func addNodes(_ newNodes: [Node]) {
        guard !newNodes.isEmpty else { return }
        store.nodes.append(contentsOf: newNodes)
        if store.selected == nil, let first = newNodes.first { store.selected = .node(first.id) }
    }

    func saveNode(_ node: Node) {
        if let index = store.nodes.firstIndex(where: { $0.id == node.id }) {
            store.nodes[index] = node
        } else {
            addNodes([node])
        }
    }

    func duplicate(_ node: Node) {
        var copy = node
        copy.id = UUID()
        copy.name = node.displayName + " copy"
        copy.subscriptionID = nil
        copy.createdAt = Date()
        store.nodes.append(copy)
    }

    func deleteNodes(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        var updated = store
        updated.nodes.removeAll { ids.contains($0.id) }
        for index in updated.chains.indices {
            updated.chains[index].hops.removeAll { ids.contains($0) }
        }
        for index in updated.routing.rules.indices {
            if case .node(let id) = updated.routing.rules[index].outbound, ids.contains(id) {
                updated.routing.rules[index].outbound = .proxy
            }
        }
        if case .node(let id)? = updated.selected, ids.contains(id) {
            updated.selected = updated.nodes.first.map { Target.node($0.id) }
        }
        for id in ids { latencies[id] = nil }
        store = updated
    }

    func sortNodesByLatency(subscriptionID: UUID?) {
        var updated = store.nodes
        let group = updated.filter { $0.subscriptionID == subscriptionID }
        let sorted = group.sorted { a, b in
            let la = latencies[a.id]?.milliseconds ?? Int.max
            let lb = latencies[b.id]?.milliseconds ?? Int.max
            return la < lb
        }
        var iterator = sorted.makeIterator()
        for index in updated.indices where updated[index].subscriptionID == subscriptionID {
            if let next = iterator.next() { updated[index] = next }
        }
        store.nodes = updated
    }

    /// Imports whatever is on the clipboard: share links, base64, Xray JSON or a subscription URL.
    @discardableResult
    func importFromClipboard() -> String {
        guard let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            let message = "The clipboard is empty."
            show(message, error: true)
            return message
        }
        let message = importText(text)
        show(message, error: message.hasPrefix("No ") || message.hasPrefix("Couldn"))
        return message
    }

    func importText(_ text: String) -> String {
        let lower = text.lowercased()
        if (lower.hasPrefix("http://") || lower.hasPrefix("https://")), !text.contains("\n"), let url = URL(string: text) {
            var subscription = ProxySubscription()
            subscription.url = text
            subscription.name = url.host ?? "Subscription"
            store.subscriptions.append(subscription)
            Task { await refreshSubscription(subscription.id) }
            return "Added subscription \(subscription.name)."
        }
        if text.hasPrefix("{") || text.hasPrefix("[") {
            if let json = try? JSON.parse(text) {
                let imported = CustomConfig.nodes(fromJSON: json)
                if !imported.isEmpty {
                    addNodes(imported)
                    return "Imported \(imported.count) custom config\(imported.count == 1 ? "" : "s")."
                }
            }
            return "Couldn't find a proxy outbound in that JSON."
        }
        var linksText = text
        if !text.contains("://"), let decoded = Base64.decodeString(text), decoded.contains("://") {
            linksText = decoded
        }
        let parsed = ProxyLink.parseMany(linksText)
        for failure in parsed.failures { logs.append("Import skipped: \(failure)", level: .warning) }
        guard !parsed.nodes.isEmpty else {
            return parsed.failures.first.map { "Couldn't import: \($0)" } ?? "No share links found."
        }
        addNodes(parsed.nodes)
        var message = "Imported \(parsed.nodes.count) server\(parsed.nodes.count == 1 ? "" : "s")"
        if !parsed.failures.isEmpty { message += ", skipped \(parsed.failures.count) (see Logs)" }
        return message + "."
    }

    // MARK: - Chains

    func saveChain(_ chain: ProxyChain) {
        if let index = store.chains.firstIndex(where: { $0.id == chain.id }) {
            store.chains[index] = chain
        } else {
            store.chains.append(chain)
        }
    }

    func deleteChain(_ id: UUID) {
        var updated = store
        updated.chains.removeAll { $0.id == id }
        for index in updated.routing.rules.indices {
            if case .chain(let chainID) = updated.routing.rules[index].outbound, chainID == id {
                updated.routing.rules[index].outbound = .proxy
            }
        }
        if case .chain(let selected)? = updated.selected, selected == id {
            updated.selected = updated.nodes.first.map { Target.node($0.id) }
        }
        store = updated
    }

    // MARK: - Subscriptions

    func saveSubscription(_ subscription: ProxySubscription) {
        if let index = store.subscriptions.firstIndex(where: { $0.id == subscription.id }) {
            store.subscriptions[index] = subscription
        } else {
            store.subscriptions.append(subscription)
            Task { await refreshSubscription(subscription.id) }
        }
    }

    func deleteSubscription(_ id: UUID) {
        let ids = Set(store.nodes.filter { $0.subscriptionID == id }.map(\.id))
        store.subscriptions.removeAll { $0.id == id }
        deleteNodes(ids)
    }

    func refreshAllSubscriptions() async {
        for subscription in store.subscriptions where subscription.enabled {
            await refreshSubscription(subscription.id)
        }
    }

    func refreshSubscription(_ id: UUID) async {
        guard !refreshing.contains(id), let sub = subscription(id) else { return }
        guard let url = URL(string: sub.url.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "http" || url.scheme == "https" else {
            updateSubscriptionMeta(id) { $0.lastError = "Invalid URL" }
            return
        }
        refreshing.insert(id)
        defer { refreshing.remove(id) }

        let userAgent = sub.userAgent.trimmingCharacters(in: .whitespaces).isEmpty
            ? store.settings.subscriptionUserAgent : sub.userAgent
        let proxyPort: Int? = (status.isConnected && store.settings.updateSubscriptionsViaProxy)
            ? store.settings.inbound.httpPort : nil
        do {
            let response = try await SubscriptionFetcher.fetch(url: url, userAgent: userAgent, proxyPort: proxyPort)
            let decoded = SubscriptionDecoder.decode(response.data)
            for failure in decoded.failures.prefix(20) { logs.append("[\(sub.name)] skipped: \(failure)", level: .warning) }
            guard let latest = subscription(id) else { return } // deleted meanwhile
            let filtered = SubscriptionDecoder.filter(decoded.nodes, include: latest.includeFilter, exclude: latest.excludeFilter)
            if filtered.isEmpty {
                throw AppError(decoded.failures.first ?? "The subscription returned no servers.")
            }

            var updated = store
            let old = updated.nodes.filter { $0.subscriptionID == id }
            let merged = SubscriptionDecoder.reconcile(old: old, new: filtered, subscriptionID: id)
            let insertAt = updated.nodes.firstIndex { $0.subscriptionID == id } ?? updated.nodes.count
            updated.nodes.removeAll { $0.subscriptionID == id }
            updated.nodes.insert(contentsOf: merged, at: min(insertAt, updated.nodes.count))

            let remaining = Set(updated.nodes.map(\.id))
            for index in updated.chains.indices {
                updated.chains[index].hops.removeAll { !remaining.contains($0) }
            }
            if case .node(let selected)? = updated.selected, !remaining.contains(selected) {
                updated.selected = merged.first.map { Target.node($0.id) }
                logs.append("The selected server disappeared from \(latest.name); switched to \(merged.first?.displayName ?? "another server").", level: .warning)
            }
            if let index = updated.subscriptions.firstIndex(where: { $0.id == id }) {
                var meta = updated.subscriptions[index]
                meta.lastUpdated = Date()
                meta.lastError = nil
                if let usage = response.usage {
                    meta.uploadBytes = usage.upload
                    meta.downloadBytes = usage.download
                    meta.totalBytes = usage.total
                    meta.expiresAt = usage.expire
                }
                if let title = response.title, meta.name.isEmpty || meta.name == url.host {
                    meta.name = title
                }
                updated.subscriptions[index] = meta
            }
            store = updated
            logs.append("Updated \(latest.name): \(merged.count) servers (\(decoded.format)).")
        } catch {
            updateSubscriptionMeta(id) { $0.lastError = error.localizedDescription }
            logs.append("Updating \(sub.name) failed: \(error.localizedDescription)", level: .error)
        }
    }

    private func updateSubscriptionMeta(_ id: UUID, _ change: (inout ProxySubscription) -> Void) {
        guard let index = store.subscriptions.firstIndex(where: { $0.id == id }) else { return }
        change(&store.subscriptions[index])
    }

    private func startAutoUpdateLoop() {
        autoUpdateTask?.cancel()
        autoUpdateTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            while !Task.isCancelled {
                await self?.refreshDueSubscriptions()
                try? await Task.sleep(nanoseconds: 15 * 60 * 1_000_000_000)
            }
        }
    }

    private func refreshDueSubscriptions() async {
        let now = Date()
        for subscription in store.subscriptions where subscription.enabled && subscription.autoUpdateHours > 0 {
            let due = subscription.lastUpdated.map { now.timeIntervalSince($0) >= Double(subscription.autoUpdateHours) * 3600 } ?? true
            if due { await refreshSubscription(subscription.id) }
        }
    }

    // MARK: - Latency

    func testLatency(_ targets: [Target]) async {
        let pending = targets.filter { !testing.contains($0.id) }
        guard !pending.isEmpty else { return }
        guard let xray = CoreLocator.locate(customPath: store.settings.xrayPath) else {
            show("Xray core not found. Download it in Settings › Core.", error: true)
            return
        }
        for target in pending { testing.insert(target.id) }
        let logs = self.logs
        let results = await LatencyTester.realDelay(store: store, targets: pending, xrayPath: xray,
                                                    launchThroughHelper: killSwitchEngaged && helperState.isUsable,
                                                    tun: tunRunning ? tunContext : nil,
                                                    log: { message in logs.append(message, level: .warning) })
        for (id, result) in results { latencies[id] = result }
        for target in pending { testing.remove(target.id) }
    }

    func testAll() async {
        let targets = store.nodes.filter { $0.unsupportedReason == nil }.map { Target.node($0.id) }
            + store.chains.map { Target.chain($0.id) }
        await testLatency(targets)
    }

    func testGroup(_ subscriptionID: UUID?) async {
        await testLatency(nodes(inSubscription: subscriptionID).map { Target.node($0.id) })
    }

    /// Tests a group and switches to its fastest server.
    func selectFastest(in subscriptionID: UUID?) async {
        let group = nodes(inSubscription: subscriptionID)
        await testLatency(group.map { Target.node($0.id) })
        let best = group.compactMap { node in latencies[node.id]?.milliseconds.map { (node, $0) } }
            .min { $0.1 < $1.1 }
        if let best = best {
            select(.node(best.0.id))
            show("Fastest: \(best.0.displayName) (\(best.1) ms).", error: false)
        } else {
            show("None of these servers responded.", error: true)
        }
    }

    // MARK: - Certificate pinning

    func fetchCertificatePin(for node: Node) async throws -> String {
        let sni = node.tls.sni.isEmpty ? node.transport.host : node.tls.sni
        return try await CertFetcher.leafSHA256(host: node.address, port: node.port, serverName: sni)
    }

    // MARK: - Settings actions

    func setKillSwitch(_ enabled: Bool) async {
        if enabled {
            do {
                try await ensureHelperReady()
            } catch {
                show(error.localizedDescription, error: true)
                return
            }
        }
        store.settings.killSwitch.enabled = enabled
        if !status.isOn, !enabled, killSwitchEngaged {
            try? await KillSwitch.disable()
            killSwitchEngaged = false
            logs.append("Kill switch released.")
        }
    }

    /// System proxy, TUN or manual. Choosing TUN installs what it needs first (admin prompt).
    /// While connected, the change is applied by `applyChangesIfNeeded`.
    func setCaptureMode(_ mode: CaptureMode) async {
        guard mode != store.settings.captureMode else { return }
        if mode == .tun {
            do {
                try await ensureTunReady()
            } catch {
                show(error.localizedDescription, error: true)
                return
            }
        }
        store.settings.captureMode = mode
    }

    func setMode(_ mode: RoutingMode) {
        store.routing.mode = mode
    }

    /// The core to copy into the protected location when the helper is (re)installed: only
    /// needed for TUN mode, or to refresh a copy that's already there.
    private var coreForHelperInstall: String? {
        guard store.settings.tun.enabled || TunFrontend.protectedCoreInstalled else { return nil }
        return CoreLocator.locate(customPath: store.settings.xrayPath)
    }

    func ensureHelperReady() async throws {
        var state = await PrivilegedHelper.status()
        if state.isUsable {
            helperState = state
            return
        }
        logs.append("Installing the privileged helper…")
        try await PrivilegedHelper.install(core: coreForHelperInstall)
        state = await PrivilegedHelper.status()
        helperState = state
        guard state.isUsable else {
            throw AppError("The helper was installed but sudo doesn't accept it (\(state.title)).")
        }
        tunCoreVersion = await TunFrontend.protectedCoreVersion()
        logs.append("Helper installed.")
    }

    /// The helper plus the protected Xray copy TUN mode runs as root. Shows the admin prompt at most once.
    func ensureTunReady() async throws {
        var state = await PrivilegedHelper.status()
        if !state.isUsable {
            guard let core = CoreLocator.locate(customPath: store.settings.xrayPath) else {
                throw AppError("Xray core not found. Download it in Settings › Core first.")
            }
            logs.append("Installing the privileged helper and the protected Xray copy for TUN mode…")
            try await PrivilegedHelper.install(core: core)
            state = await PrivilegedHelper.status()
            helperState = state
            guard state.isUsable else {
                throw AppError("The helper was installed but sudo doesn't accept it (\(state.title)).")
            }
        } else {
            helperState = state
        }
        if !TunFrontend.protectedCoreInstalled {
            guard let core = CoreLocator.locate(customPath: store.settings.xrayPath) else {
                throw AppError("Xray core not found. Download it in Settings › Core first.")
            }
            logs.append("Installing the protected Xray copy for TUN mode…")
            try await PrivilegedHelper.installProtectedCore(from: core)
        }
        guard TunFrontend.protectedCoreInstalled else {
            throw AppError("The protected Xray copy for TUN mode is missing. Reinstall the helper.")
        }
        if tunCoreVersion == nil { tunCoreVersion = await TunFrontend.protectedCoreVersion() }
    }

    /// Copies the current Xray core to the protected location (admin prompt).
    func updateProtectedCore() async {
        guard let core = CoreLocator.locate(customPath: store.settings.xrayPath) else {
            show("Xray core not found. Download it in Settings › Core first.", error: true)
            return
        }
        do {
            let state = await PrivilegedHelper.status()
            if state.isUsable {
                try await PrivilegedHelper.installProtectedCore(from: core)
            } else {
                try await PrivilegedHelper.install(core: core)
                helperState = await PrivilegedHelper.status()
            }
            tunCoreVersion = await TunFrontend.protectedCoreVersion()
            if tunRunning {
                // Pick up the new copy right away.
                tunSignature = nil
                try await startTunIfNeeded()
            }
            show("TUN core updated (\(tunCoreVersion.map { "v" + $0 } ?? "unknown version")).", error: false)
        } catch {
            show(error.localizedDescription, error: true)
        }
    }

    func installHelper() async {
        do {
            try await PrivilegedHelper.install(core: coreForHelperInstall)
            helperState = await PrivilegedHelper.status()
            tunCoreVersion = await TunFrontend.protectedCoreVersion()
            show("Helper installed.", error: false)
        } catch {
            helperState = await PrivilegedHelper.status()
            show(error.localizedDescription, error: true)
        }
    }

    func uninstallHelper() async {
        // Everything that depends on the helper has to be undone while it still exists.
        if status.isOn, store.settings.killSwitch.enabled || store.settings.tun.enabled { await disconnect() }
        if store.settings.killSwitch.enabled { await setKillSwitch(false) }
        if store.settings.tun.enabled { store.settings.captureMode = .systemProxy }
        do {
            try await PrivilegedHelper.uninstall()
            killSwitchEngaged = false
            tunCoreVersion = nil
            show("Helper removed.", error: false)
        } catch {
            show(error.localizedDescription, error: true)
        }
        helperState = await PrivilegedHelper.status()
    }

    var launchAtLogin: Bool {
        SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            show("Couldn't change the login item: \(error.localizedDescription)", error: true)
        }
        objectWillChange.send()
    }

    func updateCore() async {
        guard activity == nil else { return }
        activity = "Downloading Xray core…"
        defer { activity = nil }
        let port: Int? = status.isConnected ? store.settings.inbound.httpPort : nil
        do {
            let logs = self.logs
            let tag = try await CoreUpdater.installLatest(includePrerelease: store.settings.includePrereleaseCores,
                                                          proxyPort: port,
                                                          log: { logs.append($0) })
            if !store.settings.xrayPath.isEmpty {
                store.settings.xrayPath = ""
            }
            await refreshCoreInfo()
            show("Xray \(tag) installed.", error: false)
            restartIfConnected()
        } catch {
            logs.append("Core update failed: \(error.localizedDescription)", level: .error)
            show(error.localizedDescription, error: true)
        }
    }

    func updateGeoFiles() async {
        guard activity == nil else { return }
        activity = "Updating geo files…"
        defer { activity = nil }
        let port: Int? = status.isConnected ? store.settings.inbound.httpPort : nil
        do {
            let logs = self.logs
            try await CoreUpdater.updateGeoFiles(source: store.settings.geoSource, proxyPort: port,
                                                 log: { logs.append($0) })
            assetIndex = nil
            show("Geo files updated.", error: false)
            restartIfConnected()
        } catch {
            logs.append("Geo update failed: \(error.localizedDescription)", level: .error)
            show(error.localizedDescription, error: true)
        }
    }

    /// The config Xray would get right now (for the "Show config" sheet).
    func previewConfig() -> String {
        guard let target = store.selected else { return "// Select a server first." }
        let builder = XrayConfigBuilder(store: store, assets: currentAssetIndex())
        var context = tunContext
        if context == nil, store.settings.tun.enabled {
            // Not connected: show what TUN mode would generate on the current network.
            let inbound = store.settings.inbound
            let port = tunPort ?? (max(inbound.socksPort, inbound.httpPort) % 65535 + 1)
            context = TunContext(inboundPort: port, bindInterface: NetworkInfo.primaryInterface() ?? "en0",
                                 bootstrapDNS: currentBootstrapDNS())
        }
        do {
            return try builder.buildMain(target: target, metricsPort: metricsPort ?? 0, tun: context).serialized()
        } catch {
            return "// \(error.localizedDescription)"
        }
    }

    // MARK: - Banners

    func show(_ message: String, error: Bool) {
        banner = Banner(message: message, isError: error)
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            self?.banner = nil
        }
    }

    // MARK: - System events

    private func observeSystem() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in self?.networkChanged() }
        }
        monitor.start(queue: DispatchQueue(label: "noxray.network-monitor"))
        pathMonitor = monitor

        NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in
                Task { @MainActor in self?.networkChanged(force: true) }
            }
            .store(in: &cancellables)
    }

    /// Re-applies the system proxy (or TUN mode's DNS and interface binding) when the network
    /// changes: new Wi-Fi, USB Ethernet, wake from sleep.
    private func networkChanged(force: Bool = false) {
        guard status.isConnected else { return }
        if tunRunning {
            networkTask?.cancel()
            networkTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard !Task.isCancelled else { return }
                await self?.tunNetworkChanged(force: force)
            }
            return
        }
        guard systemProxyApplied else { return }
        networkTask?.cancel()
        networkTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled, let self = self else { return }
            let services = await SystemProxy.services()
            guard force || services != self.lastServices else { return }
            do {
                try await self.applySystemProxy()
                self.logs.append("Network changed — system proxy re-applied.")
            } catch {
                self.logs.append("Couldn't re-apply the system proxy: \(error.localizedDescription)", level: .warning)
            }
        }
    }

    // MARK: - Quit

    func prepareForQuit() async {
        let ks = store.settings.killSwitch
        await teardown(keepKillSwitch: ks.enabled && ks.keepOnDisconnect)
        status = .disconnected
        saveNow()
    }
}
