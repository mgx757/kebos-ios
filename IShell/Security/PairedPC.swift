import Foundation
import IShellCore
import Security

/// The PC this phone is paired with, kept in the Keychain of this phone only.
/// There is one: pairing again replaces it.
struct PairedPC: Codable, Equatable {
    var deviceId: String
    var name: String
    var host: String
    var addresses: [String]
    var port: UInt16
    /// SHA-256 of the PC's certificate.
    var certSha256: Data
    var keyKind: KeyKind
    /// What `DeviceKeys.load` needs: the Secure Enclave blob, or the software key.
    var keyBlob: Data
}

enum PairedStore {
    private static let service = "com.mgx757.IShell.pairing"
    private static let account = "paired-pc"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func load() -> PairedPC? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data
        else { return nil }
        return try? JSONDecoder().decode(PairedPC.self, from: data)
    }

    static func save(_ paired: PairedPC) throws {
        let data = try JSONEncoder().encode(paired)
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    static func forget() {
        SecItemDelete(query as CFDictionary)
    }
}
