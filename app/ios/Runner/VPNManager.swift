import Flutter
import NetworkExtension
import UIKit

/// Flutter controls the VPN profile. The packet tunnel runs independently of Runner.
final class VPNManager: NSObject, FlutterStreamHandler {
  private enum Transition { case idle, starting, restarting, stopping }
  private var transition = Transition.idle
  private var sawConnecting = false
  private var preparing = false
  private var prepareCancelled = false
  private var manager: NETunnelProviderManager?
  private let bundleID = Bundle.main.bundleIdentifier!
  private let methods: FlutterMethodChannel
  private let events: FlutterEventChannel
  private var sink: FlutterEventSink?
  private var observers: [NSObjectProtocol] = []

  init(registrar: FlutterPluginRegistrar) {
    methods = FlutterMethodChannel(name: "noxray/vpn", binaryMessenger: registrar.messenger())
    events = FlutterEventChannel(name: "noxray/vpn/events", binaryMessenger: registrar.messenger())
    super.init()
    events.setStreamHandler(self)
    methods.setMethodCallHandler { [weak self] call, result in
      Task { @MainActor in await self?.handle(call, result: result) }
    }
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: .NEVPNStatusDidChange, object: nil, queue: .main) {
      [weak self] note in
      guard let self, let connection = note.object as? NEVPNConnection,
            connection === self.manager?.connection else { return }
      self.statusChanged(connection)
    })
    observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                        object: nil, queue: .main) { [weak self] _ in
      guard let self, let connection = self.manager?.connection else { return }
      self.statusChanged(connection, foreground: true)
    })
  }

  deinit {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  @MainActor
  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) async {
    #if targetEnvironment(simulator)
    switch call.method {
    case "status": result("disconnected")
    case "stop": result(nil)
    case "prepare", "start":
      result(FlutterError(code: "simulator", message: "VPN requires a physical iPhone or iPad.", details: nil))
    default: result(FlutterMethodNotImplemented)
    }
    #else
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "prepare":
      await prepare(assets: args?["assets"] as? String, result: result)
    case "status":
      if manager == nil {
        do {
          let profile = try await loadProfile()
          if manager == nil { manager = profile }
        } catch {
          return result(FlutterError(code: "vpn_status", message: "Could not read the NoXray VPN profile.", details: nil))
        }
      }
      result(state)
    case "start":
      defer { result(nil) } // Dart waits for a connected or failed event.
      guard let connection = manager?.connection, let config = args?["config"] as? String,
            let group = groupURL else { return fail("Prepare the NoXray VPN first.") }
      do {
        // Never put credentials in the system VPN profile.
        try VPNManager.writeProtected(Data(config.utf8), to: group.appendingPathComponent("config.json"))
      } catch {
        return fail("Could not save the protected VPN configuration.")
      }
      if connection.status == .disconnected {
        start(connection)
      } else if connection.status == .invalid {
        fail("The NoXray VPN profile is unavailable.")
      } else {
        // A settings change needs a new provider. Wait for the old one to release its ports.
        transition = .restarting
        if connection.status != .disconnecting { connection.stopVPNTunnel() }
      }
    case "stop":
      if preparing { prepareCancelled = true }
      if let connection = manager?.connection {
        // A start request can still be in flight before the first status notification.
        let pending = transition == .starting || connection.status != .disconnected
        transition = pending ? .stopping : .idle
        connection.stopVPNTunnel()
      }
      result(nil)
    default: result(FlutterMethodNotImplemented)
    }
    #endif
  }

  @MainActor
  private func prepare(assets: String?, result: @escaping FlutterResult) async {
    guard !preparing else {
      return result(FlutterError(code: "vpn_busy", message: "VPN setup is still in progress.", details: nil))
    }
    guard let assets, let group = groupURL else {
      return result(FlutterError(code: "app_group",
        message: "Check the App Group signing for NoXray and its VPN extension.", details: nil))
    }
    preparing = true
    prepareCancelled = false
    defer { preparing = false }
    do {
      try await Task.detached { try VPNManager.prepareGeoFiles(in: assets, group: group) }.value
    } catch {
      return result(FlutterError(code: "assets",
        message: "Could not install the VPN routing files.", details: nil))
    }
    do {
      let profile = try await loadProfile() ?? NETunnelProviderManager()
      // Dart can cancel while copying files or loading preferences. Avoid a late consent prompt.
      guard !prepareCancelled else { return result(false) }
      if profile.protocolConfiguration == nil || !profile.isEnabled {
        let tunnel = NETunnelProviderProtocol()
        tunnel.providerBundleIdentifier = bundleID + ".PacketTunnel"
        tunnel.serverAddress = "NoXray"
        profile.protocolConfiguration = tunnel
        profile.localizedDescription = "NoXray"
        profile.isEnabled = true
        try await profile.saveToPreferences()
        try await profile.loadFromPreferences()
      }
      manager = profile
      result(!prepareCancelled)
    } catch {
      result(FlutterError(code: "vpn_permission",
        message: "Allow NoXray to add VPN configurations. If no prompt appears, check VPN signing and device restrictions.",
        details: nil))
    }
  }

  private var groupURL: URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group." + bundleID)
  }

  private static func writeProtected(_ data: Data, to file: URL) throws {
    var url = file
    try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    do {
      try url.setResourceValues(values)
    } catch {
      try? FileManager.default.removeItem(at: url)
      throw error
    }
  }

  // Dart calls prepare before each start. Seed missing files for its rule index, then
  // mirror the current files (including downloads) where the extension can read them.
  private static func prepareGeoFiles(in path: String, group: URL) throws {
    guard let plugins = Bundle.main.builtInPlugInsURL else { throw CocoaError(.fileNoSuchFile) }
    let core = plugins.appendingPathComponent("PacketTunnel.appex/core")
    let directory = URL(fileURLWithPath: path, isDirectory: true)
    let shared = group.appendingPathComponent("core", isDirectory: true)
    let files = FileManager.default
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    try files.createDirectory(at: shared, withIntermediateDirectories: true)
    for name in ["geoip.dat", "geosite.dat"] {
      let local = directory.appendingPathComponent(name)
      let target = shared.appendingPathComponent(name)
      if !files.fileExists(atPath: local.path) {
        try files.copyItem(at: core.appendingPathComponent(name), to: local)
      }
      if !files.contentsEqual(atPath: local.path, andPath: target.path) {
        try writeProtected(Data(contentsOf: local, options: .mappedIfSafe), to: target)
      }
    }
  }

  @MainActor
  private func loadProfile() async throws -> NETunnelProviderManager? {
    try await NETunnelProviderManager.loadAllFromPreferences().first {
      ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == bundleID + ".PacketTunnel"
    }
  }

  private func start(_ connection: NEVPNConnection) {
    transition = .starting
    sawConnecting = false
    do {
      try connection.startVPNTunnel()
    } catch {
      fail("iOS could not start the NoXray VPN.")
    }
  }

  private func fail(_ message: String) {
    transition = .idle
    sink?(["state": "failed", "message": message])
  }

  private var state: String {
    if transition == .starting || transition == .restarting { return "connecting" }
    switch manager?.connection.status {
    case .connected: return "connected"
    case .connecting, .reasserting: return "connecting"
    default: return "disconnected"
    }
  }

  private func statusChanged(_ connection: NEVPNConnection, foreground: Bool = false) {
    let status = connection.status
    // Refresh may recover a missed connection, but a snapshot cannot confirm that
    // the previous tunnel has stopped or that a pending start failed.
    if foreground && transition != .idle {
      guard status == .connected && transition != .restarting else { return }
    }
    switch status {
    case .invalid, .disconnected:
      if status == .disconnected {
        if transition == .restarting { return start(connection) }
        // iOS can still report the previous disconnect after startVPNTunnel returns.
        // Dart times out a request that never makes progress.
        if transition == .starting && !sawConnecting { return }
      }
      if transition == .starting || transition == .restarting {
        return fail("The VPN extension stopped before connecting. Check the server and routing settings.")
      }
      transition = .idle
    case .connecting, .connected, .reasserting:
      if transition == .stopping || transition == .restarting {
        return connection.stopVPNTunnel()
      }
      if status == .connected {
        transition = .idle
      } else if transition == .starting {
        sawConnecting = true
      }
    case .disconnecting: return
    @unknown default: return
    }
    sink?(["state": state])
  }
}
