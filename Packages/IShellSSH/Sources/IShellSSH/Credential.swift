import Crypto
import Foundation
import NIOSSH

/// What proves who we are to the server.
public enum SSHCredential: @unchecked Sendable {
    case password(String)
    /// A private key. A Secure Enclave key asks for Face ID when it signs.
    case key(NIOSSHPrivateKey)

    var offer: NIOSSHUserAuthenticationOffer.Offer {
        switch self {
        case let .password(password): .password(.init(password: password))
        case let .key(key): .privateKey(.init(privateKey: key))
        }
    }
}

extension SSHCredential {
    /// A P-256 key from its 32 raw bytes (the phone's simulator has no Secure Enclave).
    public static func p256(raw: Data) throws -> SSHCredential {
        .key(NIOSSHPrivateKey(p256Key: try P256.Signing.PrivateKey(rawRepresentation: raw)))
    }

    public static func ed25519(seed: Data) throws -> SSHCredential { .key(try SSHKeys.ed25519(seed: seed)) }

    /// The line for `authorized_keys`, when this is a key.
    public func publicLine(comment: String = "") -> String? {
        guard case let .key(key) = self else { return nil }
        return SSHKeys.publicLine(key, comment: comment)
    }
}

#if canImport(CryptoKit)
import CryptoKit

extension SSHCredential {
    /// A key inside the Secure Enclave: it never leaves the chip, and each login asks for Face ID.
    public static func secureEnclave(_ key: SecureEnclave.P256.Signing.PrivateKey) -> SSHCredential {
        .key(NIOSSHPrivateKey(secureEnclaveP256Key: key))
    }
}
#endif
