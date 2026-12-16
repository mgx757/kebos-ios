import CryptoKit
import Foundation
import IShellCore
import LocalAuthentication
import Security

/// A P-256 key inside the Secure Enclave. It never leaves the chip, and every
/// signature asks for Face ID. If the faces enrolled on the phone change, iOS
/// invalidates the key and the phone must be paired again (the threat model,
/// section 3c).
struct SecureEnclaveKey: DeviceKey, @unchecked Sendable {
    private let key: SecureEnclave.P256.Signing.PrivateKey

    /// A new key. Needs a passcode on the phone and enrolled biometrics.
    static func create() throws -> SecureEnclaveKey {
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
            [.privateKeyUsage, .biometryCurrentSet], &error)
        else {
            if let failure = error?.takeRetainedValue() { throw failure }
            throw ClientError.cannotSign
        }
        return SecureEnclaveKey(key: try SecureEnclave.P256.Signing.PrivateKey(accessControl: access))
    }

    /// From the blob `dataRepresentation` gave. It is useless on another phone.
    static func load(_ blob: Data) throws -> SecureEnclaveKey {
        SecureEnclaveKey(key: try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: blob))
    }

    private init(key: SecureEnclave.P256.Signing.PrivateKey) {
        self.key = key
    }

    var dataRepresentation: Data { key.dataRepresentation }
    var publicKey: Data { key.publicKey.x963Representation }

    func sign(_ message: Data) async throws -> Data {
        // Face ID is shown while this runs, so not on the caller's thread.
        try await Task.detached { [key] in
            try key.signature(for: message).rawRepresentation
        }.value
    }
}

/// Which kind of key a pairing used.
enum KeyKind: String, Codable {
    case secureEnclave
    /// The simulator has no Secure Enclave.
    case software
}

enum DeviceKeys {
    /// A new key for a new pairing, and the bytes to keep to find it again.
    static func create() throws -> (key: DeviceKey, kind: KeyKind, blob: Data) {
        #if targetEnvironment(simulator)
        let key = SoftwareKey()
        return (key, .software, key.rawRepresentation)
        #else
        let key = try SecureEnclaveKey.create()
        return (key, .secureEnclave, key.dataRepresentation)
        #endif
    }

    static func load(kind: KeyKind, blob: Data) throws -> DeviceKey {
        switch kind {
        case .secureEnclave: return try SecureEnclaveKey.load(blob)
        case .software: return try SoftwareKey(rawRepresentation: blob)
        }
    }
}
