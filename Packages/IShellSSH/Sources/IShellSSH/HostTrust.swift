import Crypto
import Foundation
import NIOSSH

/// What we know about a server's key.
public enum HostKeyVerdict: Equatable, Sendable {
    /// The same key as before.
    case trusted
    /// Never seen: the person must look at the fingerprint and decide.
    case firstUse
    /// A different key than the one pinned.
    case changed(expected: String)
}

/// Trust on first use: the pin is the SHA-256 fingerprint of the key, the way
/// `ssh-keygen -l` writes it. One pin per server (host and port).
public struct HostTrust: Sendable, Equatable {
    public var pinned: String?
    public init(pinned: String?) { self.pinned = pinned }

    public func verdict(for fingerprint: String) -> HostKeyVerdict {
        guard let pinned else { return .firstUse }
        return pinned == fingerprint ? .trusted : .changed(expected: pinned)
    }
}

/// Asked once, for a server never seen. Never asked when the key changed.
public protocol HostKeyApproval: Sendable {
    func approve(host: String, port: Int, algorithm: String, fingerprint: String) async -> Bool
}

/// For tests and tools: always the same answer.
public struct FixedApproval: HostKeyApproval {
    public let answer: Bool
    public init(_ answer: Bool) { self.answer = answer }
    public func approve(host: String, port: Int, algorithm: String, fingerprint: String) async -> Bool { answer }
}

public enum Fingerprint {
    /// `SHA256:` and the unpadded base64 of the digest of the key blob.
    public static func of(_ key: NIOSSHPublicKey) -> String {
        guard let blob = blob(of: key) else { return "?" }
        return of(blob: blob)
    }

    public static func of(blob: Data) -> String {
        "SHA256:" + Data(SHA256.hash(data: blob)).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }

    /// `ssh-ed25519`, `ecdsa-sha2-nistp256`, ...
    public static func algorithm(of key: NIOSSHPublicKey) -> String {
        String(openSSHPublicKey: key).split(separator: " ").first.map(String.init) ?? "?"
    }

    private static func blob(of key: NIOSSHPublicKey) -> Data? {
        let parts = String(openSSHPublicKey: key).split(separator: " ")
        guard parts.count >= 2 else { return nil }
        return Data(base64Encoded: String(parts[1]))
    }
}
