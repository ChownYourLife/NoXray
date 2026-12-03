import Foundation
import Network
import CryptoKit
import Security

/// Fetches a server's TLS leaf certificate and returns its SHA-256 (hex), for `pinnedPeerCertSha256`.
/// This replaces the removed `allowInsecure`: the certificate is accepted only if it matches the pin.
enum CertFetcher {
    static func leafSHA256(host: String, port: Int, serverName: String, timeout: TimeInterval = 8) async throws -> String {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { throw AppError("Invalid port.") }
        let captured = CaptureBox()
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        let name = serverName.isEmpty ? host : serverName
        sec_protocol_options_set_tls_server_name(options, name)
        sec_protocol_options_set_verify_block(options, { _, trust, complete in
            let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
            if let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate], let leaf = chain.first {
                let data = SecCertificateCopyData(leaf) as Data
                captured.set(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
            }
            complete(true) // we only want to look at it
        }, DispatchQueue.global(qos: .userInitiated))

        let parameters = NWParameters(tls: tls)
        parameters.preferNoProxies = true
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: parameters)
        let gate = OnceGate()
        return try await withCheckedThrowingContinuation { continuation in
            let finish: (Result<String, Error>) -> Void = { result in
                guard gate.pass() else { return }
                connection.cancel()
                continuation.resume(with: result)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let hash = captured.value {
                        finish(.success(hash))
                    } else {
                        finish(.failure(AppError("The server didn't present a certificate.")))
                    }
                case .failed(let error), .waiting(let error):
                    finish(.failure(AppError("Couldn't reach \(host):\(port) — \(error.localizedDescription)")))
                default:
                    break
                }
            }
            connection.start(queue: DispatchQueue.global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                finish(.failure(AppError("Timed out talking to \(host):\(port).")))
            }
        }
    }
}

private final class CaptureBox {
    private let lock = NSLock()
    private var stored: String?
    func set(_ value: String) { lock.lock(); stored = value; lock.unlock() }
    var value: String? { lock.lock(); defer { lock.unlock() }; return stored }
}
