import Foundation
import IShellCore
import Security

/// A PC this phone is paired with. Kept in the Keychain of this phone only.
struct PairedPC: Codable, Equatable, PairedRecord {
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

    /// The PC itself, by its certificate: pairing with it again replaces this record.
    var pcID: String { certSha256.map { String(format: "%02x", $0) }.joined() }
}

/// Every PC this phone is paired with, and the one in use.
enum PairedStore {
    private static let service = "com.mgx757.IShell.pairing"
    private static let account = "paired-pcs"
    /// Before 1.1.20 the phone held one PC, under this name.
    private static let legacyAccount = "paired-pc"
    /// A book this version can't read, kept instead of being written over.
    private static let unreadableAccount = "paired-pcs-unreadable"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func read(_ account: String) -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    static func load() -> PairedBook<PairedPC> {
        if let data = read(account) {
            if let book = try? JSONDecoder().decode(PairedBook<PairedPC>.self, from: data) { return book }
            try? write(data, to: unreadableAccount)
        }
        // The one PC of an earlier version becomes the first of the book.
        if let data = read(legacyAccount), let old = try? JSONDecoder().decode(PairedPC.self, from: data) {
            var book = PairedBook<PairedPC>()
            book.add(old)
            if (try? save(book)) != nil { SecItemDelete(query(legacyAccount) as CFDictionary) }
            return book
        }
        return PairedBook()
    }

    static func save(_ book: PairedBook<PairedPC>) throws {
        guard !book.isEmpty else { forget(); return }
        let data = try JSONEncoder().encode(book)
        try write(data, to: account)
    }

    /// Replaces the item in one step, so a failure leaves the old one in place.
    private static func write(_ data: Data, to account: String) throws {
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query(account) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(account).merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    static func forget() {
        SecItemDelete(query(account) as CFDictionary)
        SecItemDelete(query(legacyAccount) as CFDictionary)
        SecItemDelete(query(unreadableAccount) as CFDictionary)
    }
}
