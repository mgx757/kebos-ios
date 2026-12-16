import Foundation

/// What the dashboard shows, kept up to date from `snapshot` and `event`.
public struct Dashboard: Equatable, Sendable {
    public struct Alert: Equatable, Sendable, Identifiable {
        public let id: UInt64
        public var projectId: String?
        public var message: String
    }

    public var projects: [ProjectInfo] = []
    public var sessions: [SessionInfo] = []
    public var ports: [PortInfo] = []
    public var health: Health?
    /// The newest first, at most `maxAlerts`.
    public var alerts: [Alert] = []
    private var alertCount: UInt64 = 0

    public static let maxAlerts = 20

    public init() {}

    /// Takes in a message from the PC. True when it changed what is shown.
    @discardableResult
    public mutating func apply(_ body: Body) -> Bool {
        switch body {
        case let .snapshot(snapshot):
            let next = (snapshot.projects, snapshot.sessions, snapshot.ports, snapshot.health)
            let changed = projects != next.0 || sessions != next.1 || ports != next.2 || health != next.3
            projects = snapshot.projects
            sessions = snapshot.sessions
            ports = snapshot.ports
            health = snapshot.health
            return changed
        case let .event(body):
            switch body.event {
            case let .projectState(projectId, state):
                guard let index = projects.firstIndex(where: { $0.id == projectId }),
                      projects[index].state != state
                else { return false }
                projects[index].state = state
                return true
            case let .alert(projectId, message):
                alertCount += 1
                alerts.insert(Alert(id: alertCount, projectId: projectId, message: message), at: 0)
                if alerts.count > Self.maxAlerts { alerts.removeLast(alerts.count - Self.maxAlerts) }
                return true
            case let .sample(cpu, memory):
                guard var current = health else { return false }
                guard current.cpuPercent != cpu || current.memoryUsedPercent != memory else { return false }
                current.cpuPercent = cpu
                current.memoryUsedPercent = memory
                health = current
                return true
            }
        default:
            return false
        }
    }

    public func projectName(_ id: String?) -> String? {
        guard let id else { return nil }
        return projects.first { $0.id == id }?.name
    }

    public var readyCount: Int { projects.filter { $0.state == .ready }.count }
    public var startingCount: Int { projects.filter { $0.state == .starting }.count }
    public var runningSessions: Int { sessions.filter { $0.status == .running }.count }
}

/// How long to wait before trying to connect again.
public enum Backoff {
    /// 1, 2, 4, 8, 16, then 30 seconds, whatever the attempt number.
    public static func delay(attempt: Int) -> TimeInterval {
        guard attempt > 0 else { return 1 }
        guard attempt < 5 else { return 30 }
        return TimeInterval(1 << attempt)
    }
}

public enum Targets {
    /// Where to try, in order: the name first, then each address, once each.
    public static func of(host: String, addresses: [String]) -> [String] {
        var seen = Set<String>()
        return ([host] + addresses).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
