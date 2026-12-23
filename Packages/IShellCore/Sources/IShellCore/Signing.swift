import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// The bytes a device signs. They are a fixed binary encoding, not the JSON,
/// so the order and spacing of fields can't change what was signed (section 5
/// of the specification).
public enum Transcript {
    private static let authPrefix = Data("KEBOS-V1-AUTH\0".utf8)
    private static let pairPrefix = Data("KEBOS-V1-PAIR\0".utf8)
    private static let actionPrefix = Data("KEBOS-V1-ACTION\0".utf8)

    public enum ActionCode: UInt8, Sendable {
        case projectStart = 1
        case projectStop = 2
        case projectRestart = 3
        case logsRead = 4
        case inputOpen = 5
        case sessionCreate = 6
        case approvalAllow = 7
        case approvalDeny = 8

        /// The `type` of the message it belongs to.
        public init?(type: String) {
            switch type {
            case "project.start": self = .projectStart
            case "project.stop": self = .projectStop
            case "project.restart": self = .projectRestart
            case "logs.read": self = .logsRead
            case "input.open": self = .inputOpen
            case "session.create": self = .sessionCreate
            case "approval.allow": self = .approvalAllow
            case "approval.deny": self = .approvalDeny
            default: return nil
            }
        }
    }

    /// The answer to a challenge. `device` is the 16 bytes of the device id.
    public static func auth(cert: Data, connection: Data, nonce: Data, device: Data) -> Data {
        authPrefix + cert + connection + nonce + device
    }

    /// The proof of the key while pairing.
    public static func pair(cert: Data, connection: Data, token: String, publicKey: Data) -> Data? {
        guard let token = field(token) else { return nil }
        return pairPrefix + cert + connection + token + publicKey
    }

    /// One action. `parameters` are the values the message names, in the order
    /// of the table in the specification.
    public static func action(
        device: Data, connection: Data, counter: UInt64, code: ActionCode, parameters: [String]
    ) -> Data? {
        var out = actionPrefix
        out.append(0x01)
        out += device + connection
        for shift in stride(from: 56, through: 0, by: -8) {
            out.append(UInt8(truncatingIfNeeded: counter >> UInt64(shift)))
        }
        out.append(code.rawValue)
        for parameter in parameters {
            guard let part = field(parameter) else { return nil }
            out += part
        }
        return out
    }

    /// A 2-byte big-endian length, then the UTF-8 bytes.
    private static func field(_ text: String) -> Data? {
        let bytes = Data(text.utf8)
        guard bytes.count <= 0xffff else { return nil }
        return Data([UInt8(bytes.count >> 8), UInt8(bytes.count & 0xff)]) + bytes
    }
}

public enum Signature {
    /// True when `signature` (64 bytes, `r` then `s`) is the key's signature of
    /// `message`. `publicKey` is a 65-byte uncompressed point.
    public static func verify(publicKey: Data, message: Data, signature: Data) -> Bool {
        guard signature.count == 64,
              let key = try? P256.Signing.PublicKey(x963Representation: publicKey),
              let value = try? P256.Signing.ECDSASignature(rawRepresentation: signature)
        else { return false }
        return key.isValidSignature(value, for: message)
    }
}
