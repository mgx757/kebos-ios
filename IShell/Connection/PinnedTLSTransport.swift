import CryptoKit
import Foundation
import IShellCore
import Network
import Security

/// TCP with TLS 1.3 to OLUZA Shell. The PC's certificate is self-signed, so the
/// system's trust is not asked: the connection is accepted only when the
/// SHA-256 of the certificate's DER is the one in the pairing code.
final class PinnedTLSTransport: Transport, @unchecked Sendable {
    /// How long one address gets. A paired PC has several (its name, its network, a VPN),
    /// and one that swallows packets would otherwise hold up the next for over a minute.
    private static let connectTimeout: TimeInterval = 5

    private let connection: NWConnection
    private let queue: DispatchQueue

    init?(host: String, port: UInt16, pin: Data) {
        guard let port = NWEndpoint.Port(rawValue: port) else { return nil }
        let queue = DispatchQueue(label: "ishell.transport")
        self.queue = queue
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_verify_block(
            tls.securityProtocolOptions,
            { _, secTrust, complete in
                let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
                guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
                      let leaf = chain.first
                else { return complete(false) }
                let der = SecCertificateCopyData(leaf) as Data
                complete(Data(SHA256.hash(data: der)) == pin)
            },
            queue)
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters)
    }

    /// Connects. Throws when the PC can't be reached in time, the local network is
    /// not allowed, or the certificate is not the pinned one.
    func start() async throws {
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            try await connect()
        } onCancel: {
            connection.cancel()
        }
    }

    private func connect() async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            var finished = false  // only touched on `queue`
            connection.stateUpdateHandler = { state in
                guard !finished else { return }
                switch state {
                case .ready:
                    finished = true
                    done.resume()
                case let .failed(error), let .waiting(error):
                    finished = true
                    done.resume(throwing: error)
                    self.connection.cancel()
                case .cancelled:
                    finished = true
                    done.resume(throwing: ClientError.closed)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + Self.connectTimeout) {
                guard !finished else { return }
                finished = true
                done.resume(throwing: ClientError.closed)
                self.connection.cancel()
            }
        }
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            })
        }
    }

    /// Also ends, and ends the connection, when the task that waits here is cancelled:
    /// the app left the screen or moved to another PC.
    func receive() async throws -> Data {
        try await withTaskCancellationHandler {
            try await nextBytes()
        } onCancel: {
            connection.cancel()
        }
    }

    private func nextBytes() async throws -> Data {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Data, Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, _, error in
                if let error {
                    done.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    done.resume(returning: data)
                } else {
                    done.resume(throwing: ClientError.closed)
                }
            }
        }
    }

    func close() {
        connection.cancel()
    }
}
