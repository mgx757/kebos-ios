import Foundation

/// Why a connection did not happen. The library itself only says "End of file"
/// for most of these, so each is worked out from what our own checks saw.
public enum SSHFailure: Error, Equatable, Sendable {
    /// The server's key is not the one we pinned. A hard stop: never "continue anyway".
    case hostKeyChanged(expected: String, got: String)
    /// The person looked at a new server's key and said no.
    case hostKeyRejected
    /// The server did not accept the password or key.
    case loginRefused
    /// The server offers no host key algorithm or cipher this client speaks
    /// (RSA-only servers, ChaCha20-only servers).
    case noCommonAlgorithm
    /// The key could not be used (Face ID cancelled, key gone).
    case keyUnavailable(String)
    /// Nothing answered, or the network failed.
    case unreachable(String)
    /// The connection ended while it was in use.
    case closed(String?)
}

extension SSHFailure: CustomStringConvertible {
    public var description: String {
        switch self {
        case let .hostKeyChanged(expected, got): "host key changed: pinned \(expected), got \(got)"
        case .hostKeyRejected: "host key rejected"
        case .loginRefused: "login refused"
        case .noCommonAlgorithm: "no common algorithm"
        case let .keyUnavailable(why): "key unavailable: \(why)"
        case let .unreachable(why): "unreachable: \(why)"
        case let .closed(why): "closed" + (why.map { ": \($0)" } ?? "")
        }
    }
}
