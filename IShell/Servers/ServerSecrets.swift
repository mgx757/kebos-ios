import CryptoKit
import Foundation
import IShellSSH
import LocalAuthentication
import Security

/// Secrets of servers, in the Keychain of this phone only. Nothing here goes to
/// iCloud or to another phone, and passwords and imported keys need Face ID to read.
enum ServerSecrets {
    enum Failure: Error, Equatable {
        case keychain(OSStatus)
        /// No passcode, or no Face ID enrolled: iOS will not keep a protected secret.
        case unprotected
        case missing
        case cancelled
    }

    private static let service = "com.mgx757.IShell.servers"

    /// `biometry: true` makes every read ask for Face ID. The simulator has none, so it is skipped there.
    static func save(_ data: Data, for id: UUID, biometry: Bool) throws {
        delete(for: id)
        var error: Unmanaged<CFError>?
        var attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
            kSecValueData as String: data,
        ]
        #if targetEnvironment(simulator)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #else
        if biometry {
            guard let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, &error)
            else { throw Failure.unprotected }
            attributes[kSecAttrAccessControl as String] = access
        } else {
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        }
        #endif
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecParam || status == errSecNotAvailable { throw Failure.unprotected }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
    }

    /// Asks for Face ID when the secret is protected. Call it off the main thread.
    static func load(for id: UUID, reason: String) throws -> Data {
        let context = LAContext()
        context.localizedReason = reason
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
            kSecReturnData as String: true,
            kSecUseAuthenticationContext as String: context,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { throw Failure.missing }
            return data
        case errSecItemNotFound: throw Failure.missing
        case errSecUserCanceled, errSecAuthFailed: throw Failure.cancelled
        default: throw Failure.keychain(status)
        }
    }

    static func delete(for id: UUID) {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
        ] as CFDictionary)
    }
}

/// Making, importing and loading the keys of servers.
enum ServerKeys {
    enum Failure: Error, Equatable {
        case encrypted, unsupported(String), notAKey
    }

    struct Made {
        let auth: Server.Auth
        let publicKey: String
    }

    /// A new key for a server: in the Secure Enclave on a phone, in the Keychain on the simulator.
    static func make(for id: UUID, comment: String) throws -> Made {
        #if targetEnvironment(simulator)
        let key = P256.Signing.PrivateKey()
        try ServerSecrets.save(key.rawRepresentation, for: id, biometry: false)
        let line = try SSHCredential.p256(raw: key.rawRepresentation).publicLine(comment: comment) ?? ""
        return Made(auth: .software, publicKey: line)
        #else
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
            [.privateKeyUsage, .biometryCurrentSet], &error)
        else { throw ServerSecrets.Failure.unprotected }
        let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access)
        // The blob is useless anywhere but in this chip, so it needs no Face ID of its own.
        try ServerSecrets.save(key.dataRepresentation, for: id, biometry: false)
        return Made(auth: .secureEnclave, publicKey: SSHCredential.secureEnclave(key).publicLine(comment: comment) ?? "")
        #endif
    }

    /// A key pasted from a file made by `ssh-keygen`.
    static func importKey(_ text: String, for id: UUID, comment: String) throws -> Made {
        let imported: SSHKeys.Imported
        do { imported = try SSHKeys.importOpenSSH(text) } catch let error as KeyError {
            switch error {
            case .encrypted: throw Failure.encrypted
            case let .unsupported(type): throw Failure.unsupported(type)
            case .notAnOpenSSHKey, .damaged: throw Failure.notAKey
            }
        }
        try ServerSecrets.save(imported.secret, for: id, biometry: true)
        return Made(auth: imported.kind == .ed25519 ? .ed25519 : .software, publicKey: imported.publicLine(comment: comment))
    }

    static func savePassword(_ password: String, for id: UUID) throws {
        try ServerSecrets.save(Data(password.utf8), for: id, biometry: true)
    }

    /// The credential to log in with. May show Face ID; call it off the main thread.
    static func credential(for server: Server) throws -> SSHCredential {
        let reason = String(format: String(localized: "servers.faceIDReason"), server.name)
        let secret = try ServerSecrets.load(for: server.id, reason: reason)
        switch server.auth {
        case .secureEnclave:
            #if targetEnvironment(simulator)
            throw ServerSecrets.Failure.missing
            #else
            return .secureEnclave(try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: secret))
            #endif
        case .software: return try SSHCredential.p256(raw: secret)
        case .ed25519: return try SSHCredential.ed25519(seed: secret)
        case .password: return .password(String(decoding: secret, as: UTF8.self))
        }
    }
}
