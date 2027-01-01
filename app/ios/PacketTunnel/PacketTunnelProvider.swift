import NetworkExtension

final class PacketTunnelProvider: NEPacketTunnelProvider {
  private enum TunnelError: Error { case unavailable, configuration, startup, stopped, packetFlow }
  private let queue = DispatchQueue(label: "NoXray.PacketTunnel")
  private var bridge: PacketBridge?
  private var pendingStart: ((Error?) -> Void)?

  override func startTunnel(
    options: [String: NSObject]?,
    completionHandler: @escaping (Error?) -> Void
  ) {
    #if targetEnvironment(simulator)
    completionHandler(TunnelError.unavailable)
    #else
    queue.async {
      guard self.bridge == nil else { return completionHandler(TunnelError.startup) }
      do {
        let bridge = try PacketBridge(queue: self.queue, startCore: self.startCore)
        self.bridge = bridge
        self.pendingStart = completionHandler
        self.setTunnelNetworkSettings(Self.settings()) { error in
          self.queue.async {
            // A stop or a new connection can race the settings callback.
            guard self.bridge === bridge else { return }
            if let error { return self.shutdown(error) }
            bridge.receivePackets(
              write: { [weak self] packets, protocols in
                self?.packetFlow.writePackets(packets, withProtocols: protocols) ?? false
              },
              failure: { [weak self] in self?.flowFailed() }
            )
            self.readPackets(bridge)
            self.pendingStart = nil
            completionHandler(nil)
          }
        }
      } catch {
        completionHandler(error)
      }
    }
    #endif
  }

  #if !targetEnvironment(simulator)
  private func startCore(_ fd: Int32) throws {
    guard let id = Bundle.main.object(forInfoDictionaryKey: "NoXrayAppGroup") as? String,
          let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id),
          let json = try? String(contentsOf: group.appendingPathComponent("config.json"), encoding: .utf8)
    else { throw TunnelError.configuration }
    let assets = group.appendingPathComponent("core").path
    guard NXStart(json, assets, fd) == 0 else { throw TunnelError.startup }
  }
  #endif

  private static func settings() -> NEPacketTunnelNetworkSettings {
    let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
    let ipv4 = NEIPv4Settings(addresses: ["198.18.0.1"], subnetMasks: ["255.255.255.252"])
    ipv4.includedRoutes = [.default()]
    settings.ipv4Settings = ipv4
    let ipv6 = NEIPv6Settings(addresses: ["fd00:198:18::1"], networkPrefixLengths: [126])
    ipv6.includedRoutes = [.default()]
    settings.ipv6Settings = ipv6
    let dns = NEDNSSettings(servers: ["198.18.0.2"])
    dns.matchDomains = [""]
    settings.dnsSettings = dns
    settings.mtu = 1500
    return settings
  }

  private func readPackets(_ current: PacketBridge) {
    packetFlow.readPackets { [weak self] packets, _ in
      guard let self else { return }
      self.queue.async {
        guard self.bridge === current else { return }
        do {
          try current.sendPackets(packets)
          self.readPackets(current)
        } catch {
          self.flowFailed()
        }
      }
    }
  }

  private func flowFailed() {
    shutdown(TunnelError.packetFlow)
    cancelTunnelWithError(TunnelError.packetFlow)
  }

  override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
    queue.async {
      self.shutdown(TunnelError.stopped)
      completionHandler()
    }
  }

  private func shutdown(_ error: Error) {
    guard let bridge else { return }
    self.bridge = nil
    bridge.stop()
    #if !targetEnvironment(simulator)
    NXStop()
    #endif
    pendingStart?(error)
    pendingStart = nil
  }
}
