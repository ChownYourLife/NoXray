import Foundation

// Xray's Darwin TUN expects one datagram per IP packet, prefixed by a
// four-byte address family. The provider owns the public NEPacketTunnelFlow.
final class PacketBridge {
  private let descriptor: Int32
  private let source: DispatchSourceRead
  private var buffer = [UInt8](repeating: 0, count: 65539)

  // All operations, including shutdown, run on the provider's serial queue.
  init(queue: DispatchQueue, startCore: (Int32) throws -> Void) throws {
    var pair: [Int32] = [-1, -1]
    #if os(Linux)
    let datagram = Int32(SOCK_DGRAM.rawValue)
    #else
    let datagram = SOCK_DGRAM
    #endif
    guard socketpair(AF_UNIX, datagram, 0, &pair) == 0 else { throw BridgeError.socket }
    defer { close(pair[1]) }
    let fd = pair[0]
    do {
      guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw BridgeError.socket }
      // Allow bursts of packets without blocking stopTunnel behind a full socket.
      var size: Int32 = 256 * 1024
      for socket in pair {
        _ = setsockopt(socket, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout.size(ofValue: size)))
      }
      try startCore(pair[1])
    } catch {
      close(fd)
      throw error
    }
    descriptor = fd
    source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
    source.setCancelHandler { close(fd) }
    source.activate()
  }

  enum BridgeError: Error { case socket }

  func stop() { source.cancel() }

  func sendPackets(_ packets: [Data]) throws {
    for packet in packets {
      guard let first = packet.first, let family = Self.family(first) else { continue }
      var frame = Data([0, 0, 0, UInt8(family)])
      frame.append(packet)
      let count = frame.withUnsafeBytes { send(descriptor, $0.baseAddress, $0.count, 0) }
      // Drop on temporary backpressure, as a real network interface can.
      if count < 0 && (errno == EWOULDBLOCK || errno == ENOBUFS || errno == EINTR) { continue }
      guard count == frame.count else { throw BridgeError.socket }
    }
  }

  func receivePackets(
    write: @escaping ([Data], [NSNumber]) -> Bool,
    failure: @escaping () -> Void
  ) {
    source.setEventHandler { [weak self] in
      guard let self, !self.source.isCancelled else { return }
      var packets = [Data]()
      var families = [NSNumber]()
      // Bound the batch so a busy flow cannot starve outgoing packets or shutdown.
      for _ in 0..<32 {
        let n = recv(self.descriptor, &self.buffer, self.buffer.count, 0)
        if n < 0 {
          if errno == EWOULDBLOCK || errno == EINTR { break }
          return failure()
        }
        // Xray writes only byte 3 of the prefix in pooled buffers.
        guard n > 4, let family = Self.family(self.buffer[4]),
              self.buffer[3] == UInt8(family) else { continue }
        packets.append(Data(self.buffer[4..<n]))
        families.append(NSNumber(value: family))
      }
      if !packets.isEmpty && !write(packets, families) { failure() }
    }
  }

  private static func family(_ firstByte: UInt8) -> Int32? {
    switch firstByte >> 4 {
    case 4: return AF_INET
    case 6: return AF_INET6
    default: return nil
    }
  }
}
