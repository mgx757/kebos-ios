import XCTest
@testable import IShellCore

final class ProjectControlTests: XCTestCase {
    private func event(_ id: UInt64, _ project: String, _ state: ProjectState) -> Envelope {
        Envelope(id: id, body: .event(EventBody(event: .projectState(projectId: project, state: state))))
    }

    private func error(_ id: UInt64, _ code: WireCode) -> Envelope {
        Envelope(id: id, body: .error(WireError(code: code, message: "x")))
    }

    func testAnActionIsWorkingUntilTheEventForItsIdComes() {
        var control = ProjectControl()
        control.begin("web")
        XCTAssertTrue(control.isBusy("web"))
        control.sent(id: 7, project: "web")
        XCTAssertFalse(control.answered(event(8, "web", .ready)), "another id is not ours")
        XCTAssertTrue(control.isBusy("web"))
        XCTAssertTrue(control.answered(event(7, "web", .starting)))
        XCTAssertEqual(control.outcome(of: "web"), .done(.starting))
        XCTAssertFalse(control.isBusy("web"))
    }

    func testTheEventMustNameTheProjectWeAskedAbout() {
        var control = ProjectControl()
        control.begin("web")
        control.sent(id: 7, project: "web")
        XCTAssertFalse(control.answered(event(7, "api", .ready)))
        XCTAssertEqual(control.outcome(of: "web"), .working)
    }

    func testARefusalIsKeptWithItsCode() {
        var control = ProjectControl()
        control.begin("web")
        control.sent(id: 7, project: "web")
        XCTAssertTrue(control.answered(error(7, .permissionDenied)))
        XCTAssertEqual(control.outcome(of: "web"), .failed(.permissionDenied))
    }

    func testAnAnswerIsTakenOnce() {
        var control = ProjectControl()
        control.begin("web")
        control.sent(id: 7, project: "web")
        XCTAssertTrue(control.answered(event(7, "web", .ready)))
        XCTAssertFalse(control.answered(error(7, .io)))
        XCTAssertEqual(control.outcome(of: "web"), .done(.ready))
    }

    func testACancelledSignatureLeavesNothingBehind() {
        var control = ProjectControl()
        control.begin("web")
        control.abandon("web")
        XCTAssertNil(control.outcome(of: "web"))
        XCTAssertFalse(control.isBusy("web"))
    }

    func testNoAnswerBecomesAFailureAndALateAnswerIsIgnored() {
        var control = ProjectControl()
        control.begin("web")
        control.sent(id: 7, project: "web")
        control.timedOut("web")
        XCTAssertEqual(control.outcome(of: "web"), .failed(nil))
        XCTAssertFalse(control.answered(event(7, "web", .ready)))
    }

    func testALostConnectionFailsWhatWasWaiting() {
        var control = ProjectControl()
        control.begin("web")
        control.sent(id: 7, project: "web")
        control.begin("api")
        control.connectionLost()
        XCTAssertEqual(control.outcome(of: "web"), .failed(nil))
        XCTAssertEqual(control.outcome(of: "api"), .failed(nil))
    }

    func testDismissingKeepsAWorkingAction() {
        var control = ProjectControl()
        control.begin("web")
        control.dismiss("web")
        XCTAssertEqual(control.outcome(of: "web"), .working)
        control.sent(id: 1, project: "web")
        _ = control.answered(event(1, "web", .ready))
        control.dismiss("web")
        XCTAssertNil(control.outcome(of: "web"))
    }
}

final class LogPiecesTests: XCTestCase {
    func testTheFirstRequestIsTheEndOfTheLog() {
        XCTAssertEqual(LogPieces(size: 100).firstRequest.offset, 0)
        XCTAssertEqual(LogPieces(size: 100).firstRequest.length, 100)
        let big = LogPieces(size: 1_000_000).firstRequest
        XCTAssertEqual(big.offset, 1_000_000 - UInt64(LogPieces.maxChunk))
        XCTAssertEqual(big.length, LogPieces.maxChunk)
    }

    func testEarlierPiecesWalkBackToTheStartAndStop() {
        var log = LogPieces(size: 600_000)
        let first = log.firstRequest
        XCTAssertTrue(log.add(offset: first.offset, data: Data(repeating: 65, count: Int(first.length))))
        let second = log.earlierRequest
        XCTAssertEqual(second?.offset, first.offset - UInt64(LogPieces.maxChunk))
        XCTAssertEqual(second?.length, LogPieces.maxChunk)
        XCTAssertTrue(log.add(offset: second!.offset, data: Data(repeating: 66, count: Int(second!.length))))
        let third = log.earlierRequest
        XCTAssertEqual(third?.offset, 0)
        XCTAssertEqual(UInt64(third!.length), second!.offset)
        XCTAssertTrue(log.add(offset: 0, data: Data(repeating: 67, count: Int(third!.length))))
        XCTAssertNil(log.earlierRequest)
    }

    func testAPieceThatDoesNotJoinIsDropped() {
        var log = LogPieces(size: 100)
        XCTAssertTrue(log.add(offset: 50, data: Data(repeating: 65, count: 50)))
        XCTAssertFalse(log.add(offset: 0, data: Data(repeating: 66, count: 10)), "leaves a gap")
        XCTAssertFalse(log.add(offset: 60, data: Data(repeating: 67, count: 10)), "overlaps")
        XCTAssertFalse(log.add(offset: 0, data: Data()))
        XCTAssertTrue(log.add(offset: 0, data: Data(repeating: 68, count: 50)))
        XCTAssertEqual(log.pieces.count, 2)
    }

    func testALogThatGrewIsReadOnFromTheEnd() {
        var log = LogPieces(size: 5)
        log.add(offset: 0, data: Data("hello".utf8))
        XCTAssertEqual(log.laterRequest?.offset, 5)
        XCTAssertTrue(log.add(offset: 5, data: Data(" world".utf8)))
        XCTAssertEqual(log.text, "hello world")
    }

    func testTextStartingMidFileDropsItsCutFirstLine() {
        var log = LogPieces(size: 30)
        log.add(offset: 12, data: Data("cut line\nsecond\nthird".utf8))
        XCTAssertEqual(log.text, "second\nthird")
        var whole = LogPieces(size: 9)
        whole.add(offset: 0, data: Data("first\nnext".utf8))
        XCTAssertEqual(whole.text, "first\nnext")
    }

    func testAPieceThatStartsInsideACharacterIsNotMangled() {
        // "é" is two bytes; the piece begins with its second byte.
        let bytes = Data("é\nok".utf8).dropFirst()
        var log = LogPieces(size: 10)
        log.add(offset: 5, data: Data(bytes))
        XCTAssertEqual(log.text, "ok")
    }
}

final class LogTextTests: XCTestCase {
    func testColoursAndCursorMovesAreRemoved() {
        XCTAssertEqual(LogText.clean("\u{1B}[32mready\u{1B}[0m in \u{1B}[1;4m5s\u{1B}[0m"), "ready in 5s")
        XCTAssertEqual(LogText.clean("a\u{1B}[2K\u{1B}[1Gb"), "ab")
    }

    func testTitleAndLinkSequencesAreRemoved() {
        XCTAssertEqual(LogText.clean("\u{1B}]0;my title\u{07}text"), "text")
        XCTAssertEqual(LogText.clean("\u{1B}]8;;https://x.test\u{1B}\\link\u{1B}]8;;\u{1B}\\"), "link")
    }

    func testLineBreaksAreKeptAndOtherControlsGo() {
        XCTAssertEqual(LogText.clean("a\r\nb\tc\u{07}\u{08}d\u{00}e\u{7F}"), "a\nb\tcde")
    }

    func testTextInAnyLanguageStaysAsItIs() {
        XCTAssertEqual(LogText.clean("خادم جاهز ✓ 🙂"), "خادم جاهز ✓ 🙂")
    }

    func testAnUnfinishedSequenceAtTheEndDoesNotHang() {
        XCTAssertEqual(LogText.clean("ok\u{1B}[31"), "ok")
        XCTAssertEqual(LogText.clean("ok\u{1B}"), "ok")
        XCTAssertEqual(LogText.clean("ok\u{1B}]0;never ends"), "ok")
    }
}

final class ProjectActionClientTests: XCTestCase {
    private func signedIn() async throws -> (Client, FakeHost, SoftwareKey) {
        let key = SoftwareKey()
        let (phone, pc) = PipeEnd.pair()
        let host = FakeHost(end: pc, mode: .acting, knownKey: key.publicKey)
        Task { await host.run() }
        let client = Client(transport: phone, appVersion: "1.0.0")
        let tiers = try await client.signIn(deviceId: host.deviceId, certSha256: host.cert, key: key)
        XCTAssertEqual(tiers, [.read, .actions])
        _ = try await client.receive()  // the snapshot
        return (client, host, key)
    }

    func testStartStopAndRestartAreSignedAndAnsweredByTheEvent() async throws {
        let (client, host, key) = try await signedIn()
        let start = try await client.projectAction(.start, project: "web", key: key)
        var answer = try await client.receive()
        XCTAssertEqual(answer.id, start)
        XCTAssertEqual(answer.body, .event(EventBody(event: .projectState(projectId: "web", state: .starting))))
        _ = try await client.projectAction(.stop, project: "web", key: key)
        answer = try await client.receive()
        XCTAssertEqual(answer.body, .event(EventBody(event: .projectState(projectId: "web", state: .stopped))))
        _ = try await client.projectAction(.restart, project: "api", key: key)
        _ = try await client.receive()
        XCTAssertEqual(host.done.map(\.0), ["project.start", "project.stop", "project.restart"])
        XCTAssertEqual(host.done.map(\.1), ["web", "web", "api"])
        XCTAssertEqual(host.lastCounter, 3)
    }

    func testAnotherKeyIsRefused() async throws {
        let (client, host, _) = try await signedIn()
        let id = try await client.projectAction(.start, project: "web", key: SoftwareKey())
        let answer = try await client.receive()
        XCTAssertEqual(answer.id, id)
        guard case let .error(error) = answer.body else { return XCTFail("\(answer)") }
        XCTAssertEqual(error.code, .authFailed)
        XCTAssertTrue(host.done.isEmpty)
    }

    func testAProjectTheHostDoesNotKnowComesBackAsNotFound() async throws {
        let (client, _, key) = try await signedIn()
        _ = try await client.projectAction(.start, project: "gone", key: key)
        guard case let .error(error) = try await client.receive().body else { return XCTFail() }
        XCTAssertEqual(error.code, .notFound)
    }

    func testTheListOfLogsNeedsNoSignatureAndAPieceDoes() async throws {
        let (client, host, key) = try await signedIn()
        _ = try await client.listLogs(project: "web")
        guard case let .logs(list) = try await client.receive().body else { return XCTFail() }
        XCTAssertEqual(list.logs.map(\.id), ["log-1"])
        XCTAssertEqual(host.lastCounter, 0, "listing spends no counter")
        _ = try await client.readLog(project: "web", log: "log-1", offset: 6, length: 100, key: key)
        guard case let .logChunk(chunk) = try await client.receive().body else { return XCTFail() }
        XCTAssertEqual(String(decoding: chunk.data, as: UTF8.self), "world")
        XCTAssertTrue(chunk.end)
        XCTAssertEqual(host.logReads.map(\.2), [6])
    }

    func testAReadOfNothingOrOfTooMuchIsNotSent() async throws {
        let (client, host, key) = try await signedIn()
        for length in [0, LogPieces.maxChunk + 1] {
            do {
                _ = try await client.readLog(project: "web", log: "log-1", offset: 0, length: length, key: key)
                XCTFail("should throw")
            } catch ClientError.cannotSign {}
        }
        XCTAssertEqual(host.lastCounter, 0)
    }
}
