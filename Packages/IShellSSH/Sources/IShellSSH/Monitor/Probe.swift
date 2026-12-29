import Foundation

/// Looking at a server. Each call is one command, read-only, with its output capped.
extension SSHClient {
    private static let cap = 512 * 1024

    public func overview() async throws -> ServerOverview {
        let result = try await run("sh -c " + MonitorCommands.quote(MonitorCommands.overview), maxBytes: Self.cap, timeout: 30)
        let overview = MonitorParse.overview(result.text)
        guard overview.uptimeSeconds != nil || overview.memoryTotalKB != nil else {
            throw MonitorError.unavailable("This does not look like a Linux server")
        }
        return overview
    }

    public func services() async throws -> [SystemdUnit] {
        try MonitorParse.services(try await run(MonitorCommands.services, maxBytes: Self.cap, timeout: 30).text)
    }

    public func containers() async throws -> [DockerContainer] {
        try MonitorParse.containers(try await run(MonitorCommands.containers, maxBytes: Self.cap, timeout: 30).text)
    }

    public func processes() async throws -> [ProcessRow] {
        try MonitorParse.processes(try await run(MonitorCommands.processes, maxBytes: Self.cap, timeout: 30).text)
    }

    public func listeningPorts() async throws -> [ListeningPort] {
        try MonitorParse.ports(try await run(MonitorCommands.ports, maxBytes: Self.cap, timeout: 30).text)
    }

    /// The system journal, or one unit's. Plain text, newest last.
    public func journal(unit: String? = nil, priority: MonitorCommands.Priority = .all, lines: Int = 200) async throws -> String {
        guard let command = MonitorCommands.journal(unit: unit, priority: priority, lines: lines) else {
            throw MonitorError.unavailable("Not a unit name")
        }
        return try await run(command, maxBytes: Self.cap, timeout: 30).text
    }
}
