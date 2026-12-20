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
