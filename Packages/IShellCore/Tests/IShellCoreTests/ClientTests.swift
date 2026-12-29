import Foundation
import XCTest
@testable import IShellCore

final class ClientTests: XCTestCase {
    private func invite(_ host: FakeHost) throws -> PairingInvite {
        try PairingInvite(
            scanned: """
            {"v":1,"host":"PC","addresses":["10.0.0.2"],"port":47821,\
            "certSha256":"\(Hex.encode(host.cert))","token":"\(host.token)"}
            """)
    }

    private func connect(_ mode: FakeHost.Mode = .normal, known: Data? = nil) -> (Client, FakeHost, Task<Void, Never>) {
        let (phone, pc) = PipeEnd.pair()
        let host = FakeHost(end: pc, mode: mode, knownKey: known)
        let task = Task { await host.run() }
        return (Client(transport: phone, appVersion: "1.0.0"), host, task)
    }

    /// A key whose owner cancels Face ID.
    private struct CancelledKey: DeviceKey {
        struct Cancelled: Error {}
        var publicKey: Data { Data(count: 65) }
        func sign(_ message: Data) async throws -> Data { throw Cancelled() }
    }

    func testACancelledFaceIDIsNotTakenForALostConnection() async throws {
        let (client, host, _) = connect()
        do {
            _ = try await client.signIn(deviceId: host.deviceId, certSha256: host.cert, key: CancelledKey())
            XCTFail("signed in")
        } catch { XCTAssertEqual(error as? ClientError, .signingFailed) }
    }

    func testPairingThenSigningIn() async throws {
        let key = SoftwareKey()
        let (first, host, _) = connect()
        let codes = CodeBox()
        let id = try await first.pair(
            invite: try invite(host), deviceName: "Saleh's iPhone", key: key,
            onCode: { codes.add($0) })
        XCTAssertEqual(id, host.deviceId)
        XCTAssertEqual(codes.all, ["123456"])

        // The phone connects again and signs in with the id it was given.
        let (second, again, _) = connect(known: host.knownKey)
        let tiers = try await second.signIn(deviceId: id, certSha256: again.cert, key: key)
        XCTAssertEqual(tiers, [.read])
        XCTAssertTrue(again.sawSignIn)
        guard case let .snapshot(snapshot) = try await second.receive().body else {
            return XCTFail("no snapshot")
        }
        XCTAssertEqual(snapshot.projects.first?.name, "Web API")
        XCTAssertEqual(snapshot.ports.first?.port, 3000)
    }

    /// The PC's Phone settings have five switches; a limit of four once kept a phone
    /// that had them all on from connecting.
    func testAPhoneWithEveryTierSignsIn() async throws {
        let all: [Tier] = [.read, .actions, .terminal, .terminalWrite, .terminalCreate]
        let key = SoftwareKey()
        let (client, host, _) = connect(.holding(all), known: key.publicKey)
        let tiers = try await client.signIn(deviceId: host.deviceId, certSha256: host.cert, key: key)
        XCTAssertEqual(tiers, all)
    }

    func testReadyMayListUpToEightTiers() throws {
        for (count, accepted) in [(5, true), (8, true), (9, false)] {
            let ready = Ready(deviceId: "00112233445566778899aabbccddeeff", tiers: Array(repeating: .read, count: count))
            let envelope = Envelope(id: 0, body: .ready(ready))
            let parsed = Wire.parse(try JSONEncoder().encode(envelope))
            XCTAssertEqual(parsed, accepted ? .message(envelope) : .invalid, "\(count) tiers")
        }
    }

    func testThePCRefusesAPairing() async throws {
        let (client, host, _) = connect(.refusePairing)
        do {
            _ = try await client.pair(
                invite: try invite(host), deviceName: "x", key: SoftwareKey(), onCode: { _ in })
            XCTFail("pairing should have been refused")
        } catch {
            XCTAssertEqual(
                error as? ClientError, .refused(.permissionDenied, "The pairing was not allowed."))
        }
    }

    func testAnotherKeyDoesNotSignIn() async throws {
        let known = SoftwareKey()
        let (client, host, _) = connect(known: known.publicKey)
        do {
            _ = try await client.signIn(deviceId: host.deviceId, certSha256: host.cert, key: SoftwareKey())
            XCTFail("should not sign in")
        } catch {
            XCTAssertEqual(
                error as? ClientError, .refused(.authFailed, "The sign-in was not accepted."))
        }
    }

    func testAnotherCertificateInTheCodeDoesNotSignIn() async throws {
        // The signature covers the certificate the phone believes it is talking to.
        let key = SoftwareKey()
        let (client, host, _) = connect(known: key.publicKey)
        do {
            _ = try await client.signIn(
                deviceId: host.deviceId, certSha256: Data(repeating: 1, count: 32), key: key)
            XCTFail("should not sign in")
        } catch {
            XCTAssertEqual(error as? ClientError, .refused(.authFailed, "The sign-in was not accepted."))
        }
    }

    func testAPCThatDoesNotSpeakVersionOne() async throws {
        let (client, host, _) = connect(.speakVersion(2))
        do {
            _ = try await client.signIn(deviceId: host.deviceId, certSha256: host.cert, key: SoftwareKey())
            XCTFail("should not go on")
        } catch {
            XCTAssertEqual(error as? ClientError, .unsupportedProtocol)
        }
    }

    func testAFrameOverFourKiBBeforeSignInEndsTheConnection() async throws {
        let (client, host, _) = connect(.oversizeBeforeSignIn)
        do {
            _ = try await client.signIn(deviceId: host.deviceId, certSha256: host.cert, key: SoftwareKey())
            XCTFail("should not go on")
        } catch {
            XCTAssertEqual(error as? ClientError, .badMessage)
        }
    }

    func testAnEndedConnectionIsReported() async throws {
        let (phone, pc) = PipeEnd.pair()
        pc.close()
        let client = Client(transport: phone, appVersion: "1.0.0")
        do {
            _ = try await client.receive()
            XCTFail("should have ended")
        } catch {
            XCTAssertEqual(error as? ClientError, .closed)
        }
    }

    func testAPingIsAnsweredAndNotReturned() async throws {
        let (phone, pc) = PipeEnd.pair()
        let client = Client(transport: phone, appVersion: "1.0.0")
        try await pc.send(Wire.frame(Envelope(id: 9, body: .ping)))
        try await pc.send(Wire.frame(Envelope(id: 10, body: .pong)))
        let message = try await client.receive()
        XCTAssertEqual(message.id, 10)
        var reply = FrameBuffer(limit: Limits.maxFrame)
        reply.append(try await pc.receive())
        let payload = try XCTUnwrap(try reply.next())
        XCTAssertEqual(Wire.parse(payload), .message(Envelope(id: 9, body: .pong)))
    }

    func testSoftwareKeysSurviveBeingSaved() async throws {
        let key = SoftwareKey()
        let again = try SoftwareKey(rawRepresentation: key.rawRepresentation)
        XCTAssertEqual(again.publicKey, key.publicKey)
        XCTAssertEqual(key.publicKey.count, 65)
        let signature = try await again.sign(Data("x".utf8))
        XCTAssertTrue(Signature.verify(publicKey: key.publicKey, message: Data("x".utf8), signature: signature))
    }
}

private final class CodeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var codes: [String] = []
    func add(_ code: String) { lock.lock(); codes.append(code); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return codes }
}
