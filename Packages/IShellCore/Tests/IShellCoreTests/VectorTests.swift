import Foundation
import XCTest
@testable import IShellCore

/// The golden vectors of docs/protocol/vectors in kebos-shell. The PC passes the
/// same files, so a change that breaks one side breaks both.
final class VectorTests: XCTestCase {
    private func load(_ name: String) throws -> [String: Any] {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Vectors"))
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        return try XCTUnwrap(object as? [String: Any])
    }

    /// The same JSON, whatever the order of the fields. (`NSDictionary.isEqual`
    /// calls two `true` values different on Linux, so it is not used.)
    private func sameJSON(_ a: Any, _ b: Any) -> Bool {
        switch (a, b) {
        case let (a as [String: Any], b as [String: Any]):
            return Set(a.keys) == Set(b.keys) && a.keys.allSatisfy { sameJSON(a[$0]!, b[$0]!) }
        case let (a as [Any], b as [Any]):
            return a.count == b.count && zip(a, b).allSatisfy { sameJSON($0, $1) }
        case let (a as NSNumber, b as NSNumber): return a == b
        case let (a as String, b as String): return a == b
        case (is NSNull, is NSNull): return true
        default: return false
        }
    }

    private func bytes(_ hex: Any?, file: StaticString = #filePath, line: UInt = #line) throws -> Data {
        try XCTUnwrap(Hex.decode(try XCTUnwrap(hex as? String)), file: file, line: line)
    }

    func testEveryValidFrameIsReadAndWrittenBack() throws {
        let file = try load("frames")
        let valid = try XCTUnwrap(file["valid"] as? [[String: Any]])
        XCTAssertEqual(valid.count, 39)
        for vector in valid {
            let name = vector["name"] as? String ?? "?"
            let frame = try bytes(vector["frameHex"])
            let decoded = try XCTUnwrap(
                try Frame.decode(frame, limit: Limits.maxFrame), name)
            XCTAssertEqual(decoded.consumed, frame.count, name)
            guard case let .message(envelope) = Wire.parse(decoded.payload, strict: true) else {
                return XCTFail("\(name) was not read as a message")
            }
            // What we write says the same as the vector, field for field.
            let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(envelope))
            let expected = try XCTUnwrap(vector["message"])
            XCTAssertTrue(sameJSON(written, expected), "\(name) is written differently")
            // And our own frame is read back as the same message.
            let again = try XCTUnwrap(
                try Frame.decode(Wire.frame(envelope), limit: Limits.maxFrame), name)
            XCTAssertEqual(Wire.parse(again.payload, strict: true), .message(envelope), name)
        }
    }

    func testEveryRefusedFrameGetsItsOutcome() throws {
        let file = try load("frames")
        let refused = try XCTUnwrap(file["refused"] as? [[String: Any]])
        XCTAssertEqual(refused.count, 33)
        for vector in refused {
            let name = vector["name"] as? String ?? "?"
            let outcome = vector["outcome"] as? String ?? "?"
            let limit = try XCTUnwrap(vector["limit"] as? Int)
            let frame = try bytes(vector["frameHex"])
            switch outcome {
            case "size":
                XCTAssertThrowsError(try Frame.decode(frame, limit: limit), name) {
                    XCTAssertEqual($0 as? FrameError, .size, name)
                }
            case "incomplete":
                XCTAssertNil(try Frame.decode(frame, limit: limit), name)
            default:
                let decoded = try XCTUnwrap(try Frame.decode(frame, limit: limit), name)
                let parsed = Wire.parse(decoded.payload, strict: true)
                switch (outcome, parsed) {
                case ("invalid", .invalid): break
                case ("unknownType", .unknownType): break
                case ("unsupportedVersion", .unsupportedVersion): break
                default: XCTFail("\(name): wanted \(outcome), got \(parsed)")
                }
            }
        }
    }

    func testTheSignedBytesAndSignaturesMatch() throws {
        let file = try load("signing")
        let key = try bytes(file["publicKeyHex"])
        let deviceId = try XCTUnwrap(file["deviceId"] as? String)
        let device = try bytes(deviceId)
        let cert = try bytes(file["certSha256Hex"])
        let connection = try bytes(file["connectionHex"])
        let nonce = try bytes(file["nonceHex"])
        let token = try XCTUnwrap(file["token"] as? String)
        let vectors = try XCTUnwrap(file["vectors"] as? [[String: Any]])
        XCTAssertEqual(vectors.count, 11)
        for vector in vectors {
            let name = vector["name"] as? String ?? "?"
            let expected = try bytes(vector["bytesHex"])
            let built: Data?
            switch vector["kind"] as? String {
            case "auth":
                built = Transcript.auth(cert: cert, connection: connection, nonce: nonce, device: device)
            case "pair":
                built = Transcript.pair(cert: cert, connection: connection, token: token, publicKey: key)
            case "action":
                let type = try XCTUnwrap(vector["action"] as? String)
                let code = try XCTUnwrap(Transcript.ActionCode(type: type), name)
                let counter = try XCTUnwrap((vector["counter"] as? NSNumber)?.uint64Value)
                let parameters = try XCTUnwrap(vector["parameters"] as? [String])
                built = Transcript.action(
                    device: device, connection: connection, counter: counter,
                    code: code, parameters: parameters)
            default:
                built = nil
            }
            XCTAssertEqual(built, expected, "\(name): different bytes")
            XCTAssertTrue(
                Signature.verify(
                    publicKey: key, message: expected, signature: try bytes(vector["signatureHex"])),
                "\(name): the signature does not verify")
        }
    }

    func testChangedBytesAndBrokenSignaturesDoNotVerify() throws {
        let file = try load("signing")
        let key = try bytes(file["publicKeyHex"])
        let invalid = try XCTUnwrap(file["invalid"] as? [[String: Any]])
        XCTAssertEqual(invalid.count, 8)
        for vector in invalid {
            XCTAssertFalse(
                Signature.verify(
                    publicKey: key, message: try bytes(vector["bytesHex"]),
                    signature: try bytes(vector["signatureHex"])),
                vector["name"] as? String ?? "?")
        }
    }
}
