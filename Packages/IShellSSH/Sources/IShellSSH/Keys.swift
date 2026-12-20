import Crypto
import Foundation
import NIOSSH

/// Why a key file could not be used.
public enum KeyError: Error, Equatable, Sendable {
    case notAnOpenSSHKey
    /// Protected by a passphrase. Not supported yet: remove it with `ssh-keygen -p`, or make a new key on the phone.
    case encrypted
    /// RSA, DSA and others. Only Ed25519 and ECDSA P-256 are supported.
    case unsupported(String)
    case damaged
}

public enum SSHKeys {
    /// A new Ed25519 key: its 32-byte seed (what to keep) and the line to put in `authorized_keys`.
    public static func generateEd25519(comment: String = "") -> (seed: Data, publicLine: String) {
        let key = Curve25519.Signing.PrivateKey()
        return (key.rawRepresentation, publicLine(NIOSSHPrivateKey(ed25519Key: key), comment: comment))
    }

    public static func ed25519(seed: Data) throws -> NIOSSHPrivateKey {
        NIOSSHPrivateKey(ed25519Key: try Curve25519.Signing.PrivateKey(rawRepresentation: seed))
    }

    /// The line for `authorized_keys`: `ssh-ed25519 AAAA… comment`.
    public static func publicLine(_ key: NIOSSHPrivateKey, comment: String = "") -> String {
        let line = String(openSSHPublicKey: key.publicKey)
        return comment.isEmpty ? line : line + " " + comment
    }

    /// A key read from a file: what it is, its 32 secret bytes (to keep), and the key itself.
    public struct Imported: Sendable {
        public enum Kind: String, Sendable { case ed25519, p256 }
        public let kind: Kind
        public let secret: Data
        public let key: NIOSSHPrivateKey
        public var credential: SSHCredential { .key(key) }
        public func publicLine(comment: String = "") -> String { SSHKeys.publicLine(key, comment: comment) }
    }

    /// An unencrypted `-----BEGIN OPENSSH PRIVATE KEY-----` file (what `ssh-keygen` writes by default).
    public static func parse(openSSH text: String) throws -> NIOSSHPrivateKey {
        try importOpenSSH(text).key
    }

    public static func importOpenSSH(_ text: String) throws -> Imported {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.first == "-----BEGIN OPENSSH PRIVATE KEY-----",
              lines.last == "-----END OPENSSH PRIVATE KEY-----",
              let body = Data(base64Encoded: lines.dropFirst().dropLast().joined())
        else { throw KeyError.notAnOpenSSHKey }
        var reader = Reader(body)
        guard reader.take(15) == Data("openssh-key-v1\0".utf8) else { throw KeyError.notAnOpenSSHKey }
        guard let cipher = reader.string(), let kdf = reader.string(), reader.string() != nil,
              let count = reader.uint32(), count == 1, reader.string() != nil, let blob = reader.string()
        else { throw KeyError.damaged }
        guard cipher == Data("none".utf8), kdf == Data("none".utf8) else { throw KeyError.encrypted }
        var inner = Reader(blob)
        guard let first = inner.uint32(), let second = inner.uint32(), first == second,
              let typeData = inner.string()
        else { throw KeyError.damaged }
        let type = String(decoding: typeData, as: UTF8.self)
        switch type {
        case "ssh-ed25519":
            guard inner.string() != nil, let secret = inner.string(), secret.count == 64 else { throw KeyError.damaged }
            let seed = Data(secret.prefix(32))
            return Imported(kind: .ed25519, secret: seed, key: try ed25519(seed: seed))
        case "ecdsa-sha2-nistp256":
            guard inner.string() != nil, inner.string() != nil, var scalar = inner.string() else { throw KeyError.damaged }
            // An mpint: a leading zero byte may pad it, and it may be shorter than 32.
            while scalar.first == 0 && scalar.count > 32 { scalar.removeFirst() }
            if scalar.count < 32 { scalar = Data(repeating: 0, count: 32 - scalar.count) + scalar }
            guard scalar.count == 32, let key = try? P256.Signing.PrivateKey(rawRepresentation: scalar) else { throw KeyError.damaged }
            return Imported(kind: .p256, secret: scalar, key: NIOSSHPrivateKey(p256Key: key))
        default:
            throw KeyError.unsupported(type)
        }
    }

    /// Length-prefixed reading, the way SSH writes strings.
    private struct Reader {
        private var data: Data
        init(_ data: Data) { self.data = data }
        mutating func take(_ count: Int) -> Data? {
            guard data.count >= count else { return nil }
            defer { data = data.dropFirst(count) }
            return Data(data.prefix(count))
        }
        mutating func uint32() -> UInt32? {
            guard let bytes = take(4) else { return nil }
            return bytes.reduce(0) { $0 << 8 | UInt32($1) }
        }
        mutating func string() -> Data? {
            guard let length = uint32(), length <= 1 << 20 else { return nil }
            return take(Int(length))
        }
    }
}
