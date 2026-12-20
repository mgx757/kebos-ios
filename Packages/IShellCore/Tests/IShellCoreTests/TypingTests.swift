import Foundation
import XCTest
@testable import IShellCore

final class InputBufferTests: XCTestCase {
    func testKeysTypedTogetherGoOutAsOneMessage() {
        var buffer = InputBuffer()
        for key in ["l", "s", "\r"] { buffer.append(Data(key.utf8)) }
        XCTAssertEqual(buffer.drain(), [Data("ls\r".utf8)])
        XCTAssertTrue(buffer.isEmpty)
        XCTAssertEqual(buffer.drain(), [])
    }

    func testALongPasteIsCutIntoPiecesInOrder() {
        var buffer = InputBuffer()
        let text = Data((0 ..< 150_000).map { UInt8(97 + $0 % 26) })
        buffer.append(text)
        let pieces = buffer.drain()
        XCTAssertEqual(pieces.map(\.count), [65_536, 65_536, 18_928])
        XCTAssertEqual(pieces.reduce(Data(), +), text)
    }

    func testAPieceNeverEndsInsideACharacter() {
        // "é" is two bytes, an emoji four. Cut at 5 bytes: never mid-character.
        var buffer = InputBuffer()
        let text = "aéé😀b😀"
        buffer.append(Data(text.utf8))
        let pieces = buffer.drain(limit: 5)
        XCTAssertEqual(pieces.reduce(Data(), +), Data(text.utf8))
        for piece in pieces {
            XCTAssertLessThanOrEqual(piece.count, 5)
            XCTAssertNotNil(String(data: piece, encoding: .utf8), "\(piece as NSData)")
        }
    }

    func testEveryCutOfMixedTextStaysValidUTF8() {
        let text = String(repeating: "x😀é日", count: 400)
        for limit in 4 ... 40 {
            var buffer = InputBuffer()
            buffer.append(Data(text.utf8))
            let pieces = buffer.drain(limit: limit)
            XCTAssertEqual(String(decoding: pieces.reduce(Data(), +), as: UTF8.self), text)
            XCTAssertTrue(pieces.allSatisfy { $0.count <= limit && String(data: $0, encoding: .utf8) != nil }, "limit \(limit)")
        }
    }
}

final class TypingWindowsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000)

    func testAWindowOpensAndRunsOut() {
        var windows = TypingWindows()
        XCTAssertNil(windows.state(of: "s1", now: now))
        windows.begin("s1")
        XCTAssertEqual(windows.state(of: "s1", now: now), .opening)
        windows.granted(InputWindow(sessionId: "s1", seconds: 300), now: now)
        XCTAssertTrue(windows.isOpen("s1", now: now.addingTimeInterval(299)))
        XCTAssertFalse(windows.isOpen("s1", now: now.addingTimeInterval(300)))
        XCTAssertNil(windows.state(of: "s1", now: now.addingTimeInterval(301)))
    }

    func testAWindowForASessionNobodyAskedForIsIgnored() {
        var windows = TypingWindows()
        windows.granted(InputWindow(sessionId: "s9", seconds: 300), now: now)
        XCTAssertNil(windows.state(of: "s9", now: now))
    }

    func testAnErrorForTheOpenRequestIsMatchedToItsSession() {
        var windows = TypingWindows()
        windows.begin("s1")
        windows.begin("s2")
        windows.sent(open: "s1", id: 7)
        windows.sent(open: "s2", id: 8)
        XCTAssertTrue(windows.failed(id: 8, code: .authFailed))
        XCTAssertEqual(windows.state(of: "s2", now: now), .refused(.authFailed))
        XCTAssertEqual(windows.state(of: "s1", now: now), .opening)
        XCTAssertFalse(windows.failed(id: 99, code: .io), "an error for another message")
    }

    func testClosingAndTheEndOfAConnectionForgetWindows() {
        var windows = TypingWindows()
        windows.begin("s1")
        windows.begin("s2")
        windows.granted(InputWindow(sessionId: "s1", seconds: 300), now: now)
        windows.close("s1")
        XCTAssertNil(windows.state(of: "s1", now: now))
        windows.closeAll()
        XCTAssertNil(windows.state(of: "s2", now: now))
    }
}

final class OpenInputTests: XCTestCase {
    private func signedIn() async throws -> (Client, FakeHost, SoftwareKey) {
        let key = SoftwareKey()
        let (phone, pc) = PipeEnd.pair()
        let host = FakeHost(end: pc, mode: .typing, knownKey: key.publicKey)
        Task { await host.run() }
        let client = Client(transport: phone, appVersion: "1.0.0")
        let tiers = try await client.signIn(deviceId: host.deviceId, certSha256: host.cert, key: key)
        XCTAssertEqual(tiers, [.read, .terminal, .terminalWrite])
        _ = try await client.receive()  // the snapshot
        return (client, host, key)
    }

    func testASignedOpenIsAcceptedAndTheCounterRises() async throws {
        let (client, host, key) = try await signedIn()
        let first = try await client.openInput(session: "s1", key: key)
        let answer = try await client.receive()
        XCTAssertEqual(answer.id, first)
        XCTAssertEqual(answer.body, .inputWindow(InputWindow(sessionId: "s1", seconds: 300)))
        let second = try await client.openInput(session: "s2", key: key)
        XCTAssertGreaterThan(second, first)
        _ = try await client.receive()
        XCTAssertEqual(host.opened, ["s1", "s2"])
        XCTAssertEqual(host.lastCounter, 2)
    }

    func testAnotherKeyIsRefusedByThePC() async throws {
        let (client, host, _) = try await signedIn()
        let id = try await client.openInput(session: "s1", key: SoftwareKey())
        let answer = try await client.receive()
        XCTAssertEqual(answer.id, id)
        guard case let .error(error) = answer.body else { return XCTFail("\(answer)") }
        XCTAssertEqual(error.code, .authFailed)
        XCTAssertTrue(host.opened.isEmpty)
    }

    func testACancelledFaceIDStillSpendsTheCounter() async throws {
        struct Cancelled: DeviceKey {
            let publicKey = Data(repeating: 4, count: 65)
            func sign(_ message: Data) async throws -> Data { throw CancellationError() }
        }
        let (client, host, key) = try await signedIn()
        do {
            _ = try await client.openInput(session: "s1", key: Cancelled())
            XCTFail("should throw")
        } catch is CancellationError {}
        // The next signature uses a higher number than the one that was spent.
        _ = try await client.openInput(session: "s1", key: key)
        _ = try await client.receive()
        XCTAssertEqual(host.lastCounter, 2)
    }

    func testBeforeSigningInThereIsNothingToSign() async throws {
        let (phone, _) = PipeEnd.pair()
        let client = Client(transport: phone, appVersion: "1.0.0")
        do {
            _ = try await client.openInput(session: "s1", key: SoftwareKey())
            XCTFail("should throw")
        } catch ClientError.cannotSign {}
    }
}

final class CreateSessionTests: XCTestCase {
    private func signedIn() async throws -> (Client, FakeHost, SoftwareKey) {
        let key = SoftwareKey()
        let (phone, pc) = PipeEnd.pair()
        let host = FakeHost(end: pc, mode: .creating, knownKey: key.publicKey)
        Task { await host.run() }
        let client = Client(transport: phone, appVersion: "1.0.0")
        let tiers = try await client.signIn(deviceId: host.deviceId, certSha256: host.cert, key: key)
        XCTAssertTrue(tiers.contains(.terminalCreate))
        _ = try await client.receive()  // the snapshot
        return (client, host, key)
    }

    func testASignedCreateIsAnsweredWithTheNewSession() async throws {
        let (client, host, key) = try await signedIn()
        let id = try await client.createSession(key: key)
        let answer = try await client.receive()
        XCTAssertEqual(answer.id, id)
        XCTAssertEqual(answer.body, .sessionCreated(SessionCreated(sessionId: "new1")))
        XCTAssertEqual(host.created, 1)
        XCTAssertEqual(host.lastCounter, 1)
    }

    func testTheCounterIsSharedWithTyping() async throws {
        let (client, host, key) = try await signedIn()
        _ = try await client.createSession(key: key)
        _ = try await client.receive()
        _ = try await client.openInput(session: "new1", key: key)
        _ = try await client.receive()
        XCTAssertEqual(host.lastCounter, 2)
        XCTAssertEqual(host.opened, ["new1"])
    }

    func testAnotherKeyIsRefusedByThePC() async throws {
        let (client, host, _) = try await signedIn()
        _ = try await client.createSession(key: SoftwareKey())
        guard case let .error(error) = try await client.receive().body else { return XCTFail() }
        XCTAssertEqual(error.code, .authFailed)
        XCTAssertEqual(host.created, 0)
    }
}
