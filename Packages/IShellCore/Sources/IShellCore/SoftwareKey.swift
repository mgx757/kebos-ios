import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// A key held in memory. The app uses it where the Secure Enclave doesn't
/// exist (the simulator), and the tests use it for every key.
public struct SoftwareKey: DeviceKey {
    public let rawRepresentation: Data

    public init() {
        rawRepresentation = P256.Signing.PrivateKey().rawRepresentation
    }

    /// From the bytes `rawRepresentation` gave earlier.
    public init(rawRepresentation: Data) throws {
        _ = try P256.Signing.PrivateKey(rawRepresentation: rawRepresentation)
        self.rawRepresentation = rawRepresentation
    }

    public var publicKey: Data {
        guard let key = try? P256.Signing.PrivateKey(rawRepresentation: rawRepresentation) else {
            return Data()
        }
        return key.publicKey.x963Representation
    }

    public func sign(_ message: Data) async throws -> Data {
        let key = try P256.Signing.PrivateKey(rawRepresentation: rawRepresentation)
        return try key.signature(for: message).rawRepresentation
    }
}
