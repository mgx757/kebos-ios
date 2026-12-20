import Foundation

/// A look at a Linux server: what `MonitorCommands.overview` printed.
public struct ServerOverview: Equatable, Sendable {
    public var host = ""
    public var os = ""
    public var kernel = ""
    public var uptimeSeconds: Double?
    public var load: [Double] = []
    public var cpuCount: Int?
    /// Busy share of all cores over the second between the two samples, 0 to 100.
    public var cpuPercent: Double?
    public var memoryTotalKB: Int?
    public var memoryAvailableKB: Int?
    public var swapTotalKB: Int?
    public var swapFreeKB: Int?
    public var disks: [Disk] = []
    /// Bytes per second over the same second, all interfaces but `lo`.
    public var receiveBytesPerSecond: Double?
    public var transmitBytesPerSecond: Double?
    public var lastLogins: [String] = []

    public struct Disk: Equatable, Sendable, Identifiable {
        public var id: String { mount }
        public var device: String
        public var mount: String
        public var totalKB: Int
        public var usedKB: Int
        public var availableKB: Int
        /// Like `df`'s own Capacity: used over used plus available, so the space kept for root is not counted as free.
        public var percent: Int {
            let basis = usedKB + availableKB
            return basis > 0 ? Int((Double(usedKB) / Double(basis) * 100).rounded(.up)) : 0
        }
        public init(device: String, mount: String, totalKB: Int, usedKB: Int, availableKB: Int) {
            self.device = device; self.mount = mount; self.totalKB = totalKB; self.usedKB = usedKB; self.availableKB = availableKB
        }
    }

    public var memoryUsedKB: Int? {
        guard let total = memoryTotalKB, let available = memoryAvailableKB else { return nil }
        return max(0, total - available)
    }

    public var memoryPercent: Double? {
        guard let total = memoryTotalKB, total > 0, let used = memoryUsedKB else { return nil }
        return Double(used) / Double(total) * 100
    }

    public init() {}
}

public struct SystemdUnit: Equatable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var load: String
    public var active: String
    public var sub: String
    public var description: String

    public var isFailed: Bool { active == "failed" || load == "error" }
    public var isRunning: Bool { sub == "running" }
    public var shortName: String { name.hasSuffix(".service") ? String(name.dropLast(8)) : name }
    public init(name: String, load: String, active: String, sub: String, description: String) {
        self.name = name; self.load = load; self.active = active; self.sub = sub; self.description = description
    }
}

public struct DockerContainer: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var image: String
    public var state: String
    public var status: String
    public var ports: String
    public var isRunning: Bool { state == "running" }
    public init(id: String, name: String, image: String, state: String, status: String, ports: String) {
        self.id = id; self.name = name; self.image = image; self.state = state; self.status = status; self.ports = ports
    }
}

public struct ProcessRow: Equatable, Sendable, Identifiable {
    public var id: Int { pid }
    public var pid: Int
    public var user: String
    public var cpu: Double
    public var memory: Double
    public var elapsed: String
    public var command: String
    public init(pid: Int, user: String, cpu: Double, memory: Double, elapsed: String, command: String) {
        self.pid = pid; self.user = user; self.cpu = cpu; self.memory = memory; self.elapsed = elapsed; self.command = command
    }
}

public struct ListeningPort: Equatable, Sendable, Identifiable {
    public var id: String { "\(address):\(port)" }
    public var address: String
    public var port: Int
    public var process: String?
    public init(address: String, port: Int, process: String?) { self.address = address; self.port = port; self.process = process }
}

/// Why a view of the server could not be had, in a line the screen can show.
public enum MonitorError: Error, Equatable, Sendable {
    case unavailable(String)
}
