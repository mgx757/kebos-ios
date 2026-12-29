import Foundation
import NIOCore
import NIOPosix
import NIOSSH
import XCTest
@testable import IShellSSH

/// Against a real sshd. Set `KEBOS_SSHD=host:port:user:password:path-to-an-openssh-private-key`
/// (`scripts/test-sshd.sh` starts one). Without it these are skipped.
final class LiveTests: XCTestCase {
    private struct Server { let host: String, port: Int, user: String, password: String, keyPath: String }

    private func server() throws -> Server {
        guard let text = ProcessInfo.processInfo.environment["KEBOS_SSHD"] else { throw XCTSkip("KEBOS_SSHD is not set") }
        let parts = text.split(separator: ":", maxSplits: 4).map(String.init)
        guard parts.count == 5, let port = Int(parts[1]) else { throw XCTSkip("KEBOS_SSHD is malformed") }
        return Server(host: parts[0], port: port, user: parts[2], password: parts[3], keyPath: parts[4])
    }

    private func connect(_ s: Server, _ credential: SSHCredential, pin: String? = nil, approve: Bool = true) async throws -> SSHClient {
        try await SSHClient.connect(
            host: s.host, port: s.port, user: s.user, credential: credential,
            trust: HostTrust(pinned: pin), approval: FixedApproval(approve))
    }

    private func key(_ s: Server) throws -> SSHCredential {
        .key(try SSHKeys.parse(openSSH: String(contentsOfFile: s.keyPath, encoding: .utf8)))
    }

    func testAPasswordLoginRunsACommand() async throws {
        let s = try server()
        let client = try await connect(s, .password(s.password))
        let result = try await client.run("echo hello; echo oops >&2; exit 3")
        XCTAssertEqual(result.status, 3)
        XCTAssertEqual(result.text, "hello\n")
        XCTAssertEqual(result.errorText, "oops\n")
        await client.close()
    }

    func testAKeyLoginWorks() async throws {
        let s = try server()
        let client = try await connect(s, try key(s))
        let who = try await client.run("whoami").text
        XCTAssertEqual(who, s.user + "\n")
        await client.close()
    }

    func testAWrongPasswordIsRefusedAtOnce() async throws {
        let s = try server()
        do {
            _ = try await connect(s, .password("not the password"))
            XCTFail("logged in")
        } catch { XCTAssertEqual(error as? SSHFailure, .loginRefused) }
    }

    func testAChangedHostKeyIsAHardStopAndNeverAsksTheApproval() async throws {
        let s = try server()
        do {
            _ = try await connect(s, .password(s.password), pin: "SHA256:AAAA", approve: true)
            XCTFail("connected")
        } catch {
            guard case let .hostKeyChanged(expected, _)? = error as? SSHFailure else { return XCTFail("\(error)") }
            XCTAssertEqual(expected, "SHA256:AAAA")
        }
    }

    func testDecliningANewHostKeyStopsBeforeTheLogin() async throws {
        let s = try server()
        do {
            _ = try await connect(s, .password(s.password), approve: false)
            XCTFail("connected")
        } catch { XCTAssertEqual(error as? SSHFailure, .hostKeyRejected) }
    }

    func testThePinnedKeyConnectsWithoutAsking() async throws {
        let s = try server()
        let first = try await connect(s, .password(s.password))
        let pin = first.fingerprint
        await first.close()
        let second = try await connect(s, .password(s.password), pin: pin, approve: false)
        XCTAssertEqual(second.fingerprint, pin)
        await second.close()
    }

    func testNothingListeningIsUnreachable() async throws {
        do {
            _ = try await SSHClient.connect(
                host: "127.0.0.1", port: 1, user: "x", credential: .password("x"),
                trust: HostTrust(pinned: nil), approval: FixedApproval(true), timeout: 3)
            XCTFail("connected")
        } catch {
            guard case .unreachable? = error as? SSHFailure else { return XCTFail("\(error)") }
        }
    }

    /// A server that takes the connection and never says a word.
    func testAServerThatNeverAnswersTheHandshakeTimesOut() async throws {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let silent = try await ServerBootstrap(group: group).bind(host: "127.0.0.1", port: 0).get()
        let port = try XCTUnwrap(silent.localAddress?.port)
        let started = Date()
        do {
            _ = try await SSHClient.connect(
                host: "127.0.0.1", port: port, user: "x", credential: .password("x"),
                trust: HostTrust(pinned: nil), approval: FixedApproval(true), handshake: 2)
            XCTFail("connected")
        } catch { XCTAssertEqual(error as? SSHFailure, .unreachable("timed out")) }
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
        try await silent.close().get()
        try await group.shutdownGracefully()
    }

    func testACommandThatTakesTooLongIsGivenUpAndTheLoginStays() async throws {
        let s = try server()
        let client = try await connect(s, .password(s.password))
        do {
            _ = try await client.run("sleep 30", timeout: 1)
            XCTFail("finished")
        } catch { XCTAssertEqual(error as? SSHFailure, .closed("timed out")) }
        let after = try await client.run("echo still here", timeout: 10)
        XCTAssertEqual(after.text, "still here\n")
        await client.close()
    }

    func testOutputBeyondTheLimitIsCutAndSaid() async throws {
        let s = try server()
        let client = try await connect(s, .password(s.password))
        let result = try await client.run("head -c 100000 /dev/zero | tr '\\0' a", maxBytes: 1000)
        XCTAssertEqual(result.stdout.count, 1000)
        XCTAssertTrue(result.truncated)
        await client.close()
    }

    func testAShellTakesInputResizesAndStreamsUnicode() async throws {
        let s = try server()
        let client = try await connect(s, .password(s.password))
        let shell = try await client.openShell(cols: 80, rows: 24)
        shell.write(Data("stty size\n".utf8))
        try await Task.sleep(for: .milliseconds(400))
        shell.resize(cols: 50, rows: 20)
        try await Task.sleep(for: .milliseconds(300))
        shell.write(Data("stty size; echo çé😀 عربي; exit\n".utf8))
        var seen = Data()
        for await chunk in shell.output { seen += chunk }
        let text = String(decoding: seen, as: UTF8.self)
        XCTAssertTrue(text.contains("24 80"), text)
        XCTAssertTrue(text.contains("20 50"), text)
        XCTAssertTrue(text.contains("çé😀 عربي"), text)
        await client.close()
    }
}

/// The monitoring commands on a real machine. What a machine lacks (systemd, Docker, ss) must come back as
/// "unavailable", never as a crash or an empty guess.
final class LiveMonitorTests: XCTestCase {
    private func client() async throws -> SSHClient {
        guard let text = ProcessInfo.processInfo.environment["KEBOS_SSHD"] else { throw XCTSkip("KEBOS_SSHD is not set") }
        let parts = text.split(separator: ":", maxSplits: 4).map(String.init)
        guard parts.count == 5, let port = Int(parts[1]) else { throw XCTSkip("KEBOS_SSHD is malformed") }
        return try await SSHClient.connect(
            host: parts[0], port: port, user: parts[2], credential: .password(parts[3]),
            trust: HostTrust(pinned: nil), approval: FixedApproval(true))
    }

    func testTheOverviewOfThisMachine() async throws {
        let client = try await client()
        let o = try await client.overview()
        XCTAssertFalse(o.host.isEmpty)
        XCTAssertGreaterThan(o.uptimeSeconds ?? 0, 0)
        XCTAssertEqual(o.load.count, 3)
        XCTAssertGreaterThanOrEqual(o.cpuCount ?? 0, 1)
        XCTAssertGreaterThan(o.memoryTotalKB ?? 0, 0)
        XCTAssertNotNil(o.cpuPercent)
        XCTAssertNotNil(o.receiveBytesPerSecond)
        XCTAssertNotNil(o.disks.first { $0.mount == "/" })
        await client.close()
    }

    func testProcessesAreListedBusiestFirst() async throws {
        let client = try await client()
        let rows = try await client.processes()
        XCTAssertFalse(rows.isEmpty)
        XCTAssertLessThanOrEqual(rows.count, 20)
        XCTAssertEqual(rows.map(\.cpu), rows.map(\.cpu).sorted(by: >))
        await client.close()
    }

    func testWhatIsNotThereIsSaidSo() async throws {
        let client = try await client()
        // Whatever this machine has, each call either answers or says why not.
        for call in [{ try await client.services().isEmpty }, { try await client.containers().isEmpty }, { try await client.listeningPorts().isEmpty }] {
            do { _ = try await call() } catch { XCTAssertTrue(error is MonitorError, "\(error)") }
        }
        await client.close()
    }

    func testTheJournalRefusesABadUnitAndAnswersForTheSystem() async throws {
        let client = try await client()
        do {
            _ = try await client.journal(unit: "x; touch /tmp/pwned")
            XCTFail("ran")
        } catch { XCTAssertEqual(error as? MonitorError, .unavailable("Not a unit name")) }
        let text = try await client.journal(lines: 20)
        XCTAssertFalse(text.contains("pwned"))
        await client.close()
    }
}

/// Actions on a real machine. This one has no systemd, so what is checked is the shape of a refusal,
/// and above all that a level too low runs nothing.
final class LiveActionTests: XCTestCase {
    private func client() async throws -> SSHClient {
        guard let text = ProcessInfo.processInfo.environment["KEBOS_SSHD"] else { throw XCTSkip("KEBOS_SSHD is not set") }
        let parts = text.split(separator: ":", maxSplits: 4).map(String.init)
        guard parts.count == 5, let port = Int(parts[1]) else { throw XCTSkip("KEBOS_SSHD is malformed") }
        return try await SSHClient.connect(
            host: parts[0], port: port, user: parts[2], credential: .password(parts[3]),
            trust: HostTrust(pinned: nil), approval: FixedApproval(true))
    }

    func testLevelOneCannotRunAServiceAction() async throws {
        let client = try await client()
        do {
            _ = try await client.perform(.service("cron.service", .restart), level: .watch, sudo: false)
            XCTFail("ran")
        } catch { XCTAssertEqual(error as? ActionError, .levelTooLow(needed: .services)) }
        await client.close()
    }

    func testABadNameRunsNothing() async throws {
        let client = try await client()
        do {
            _ = try await client.perform(.container("x; touch /tmp/kebos-action-ran", .stop), level: .services, sudo: false)
            XCTFail("ran")
        } catch { XCTAssertEqual(error as? ActionError, .invalid) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: "/tmp/kebos-action-ran"))
        await client.close()
    }

    func testARefusedActionComesBackWithItsReason() async throws {
        let client = try await client()
        let result = try await client.perform(.container("kebos-no-such-container", .restart), level: .services, sudo: false)
        XCTAssertFalse(result.ok)
        XCTAssertFalse(result.output.isEmpty)
        await client.close()
    }
}
