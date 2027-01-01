import Foundation

// Standalone so CI can test the actual socket transport without VPN entitlements.
@main
enum PacketBridgeTests {
  static func main() throws {
    let queue = DispatchQueue(label: "PacketBridgeTests")
    for _ in 0..<2 {
      let received = DispatchSemaphore(value: 0)
      var peer: Int32 = -1
      let bridge = try PacketBridge(queue: queue) { fd in
        peer = dup(fd)
        precondition(peer >= 0)
      }
      defer {
        queue.sync { bridge.stop() }
        close(peer)
      }
      var ipv4 = Data(repeating: 0, count: 1500)
      ipv4[0] = 0x45
      var ipv6 = Data(repeating: 0, count: 40)
      ipv6[0] = 0x60
      let packets = [ipv4, ipv6]
      let families = [AF_INET, AF_INET6]
      var count = 0
      try queue.sync {
        bridge.receivePackets(write: { batch, protocols in
          for (packet, family) in zip(batch, protocols) {
            precondition(packet == packets[count] && family.int32Value == families[count])
            count += 1
            received.signal()
          }
          return true
        }, failure: { fatalError("Bridge failed") })
        try bridge.sendPackets([Data(), Data([0xff])] + packets)
      }
      // Reject truncated frames and mismatched address families.
      var bad = [UInt8](arrayLiteral: 0, 0, 0, UInt8(AF_INET), 0x60)
      precondition(send(peer, &bad, 3, 0) == 3)
      precondition(send(peer, &bad, 5, 0) == 5)
      for (packet, family) in zip(packets, families) {
        var frame = [UInt8](repeating: 0, count: 1504)
        let n = recv(peer, &frame, frame.count, Int32(MSG_DONTWAIT))
        precondition(n == packet.count + 4)
        precondition(frame.prefix(4).elementsEqual([0, 0, 0, UInt8(family)]))
        precondition(Data(frame[4..<n]) == packet)
        frame[0] = 0xff // Xray only sets the low byte in reused buffers.
        precondition(send(peer, &frame, n, 0) == n)
        precondition(received.wait(timeout: .now() + 3) == .success)
      }
      queue.sync { precondition(count == packets.count) }
    }
    print("Packet bridge passed IPv4, IPv6, malformed frame and restart checks")
  }
}
