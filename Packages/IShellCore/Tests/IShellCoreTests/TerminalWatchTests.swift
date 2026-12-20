import XCTest
@testable import IShellCore

final class TerminalWatchTests: XCTestCase {
    private func output(_ session: String, _ seq: UInt64, _ text: String) -> Output {
        Output(sessionId: session, seq: seq, data: Data(text.utf8))
    }

    func testOpeningAsksForTheNewestHistory() {
        var watch = TerminalWatch()
        XCTAssertEqual(watch.open("s1"), .outputAttach(OutputAttach(sessionId: "s1", fromSeq: nil)))
        XCTAssertEqual(watch.status(of: "s1"), .watching)
    }

    func testOutputIsShownOnceAndAcknowledgedOncePerBatch() {
        var watch = TerminalWatch()
        _ = watch.open("s1")
        XCTAssertEqual(watch.receive(output("s1", 4, "a")), Data("a".utf8))
        XCTAssertEqual(watch.receive(output("s1", 7, "b")), Data("b".utf8))
        // Only the newest is acknowledged, and only once.
        XCTAssertEqual(watch.acks(), [.ack(Ack(sessionId: "s1", seq: 7))])
        XCTAssertEqual(watch.acks(), [])
        // Something we already showed is not shown again.
        XCTAssertNil(watch.receive(output("s1", 7, "b")))
        XCTAssertNil(watch.receive(output("s1", 3, "old")))
    }

    func testAReconnectResumesAfterTheLastChunkShown() {
        var watch = TerminalWatch()
        _ = watch.open("s1")
        _ = watch.open("s2")
        _ = watch.receive(output("s1", 9, "x"))
        XCTAssertEqual(
            watch.resume(),
            [
                .outputAttach(OutputAttach(sessionId: "s1", fromSeq: 9)),
                .outputAttach(OutputAttach(sessionId: "s2", fromSeq: nil)),
            ])
        // Nothing owed from before the break.
        XCTAssertEqual(watch.acks(), [])
    }

    func testOutputOfASessionNotWatchedIsDropped() {
        var watch = TerminalWatch()
        XCTAssertNil(watch.receive(output("nobody", 1, "x")))
        _ = watch.open("s1")
        XCTAssertEqual(watch.close("s1"), .detach(Detach(sessionId: "s1")))
        XCTAssertNil(watch.receive(output("s1", 1, "late")))
        XCTAssertNil(watch.close("s1"))
    }

    func testTheSessionEndingAndARefusalAreKept() {
        var watch = TerminalWatch()
        _ = watch.open("s1")
        watch.detached("s1")
        XCTAssertEqual(watch.status(of: "s1"), .ended)
        XCTAssertNil(watch.receive(output("s1", 1, "x")))
        XCTAssertEqual(watch.resume(), [], "an ended session is not attached again")

        _ = watch.open("s2")
        watch.sent(attach: "s2", id: 12)
        XCTAssertFalse(watch.failed(id: 99, code: .notFound))
        XCTAssertTrue(watch.failed(id: 12, code: .permissionDenied))
        XCTAssertEqual(watch.status(of: "s2"), .refused(.permissionDenied))
    }

    func testReattachingContinuesAfterWhatWasShown() {
        var watch = TerminalWatch()
        XCTAssertNil(watch.reattach("s1"), "nothing is watched yet")
        _ = watch.open("s1")
        XCTAssertEqual(watch.reattach("s1"), .outputAttach(OutputAttach(sessionId: "s1", fromSeq: nil)))
        _ = watch.receive(Output(sessionId: "s1", seq: 9, data: Data("x".utf8)))
        XCTAssertEqual(watch.reattach("s1"), .outputAttach(OutputAttach(sessionId: "s1", fromSeq: 9)))
        watch.detached("s1")
        XCTAssertNil(watch.reattach("s1"), "an ended session is not attached again")
    }
}
