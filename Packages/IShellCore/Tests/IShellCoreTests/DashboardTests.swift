import Foundation
import XCTest
@testable import IShellCore

final class DashboardTests: XCTestCase {
    private func snapshot(_ state: ProjectState = .ready) -> Body {
        .snapshot(Snapshot(
            projects: [ProjectInfo(id: "web", name: "Web", state: state),
                       ProjectInfo(id: "db", name: "DB", state: .stopped)],
            sessions: [SessionInfo(id: "s1", name: "dev", shell: "pwsh", status: .running),
                       SessionInfo(id: "s2", name: "old", shell: "cmd", status: .exited)],
            ports: [PortInfo(port: 3000, pid: 1, process: "node.exe")],
            health: Health(appMemoryMb: 100, cpuPercent: 5, memoryUsedPercent: 50)))
    }

    func testASnapshotReplacesEverythingAndReportsChange() {
        var board = Dashboard()
        XCTAssertTrue(board.apply(snapshot()))
        XCTAssertFalse(board.apply(snapshot()), "the same snapshot changes nothing")
        XCTAssertEqual(board.readyCount, 1)
        XCTAssertEqual(board.runningSessions, 1)
        XCTAssertEqual(board.ports.first?.port, 3000)
    }

    func testAProjectStateEventChangesOnlyThatProject() {
        var board = Dashboard()
        board.apply(snapshot())
        XCTAssertTrue(board.apply(.event(EventBody(event: .projectState(projectId: "db", state: .starting)))))
        XCTAssertEqual(board.startingCount, 1)
        XCTAssertEqual(board.projects.first { $0.id == "web" }?.state, .ready)
        XCTAssertFalse(board.apply(.event(EventBody(event: .projectState(projectId: "db", state: .starting)))))
        XCTAssertFalse(board.apply(.event(EventBody(event: .projectState(projectId: "gone", state: .ready)))))
    }

    func testASampleUpdatesTheLoadOnceTheHealthIsKnown() {
        var board = Dashboard()
        XCTAssertFalse(board.apply(.event(EventBody(event: .sample(cpuPercent: 9, memoryUsedPercent: 9)))))
        board.apply(snapshot())
        XCTAssertTrue(board.apply(.event(EventBody(event: .sample(cpuPercent: 90, memoryUsedPercent: 70)))))
        XCTAssertEqual(board.health?.cpuPercent, 90)
        XCTAssertEqual(board.health?.appMemoryMb, 100)
    }

    func testAlertsAreNewestFirstAndKeepTwenty() {
        var board = Dashboard()
        board.apply(snapshot())
        for number in 1 ... 25 {
            board.apply(.event(EventBody(event: .alert(projectId: "web", message: "m\(number)"))))
        }
        XCTAssertEqual(board.alerts.count, Dashboard.maxAlerts)
        XCTAssertEqual(board.alerts.first?.message, "m25")
        XCTAssertEqual(board.alerts.last?.message, "m6")
        XCTAssertEqual(board.projectName(board.alerts.first?.projectId), "Web")
        XCTAssertEqual(Set(board.alerts.map(\.id)).count, 20)
    }

    func testOtherMessagesChangeNothing() {
        var board = Dashboard()
        XCTAssertFalse(board.apply(.pong))
    }

    func testTheWaitBeforeReconnectingGrowsThenStops() {
        XCTAssertEqual((0 ... 7).map(Backoff.delay(attempt:)), [1, 2, 4, 8, 16, 30, 30, 30])
    }

    func testTheNameIsTriedBeforeTheAddressesOnceEach() {
        XCTAssertEqual(Targets.of(host: "PC", addresses: ["10.0.0.2", "PC", "10.0.0.2", ""]), ["PC", "10.0.0.2"])
    }
}

final class DemoTests: XCTestCase {
    func testTheDemoBoardShowsEveryKindOfRow() {
        let board = Demo.dashboard()
        XCTAssertEqual(Set(board.projects.map(\.state)), [.ready, .starting, .stopped])
        XCTAssertEqual(Set(board.sessions.map(\.status)), [.running, .exited])
        XCTAssertFalse(board.ports.isEmpty)
        XCTAssertEqual(board.alerts.count, 1)
        XCTAssertNotNil(board.health)
        XCTAssertTrue(Demo.terminal.contains("\u{1B}["))
    }
}
