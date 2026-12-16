import Foundation
import XCTest
@testable import IShellCore

final class CoreTests: XCTestCase {
    func testFramesArriveInPieces() throws {
        let one = try Wire.frame(Envelope(id: 1, body: .ping))
        let two = try Wire.frame(Envelope(id: 2, body: .pong))
        var buffer = FrameBuffer(limit: Limits.maxFrame)
        let all = one + two
        var seen: [Envelope] = []
        for byte in all {
            buffer.append(Data([byte]))
            while let payload = try buffer.next() {
                if case let .message(envelope) = Wire.parse(payload) { seen.append(envelope) }
            }
        }
        XCTAssertEqual(seen.map(\.id), [1, 2])
    }

    func testTheLimitBeforeSignInIsFourKiB() throws {
        var buffer = FrameBuffer()
        buffer.append(Data([0x01, 0x10, 0x00, 0x00]))  // 4097
        XCTAssertThrowsError(try buffer.next())
    }

    func testThePhoneIgnoresAFieldItDoesNotKnowButTheStrictReaderRefusesIt() {
        let text = #"{"v":1,"id":0,"type":"pairPending","code":"123456","later":true}"#
        let payload = Data(text.utf8)
        XCTAssertEqual(
            Wire.parse(payload),
            .message(Envelope(id: 0, body: .pairPending(PairPending(code: "123456")))))
        XCTAssertEqual(Wire.parse(payload, strict: true), .invalid)
    }

    func testAnEventWithNoProjectIsWrittenAsNull() throws {
        let envelope = Envelope(id: 0, body: .event(EventBody(event: .alert(projectId: nil, message: "x"))))
        let text = String(decoding: try JSONEncoder().encode(envelope), as: UTF8.self)
        XCTAssertTrue(text.contains(#""projectId":null"#), text)
    }

    func testHexRoundTrip() {
        XCTAssertEqual(Hex.decode("00ff10"), Data([0, 255, 16]))
        XCTAssertNil(Hex.decode("0"))
        XCTAssertNil(Hex.decode("zz"))
        XCTAssertEqual(Hex.encode(Data([0, 255, 16])), "00ff10")
    }

    private let invite =
        #"{"v":1,"host":"PC","addresses":["192.168.1.20"],"port":47821,"certSha256":"cf775f015bd8558181de48e0aa2d35a0051fb95b8bf26c3ce49b1324ac2773c7","token":"AbCdEfGhIjKlMnOp-_12"}"#

    func testTheScannedInviteIsRead() throws {
        let parsed = try PairingInvite(scanned: invite)
        XCTAssertEqual(parsed.host, "PC")
        XCTAssertEqual(parsed.port, 47821)
        XCTAssertEqual(parsed.certSha256.count, 32)
        XCTAssertEqual(parsed.token, "AbCdEfGhIjKlMnOp-_12")
    }

    func testOtherCodesAreNotInvites() {
        XCTAssertThrowsError(try PairingInvite(scanned: "https://example.com"))
        XCTAssertThrowsError(try PairingInvite(scanned: invite.replacingOccurrences(of: "47821", with: "80")))
        XCTAssertThrowsError(try PairingInvite(scanned: invite.replacingOccurrences(of: "cf77", with: "CF77")))
        XCTAssertThrowsError(try PairingInvite(scanned: invite.replacingOccurrences(of: "\"v\":1", with: "\"v\":2"))) {
            XCTAssertEqual($0 as? PairingInvite.Failure, .unsupportedVersion)
        }
    }

    func testAnActionCounterIsBigEndianAndNeedsAShortParameter() throws {
        let bytes = try XCTUnwrap(
            Transcript.action(
                device: Data(repeating: 0, count: 16), connection: Data(repeating: 0, count: 16),
                counter: 0x0102, code: .projectStop, parameters: ["a"]))
        let tail = Array(bytes.suffix(8 + 1 + 3))
        XCTAssertEqual(tail, [0, 0, 0, 0, 0, 0, 1, 2, 2, 0, 1, 0x61].suffix(12).map { $0 })
        XCTAssertNil(
            Transcript.action(
                device: Data(), connection: Data(), counter: 1, code: .projectStart,
                parameters: [String(repeating: "x", count: 70000)]))
    }
}
