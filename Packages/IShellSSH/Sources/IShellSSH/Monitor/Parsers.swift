import Foundation

/// Turns what the commands print into values. Pure functions: tested with real output.
public enum MonitorParse {
    /// The text between `@@name` marker lines.
    static func sections(_ text: String) -> [String: String] {
        var result: [String: [Substring]] = [:]
        var current: String?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("@@") {
                current = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                result[current!] = []
            } else if let current {
                result[current, default: []].append(line)
            }
        }
        return result.mapValues { $0.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    public static func overview(_ text: String) -> ServerOverview {
        let s = sections(text)
        var o = ServerOverview()
        o.host = s["host"] ?? ""
        o.os = s["os"] ?? ""
        o.kernel = s["kernel"] ?? ""
        o.uptimeSeconds = s["uptime"].flatMap { $0.split(separator: " ").first }.flatMap { Double($0) }
        o.load = (s["load"] ?? "").split(separator: " ").prefix(3).compactMap { Double($0) }
        if o.load.count < 3 { o.load = [] }
        o.cpuCount = s["cpus"].flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let memory = keyed(s["mem"] ?? "")
        o.memoryTotalKB = memory["MemTotal"]
        o.memoryAvailableKB = memory["MemAvailable"]
        o.swapTotalKB = memory["SwapTotal"]
        o.swapFreeKB = memory["SwapFree"]
        if let a = cpuTimes(s["cpu1"] ?? ""), let b = cpuTimes(s["cpu2"] ?? "") {
            let total = b.total - a.total, idle = b.idle - a.idle
            if total > 0 { o.cpuPercent = min(100, max(0, (1 - idle / total) * 100)) }
        }
        if let a = netTotals(s["net1"] ?? ""), let b = netTotals(s["net2"] ?? "") {
            o.receiveBytesPerSecond = max(0, b.rx - a.rx)
            o.transmitBytesPerSecond = max(0, b.tx - a.tx)
        }
        o.disks = disks(s["disk"] ?? "")
        o.lastLogins = (s["last"] ?? "").split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("wtmp begins") && !$0.hasPrefix("btmp begins") }
        return o
    }

    /// `Key:   123 kB` lines.
    static func keyed(_ text: String) -> [String: Int] {
        var result: [String: Int] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let number = parts[1].split(separator: " ").first.flatMap({ Int($0) }) else { continue }
            result[String(parts[0])] = number
        }
        return result
    }

    /// The first line of /proc/stat: everything counted, and the idle part (idle and iowait).
    static func cpuTimes(_ line: String) -> (total: Double, idle: Double)? {
        let fields = line.split(separator: " ").dropFirst().compactMap { Double($0) }
        guard fields.count >= 5 else { return nil }
        return (fields.prefix(8).reduce(0, +), fields[3] + fields[4])
    }

    /// Bytes received and sent over every interface but loopback.
    static func netTotals(_ text: String) -> (rx: Double, tx: Double)? {
        var rx = 0.0, tx = 0.0, any = false
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            guard name != "lo" else { continue }
            let fields = parts[1].split(separator: " ").compactMap { Double($0) }
            guard fields.count >= 9 else { continue }
            rx += fields[0]; tx += fields[8]; any = true
        }
        return any ? (rx, tx) : nil
    }

    /// `df -P -k`, without memory-backed and virtual file systems.
    static func disks(_ text: String) -> [ServerOverview.Disk] {
        var seen = Set<String>()
        return text.split(separator: "\n").dropFirst().compactMap { line in
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count >= 6, let total = Int(f[1]), let used = Int(f[2]), let available = Int(f[3]), total > 0 else { return nil }
            let device = String(f[0]), mount = f[5...].joined(separator: " ")
            let virtual = ["tmpfs", "devtmpfs", "udev", "overlay", "shm", "none", "efivarfs", "squashfs"]
            // The root is always kept: inside a container it is an overlay, and still the disk to watch.
            guard mount == "/" || !virtual.contains(device), mount == "/" || !mount.hasPrefix("/snap/"), mount == "/" || !mount.hasPrefix("/run"), mount == "/" || !mount.hasPrefix("/sys"),
                  mount == "/" || !mount.hasPrefix("/proc"), mount == "/" || !mount.hasPrefix("/dev"), seen.insert(device + mount).inserted else { return nil }
            return ServerOverview.Disk(device: device, mount: mount, totalKB: total, usedKB: used, availableKB: available)
        }
    }

    // MARK: Services, containers, processes, ports

    public static func services(_ text: String) throws -> [SystemdUnit] {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let units = lines.compactMap { line -> SystemdUnit? in
            let f = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true).map(String.init)
            guard f.count >= 4, f[0].contains(".") else { return nil }
            return SystemdUnit(name: f[0], load: f[1], active: f[2], sub: f[3], description: f.count > 4 ? f[4].trimmingCharacters(in: .whitespaces) : "")
        }
        if units.isEmpty {
            throw MonitorError.unavailable(lines.first ?? "systemd is not running here")
        }
        // Failed first, then running ones, then the rest by name.
        return units.sorted {
            func rank(_ u: SystemdUnit) -> Int { u.isFailed ? 0 : (u.isRunning ? 1 : 2) }
            return (rank($0), $0.name) < (rank($1), $1.name)
        }
    }

    public static func containers(_ text: String) throws -> [DockerContainer] {
        let lines = text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        var result: [DockerContainer] = []
        for line in lines {
            let f = line.split(separator: "|", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
            guard f.count == 6 else { throw MonitorError.unavailable(lines.first ?? "Docker did not answer") }
            result.append(DockerContainer(id: f[0], name: f[1], image: f[2], state: f[3], status: f[4], ports: f[5]))
        }
        return result.sorted { ($0.isRunning ? 0 : 1, $0.name) < ($1.isRunning ? 0 : 1, $1.name) }
    }

    public static func processes(_ text: String) throws -> [ProcessRow] {
        let rows = text.split(separator: "\n").compactMap { line -> ProcessRow? in
            let f = line.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true).map(String.init)
            guard f.count == 6, let pid = Int(f[0]), let cpu = Double(f[2]), let memory = Double(f[3]) else { return nil }
            return ProcessRow(pid: pid, user: f[1], cpu: cpu, memory: memory, elapsed: f[4], command: f[5].trimmingCharacters(in: .whitespaces))
        }
        if rows.isEmpty { throw MonitorError.unavailable(text.split(separator: "\n").first.map(String.init) ?? "ps did not answer") }
        return rows
    }

    /// `ss -tln` (with or without `-p`), or the table of `netstat -tln`.
    public static func ports(_ text: String) throws -> [ListeningPort] {
        var result: [String: ListeningPort] = [:]
        for line in text.split(separator: "\n") {
            let f = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            // ss: State Recv-Q Send-Q Local Peer [Process]; netstat: Proto Recv-Q Send-Q Local Foreign State
            let local: String
            if f.count >= 5, f[0] == "LISTEN" { local = f[3] }
            else if f.count >= 6, f[0].hasPrefix("tcp"), f[5] == "LISTEN" { local = f[3] }
            else { continue }
            guard let colon = local.lastIndex(of: ":"), let port = Int(local[local.index(after: colon)...]) else { continue }
            let address = String(local[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            let process = line.range(of: #"\(\("([^"]+)""#, options: .regularExpression).map {
                String(line[$0]).replacingOccurrences(of: "((\"", with: "").replacingOccurrences(of: "\"", with: "")
            }
            let key = "\(port)"
            if result[key] == nil || (result[key]?.process == nil && process != nil) {
                result[key] = ListeningPort(address: address, port: port, process: process)
            }
        }
        if result.isEmpty, text.contains("not found") || text.isEmpty { throw MonitorError.unavailable("ss and netstat are not installed here") }
        return result.values.sorted { $0.port < $1.port }
    }
}
