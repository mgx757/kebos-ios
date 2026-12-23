import XCTest
@testable import IShellCore

final class ApprovalDeskTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func approval(_ id: String = "12", detail: String = "npm test", seconds: UInt32 = 60) -> Approval {
        Approval(approvalId: id, tab: "Agent", tool: "run_command", target: "main",
                 folder: "C:\\code", detail: detail, seconds: seconds)
    }

    private func closed(_ approvalId: String, id: UInt64 = 0) -> Envelope {
        Envelope(id: id, body: .approvalClosed(ApprovalClosed(approvalId: approvalId)))
    }

    private func error(_ id: UInt64, _ code: WireCode) -> Envelope {
        Envelope(id: id, body: .error(WireError(code: code, message: "x")))
    }

    /// A desk that shows `approval` and has shown it long enough.
    private func showing(_ approval: Approval) -> ApprovalDesk {
        var desk = ApprovalDesk()
        XCTAssertTrue(desk.apply(Envelope(id: 0, body: .approval(approval)), at: start))
        desk.visible(approval.approvalId, at: start)
        return desk
    }

    private var ready: Date { start.addingTimeInterval(1) }

    func testAllowWaitsUntilTheRequestHasBeenOnTheScreen() {
        let request = approval()
        var desk = ApprovalDesk()
        _ = desk.apply(Envelope(id: 0, body: .approval(request)), at: start)
        XCTAssertFalse(desk.mayAnswer(request, allow: true, at: ready), "never shown")
        XCTAssertTrue(desk.mayAnswer(request, allow: false, at: start), "denying is never harmful")
        desk.visible("12", at: ready)
        XCTAssertFalse(desk.mayAnswer(request, allow: true, at: ready.addingTimeInterval(0.69)))
        XCTAssertTrue(desk.mayAnswer(request, allow: true, at: ready.addingTimeInterval(0.71)))
        desk.covered()
        XCTAssertFalse(desk.mayAnswer(request, allow: true, at: ready.addingTimeInterval(5)))
    }

    func testOnlyTheRequestThatWasShownCanBeAnswered() {
        let old = approval("12")
        var desk = showing(old)
        _ = desk.apply(Envelope(id: 0, body: .approval(approval("13"))), at: start)
        XCTAssertFalse(desk.begin(old, allow: true, at: ready))
        XCTAssertFalse(desk.begin(approval("13"), allow: true, at: ready), "the new one has its own wait")
        // The same id with another text is not what was shown either.
        XCTAssertFalse(desk.begin(approval("13", detail: "rm -rf"), allow: false, at: ready))
    }

    func testAnAnswerCountsOnlyWithItsOwnId() {
        let request = approval()
        var desk = showing(request)
        XCTAssertTrue(desk.begin(request, allow: true, at: ready))
        XCTAssertFalse(desk.begin(request, allow: false, at: ready), "one answer at a time")
        desk.sent(id: 7, request, allow: true)
        XCTAssertTrue(desk.apply(closed("12"), at: ready))
        XCTAssertNil(desk.request)
        XCTAssertNil(desk.notice, "id 0 says nothing about the answer")
        XCTAssertTrue(desk.apply(closed("12", id: 7), at: ready))
        XCTAssertEqual(desk.notice?.outcome, .allowed)
    }

    func testAnAnswerThatWasTooLateIsNotReportedAsAllowed() {
        let request = approval()
        var desk = showing(request)
        _ = desk.begin(request, allow: true, at: ready)
        desk.sent(id: 7, request, allow: true)
        _ = desk.apply(closed("12"), at: ready)
        XCTAssertTrue(desk.apply(error(7, .notFound), at: ready))
        XCTAssertEqual(desk.notice?.outcome, .tooLate)
    }

    func testTheReplyToAnOldAnswerLeavesTheNextRequestOpen() {
        let request = approval()
        var desk = showing(request)
        _ = desk.begin(request, allow: false, at: ready)
        desk.sent(id: 7, request, allow: false)
        _ = desk.apply(closed("12"), at: ready)
        _ = desk.apply(Envelope(id: 0, body: .approval(approval("13"))), at: ready)
        _ = desk.apply(closed("12", id: 7), at: ready)
        XCTAssertEqual(desk.notice?.outcome, .denied)
        XCTAssertEqual(desk.request?.approval.approvalId, "13")
        XCTAssertEqual(desk.request?.phase, .waiting)
    }

    func testAReplyThatOvertakesTheIdIsKept() {
        let request = approval()
        var desk = showing(request)
        _ = desk.begin(request, allow: true, at: ready)
        _ = desk.apply(closed("12", id: 7), at: ready)
        XCTAssertNil(desk.notice)
        desk.sent(id: 7, request, allow: true)
        XCTAssertEqual(desk.notice?.outcome, .allowed)
        XCTAssertNil(desk.request)
    }

    func testACancelledFaceIDLeavesTheRequestWaiting() {
        let request = approval()
        var desk = showing(request)
        _ = desk.begin(request, allow: true, at: ready)
        desk.abandon(request)
        XCTAssertEqual(desk.request?.phase, .waiting)
        XCTAssertTrue(desk.begin(request, allow: false, at: ready))
    }

    func testARefusedSignatureCanBeTriedAgainButALostTierCannot() {
        let request = approval()
        var desk = showing(request)
        _ = desk.begin(request, allow: true, at: ready)
        desk.sent(id: 7, request, allow: true)
        _ = desk.apply(error(7, .authFailed), at: ready)
        XCTAssertEqual(desk.notice?.outcome, .refused(.authFailed))
        XCTAssertEqual(desk.request?.phase, .waiting)
        _ = desk.begin(request, allow: true, at: ready)
        desk.sent(id: 8, request, allow: true)
        _ = desk.apply(error(8, .permissionDenied), at: ready)
        XCTAssertNil(desk.request)
    }

    func testARequestRunsOut() {
        let request = approval(seconds: 60)
        var desk = showing(request)
        XCTAssertEqual(desk.request?.secondsLeft(at: start.addingTimeInterval(0.5)), 60)
        desk.tick(at: start.addingTimeInterval(59.9))
        XCTAssertNotNil(desk.request)
        XCTAssertFalse(desk.mayAnswer(request, allow: true, at: start.addingTimeInterval(60)))
        desk.tick(at: start.addingTimeInterval(60))
        XCTAssertNil(desk.request)
        XCTAssertEqual(desk.notice?.outcome, .expired)
    }

    func testClosedOnThePC() {
        var desk = showing(approval())
        _ = desk.apply(closed("11"), at: ready)
        XCTAssertNotNil(desk.request, "another request's end")
        _ = desk.apply(closed("12"), at: ready)
        XCTAssertNil(desk.request)
        XCTAssertEqual(desk.notice?.outcome, .closedElsewhere)
    }

    func testALostConnectionDoesNotClaimToKnowTheAnswer() {
        let request = approval()
        var desk = showing(request)
        desk.connectionLost()
        XCTAssertNil(desk.request)
        XCTAssertNil(desk.notice)
        desk = showing(request)
        _ = desk.begin(request, allow: true, at: ready)
        desk.sent(id: 7, request, allow: true)
        desk.connectionLost()
        XCTAssertEqual(desk.notice?.outcome, .unconfirmed)
        desk = showing(request)
        _ = desk.begin(request, allow: true, at: ready)
        desk.sent(id: 7, request, allow: true)
        desk.unanswered(id: 7)
        XCTAssertEqual(desk.notice?.outcome, .unconfirmed)
        XCTAssertNil(desk.request)
    }

    func testOtherErrorsAreLeftForOthers() {
        var desk = showing(approval())
        XCTAssertFalse(desk.apply(error(3, .busy), at: ready))
        XCTAssertNotNil(desk.request)
    }
}

final class ApprovalClientTests: XCTestCase {
    private let request = Approval(
        approvalId: "12", tab: nil, tool: "run_command", target: "main", folder: "C:\\code\\وكيل",
        detail: "echo \"a\"\nnpm test", seconds: 60)

    private func signedIn(running: Approval? = nil) async throws -> (Client, FakeHost, SoftwareKey, Approval) {
        let key = SoftwareKey()
        let (phone, pc) = PipeEnd.pair()
        let host = FakeHost(end: pc, mode: .asking(request), knownKey: key.publicKey)
        host.aboutToRun = running
        Task { await host.run() }
        let client = Client(transport: phone, appVersion: "1.0.0")
        _ = try await client.signIn(deviceId: host.deviceId, certSha256: host.cert, key: key)
        let may = await client.mayAnswerAgents
        XCTAssertTrue(may)
        guard case let .approval(shown) = try await client.receive().body else { throw ClientError.unexpected("approval") }
        return (client, host, key, shown)
    }

    func testAllowAndDenyAreSignedOverTheWholeRequest() async throws {
        for allow in [true, false] {
            let (client, host, key, shown) = try await signedIn()
            let id = try await client.answer(shown, allow: allow, key: key)
            let reply = try await client.receive()
            XCTAssertEqual(reply, Envelope(id: id, body: .approvalClosed(ApprovalClosed(approvalId: "12"))))
            XCTAssertEqual(host.answers.map(\.1), [allow])
        }
    }

    func testAnAnswerIsWorthNothingForAnotherCommand() async throws {
        var other = request
        other.detail = "npm run deploy"
        let (client, host, key, shown) = try await signedIn(running: other)
        _ = try await client.answer(shown, allow: true, key: key)
        guard case let .error(error) = try await client.receive().body else { return XCTFail("no error") }
        XCTAssertEqual(error.code, .authFailed)
        XCTAssertTrue(host.answers.isEmpty)
    }

    func testAnOlderPCDoesNotOfferIt() throws {
        let old = Data(#"{"v":1,"id":2,"type":"ready","deviceId":"00112233445566778899aabbccddeeff","tiers":["read"]}"#.utf8)
        guard case let .message(envelope) = Wire.parse(old), case let .ready(ready) = envelope.body
        else { return XCTFail("not read") }
        XCTAssertFalse(ready.approvals)
    }
}
