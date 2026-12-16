import Foundation

/// What the QR code on the PC holds (section "The pairing QR code").
public struct PairingInvite: Equatable, Sendable {
    public var host: String
    public var addresses: [String]
    public var port: UInt16
    /// The SHA-256 of the certificate the phone must see, 32 bytes.
    public var certSha256: Data
    public var token: String

    public enum Failure: Error, Equatable {
        case notAnInvite
        case unsupportedVersion
    }

    private struct Raw: Decodable {
        var v: UInt64
        var host: String
        var addresses: [String]
        var port: UInt16
        var certSha256: String
        var token: String
    }

    /// Reads the text of a scanned code. Anything else a camera might see is
    /// `notAnInvite`.
    public init(scanned text: String) throws {
        guard text.utf8.count <= 2048,
              let raw = try? JSONDecoder().decode(Raw.self, from: Data(text.utf8))
        else { throw Failure.notAnInvite }
        guard raw.v == Limits.version else { throw Failure.unsupportedVersion }
        guard let cert = Hex.decode(raw.certSha256), cert.count == 32,
              raw.certSha256 == raw.certSha256.lowercased(),
              (1024 ... 65535).contains(Int(raw.port)),
              Check.text(raw.host, 253), raw.addresses.count <= 16,
              (16 ... 64).contains(raw.token.utf8.count)
        else { throw Failure.notAnInvite }
        host = raw.host
        addresses = raw.addresses
        port = raw.port
        certSha256 = cert
        token = raw.token
    }
}
