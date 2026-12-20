import Foundation
import IShellSSH
import Observation

/// What one pane of the monitor holds.
enum Load<Value> {
    case idle
    case loading
    case ready(Value)
    /// The machine cannot give this (no systemd, no Docker, no `ss`); the line says why.
    case unavailable(String)
    case failed

    var value: Value? { if case let .ready(value) = self { value } else { nil } }
}

/// Where the monitor gets its numbers: a connection, or made-up values for screenshots.
struct MonitorSource {
    var overview: () async throws -> ServerOverview
    var services: () async throws -> [SystemdUnit]
    var containers: () async throws -> [DockerContainer]
    var processes: () async throws -> [ProcessRow]
    var ports: () async throws -> [ListeningPort]
    var journal: (_ unit: String?, _ priority: MonitorCommands.Priority) async throws -> String
    var level: () -> ControlLevel
    var perform: (ServerAction) async throws -> ActionResult

    @MainActor static func live(_ session: ServerSession) -> MonitorSource {
        MonitorSource(
            overview: { try await session.withClient { try await $0.overview() } },
            services: { try await session.withClient { try await $0.services() } },
            containers: { try await session.withClient { try await $0.containers() } },
            processes: { try await session.withClient { try await $0.processes() } },
            ports: { try await session.withClient { try await $0.listeningPorts() } },
            journal: { unit, priority in try await session.withClient { try await $0.journal(unit: unit, priority: priority) } },
            level: { session.server.controlLevel },
            perform: { action in
                // `sudo -n` for anyone but root: it fails instead of asking for a password.
                try await session.withClient {
                    try await $0.perform(action, level: session.server.controlLevel, sudo: session.server.user != "root")
                }
            })
    }
}

@MainActor @Observable final class MonitorModel {
    enum Pane: String, CaseIterable, Identifiable {
        case overview, services, docker, processes, logs
        var id: String { rawValue }
    }

    let serverName: String
    var pane: Pane = .overview
    private(set) var overview: Load<ServerOverview> = .idle
    private(set) var services: Load<[SystemdUnit]> = .idle
    private(set) var containers: Load<[DockerContainer]> = .idle
    private(set) var processes: Load<[ProcessRow]> = .idle
    private(set) var ports: Load<[ListeningPort]> = .idle
    private(set) var logs: Load<String> = .idle
    var logUnit: String?
    var logPriority: MonitorCommands.Priority = .all

    /// An action waiting for the person to confirm it.
    var pending: ServerAction?
    private(set) var working = false
    private(set) var outcome: Outcome?

    enum Outcome: Equatable {
        case done(ServerAction)
        case needsPassword, noSudo, notAllowed
        /// The server refused; the first line of what it said.
        case refused(String)
        case failed
    }

    @ObservationIgnored private let source: MonitorSource
    @ObservationIgnored private let authorizer: ActionAuthorizer
    @ObservationIgnored private let record: (ServerAction, Bool) -> Void

    init(serverName: String, source: MonitorSource, pane: Pane = .overview,
         authorizer: ActionAuthorizer = FaceIDAuthorizer(), record: @escaping (ServerAction, Bool) -> Void = { _, _ in }) {
        self.serverName = serverName
        self.source = source
        self.pane = pane
        self.authorizer = authorizer
        self.record = record
    }

    /// What the person may do here now.
    var level: ControlLevel { source.level() }
    var canAct: Bool { level >= .services }

    /// Asks for confirmation; nothing runs until `confirm`.
    func request(_ action: ServerAction) {
        guard canAct, action.isValid else { outcome = .notAllowed; return }
        outcome = nil
        pending = action
    }

    /// After the confirmation dialog: Face ID, then the action, then a fresh look.
    func confirm() async {
        guard let action = pending else { return }
        pending = nil
        guard level >= action.level else { outcome = .notAllowed; return }
        let reason = String(format: String(localized: "monitor.faceIDReason"), action.verb.label, action.target, serverName)
        guard await authorizer.authorize(reason: reason) else { return }
        working = true
        defer { working = false }
        do {
            let result = try await source.perform(action)
            record(action, result.ok)
            if result.ok {
                outcome = .done(action)
            } else if result.needsPassword {
                outcome = .needsPassword
            } else if result.noSudo {
                outcome = .noSudo
            } else {
                outcome = .refused(result.output.split(separator: "\n").first.map(String.init) ?? "")
            }
            await load(pane)
        } catch ActionError.levelTooLow {
            outcome = .notAllowed
        } catch {
            outcome = .failed
        }
    }

    func dismissOutcome() { outcome = nil }

    /// Fetches what the pane shows. The old values stay on screen while the new ones come.
    func load(_ pane: Pane) async {
        switch pane {
        case .overview: await fetch(\.overview, source.overview)
        case .services: await fetch(\.services, source.services)
        case .docker: await fetch(\.containers, source.containers)
        case .processes:
            async let list: Void = fetch(\.processes, source.processes)
            async let open: Void = fetch(\.ports, source.ports)
            _ = await (list, open)
        case .logs:
            let (unit, priority) = (logUnit, logPriority)
            await fetch(\.logs) { try await self.source.journal(unit, priority) }
        }
    }

    func showLogs(of unit: String) {
        logUnit = unit
        pane = .logs
    }

    private func fetch<Value>(_ key: ReferenceWritableKeyPath<MonitorModel, Load<Value>>, _ call: () async throws -> Value) async {
        if self[keyPath: key].value == nil { self[keyPath: key] = .loading }
        do {
            self[keyPath: key] = .ready(try await call())
        } catch let error as MonitorError {
            if case let .unavailable(why) = error { self[keyPath: key] = .unavailable(why) }
        } catch is CancellationError {
            // The pane went away; nothing to say.
        } catch {
            self[keyPath: key] = .failed
        }
    }
}

/// Made-up values for screenshots and App Review (`-demo`), never from a server.
extension MonitorSource {
    static var demo: MonitorSource {
        MonitorSource(
            overview: {
                var o = ServerOverview()
                o.host = "web-1"; o.os = "Ubuntu 24.04.5 LTS"; o.kernel = "Linux 6.8.0-52-generic"
                o.uptimeSeconds = 12 * 86400 + 3 * 3600 + 540
                o.load = [0.62, 0.48, 0.41]; o.cpuCount = 4; o.cpuPercent = 34
                o.memoryTotalKB = 8_054_000; o.memoryAvailableKB = 4_810_000
                o.swapTotalKB = 2_097_148; o.swapFreeKB = 2_015_000
                o.disks = [
                    .init(device: "/dev/vda1", mount: "/", totalKB: 62_000_000, usedKB: 37_500_000, availableKB: 24_000_000),
                    .init(device: "/dev/vdb", mount: "/var/lib/docker", totalKB: 104_000_000, usedKB: 86_000_000, availableKB: 18_000_000),
                ]
                o.receiveBytesPerSecond = 1_240_000; o.transmitBytesPerSecond = 348_000
                o.lastLogins = [
                    "deploy   pts/0   203.0.113.7   Sat Dec 20 01:02   still logged in",
                    "deploy   pts/1   203.0.113.7   Fri Dec 19 18:40 - 19:12  (00:32)",
                ]
                return o
            },
            services: {
                [
                    SystemdUnit(name: "redis-server.service", load: "loaded", active: "failed", sub: "failed", description: "Advanced key-value store"),
                    SystemdUnit(name: "nginx.service", load: "loaded", active: "active", sub: "running", description: "A high performance web server"),
                    SystemdUnit(name: "postgresql@16-main.service", load: "loaded", active: "active", sub: "running", description: "PostgreSQL Cluster 16-main"),
                    SystemdUnit(name: "ssh.service", load: "loaded", active: "active", sub: "running", description: "OpenBSD Secure Shell server"),
                    SystemdUnit(name: "cron.service", load: "loaded", active: "active", sub: "running", description: "Regular background program processing daemon"),
                    SystemdUnit(name: "apport.service", load: "loaded", active: "inactive", sub: "dead", description: "automatic crash report generation"),
                ]
            },
            containers: {
                [
                    DockerContainer(id: "a1b2c3d4e5f6", name: "web", image: "registry.example.com/web:2.4.1", state: "running", status: "Up 3 days", ports: "0.0.0.0:8080->80/tcp"),
                    DockerContainer(id: "b2c3d4e5f6a1", name: "worker", image: "registry.example.com/worker:2.4.1", state: "running", status: "Up 3 days", ports: ""),
                    DockerContainer(id: "c3d4e5f6a1b2", name: "migrate", image: "registry.example.com/web:2.4.1", state: "exited", status: "Exited (0) 3 days ago", ports: ""),
                ]
            },
            processes: {
                [
                    ProcessRow(pid: 912, user: "www-data", cpu: 18.4, memory: 2.1, elapsed: "3-02:11:09", command: "nginx"),
                    ProcessRow(pid: 1480, user: "postgres", cpu: 9.7, memory: 6.3, elapsed: "12-03:00:41", command: "postgres"),
                    ProcessRow(pid: 20311, user: "deploy", cpu: 4.2, memory: 3.8, elapsed: "3-02:10:55", command: "node"),
                    ProcessRow(pid: 801, user: "root", cpu: 0.3, memory: 0.1, elapsed: "12-03:08:12", command: "sshd"),
                ]
            },
            ports: {
                [
                    ListeningPort(address: "0.0.0.0", port: 22, process: "sshd"),
                    ListeningPort(address: "0.0.0.0", port: 80, process: "nginx"),
                    ListeningPort(address: "127.0.0.1", port: 5432, process: "postgres"),
                    ListeningPort(address: "0.0.0.0", port: 8080, process: "docker-proxy"),
                ]
            },
            journal: { unit, _ in
                [
                    "2026-12-20T01:02:11+0000 web-1 sshd[20190]: Accepted publickey for deploy from 203.0.113.7 port 51022",
                    "2026-12-20T01:14:02+0000 web-1 nginx[912]: 203.0.113.55 - GET /api/health 200",
                    "2026-12-20T01:31:40+0000 web-1 redis-server[1203]: Can't open the append-only file: Permission denied",
                    "2026-12-20T01:31:40+0000 web-1 systemd[1]: redis-server.service: Failed with result 'exit-code'.",
                    "2026-12-20T01:44:09+0000 web-1 kernel: warning: TCP: out of memory -- consider tuning tcp_mem",
                ].joined(separator: "\n")
            },
            level: { ProcessInfo.processInfo.arguments.contains("-demoLevel2") ? .services : .watch },
            perform: { _ in
                try? await Task.sleep(for: .milliseconds(600))
                return ActionResult(status: 0, output: "")
            })
    }
}

extension ServiceVerb {
    /// The verb alone ("Restart"), for buttons and the Face ID prompt.
    var label: String {
        switch self {
        case .start: String(localized: "monitor.verb.start")
        case .stop: String(localized: "monitor.verb.stop")
        case .restart: String(localized: "monitor.verb.restart")
        }
    }

    var symbol: String {
        switch self {
        case .start: "play.fill"
        case .stop: "stop.fill"
        case .restart: "arrow.clockwise"
        }
    }

    /// "Restart nginx on web-1?"
    func question(target: String, server: String) -> String {
        let format: String
        switch self {
        case .start: format = String(localized: "monitor.confirm.start")
        case .stop: format = String(localized: "monitor.confirm.stop")
        case .restart: format = String(localized: "monitor.confirm.restart")
        }
        return String(format: format, target, server)
    }
}
