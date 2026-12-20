import Foundation

/// The commands the app runs on a server to look at it. All are fixed text:
/// none uses `sudo`, none writes anything, and what a person types (a unit
/// name, a search) is checked here before it goes anywhere near a shell.
public enum MonitorCommands {
    /// One round trip for the overview. The two samples of the CPU and network
    /// counters are a second apart.
    public static let overview = """
    echo @@host; hostname 2>/dev/null
    echo @@os; (. /etc/os-release 2>/dev/null; echo "$PRETTY_NAME")
    echo @@kernel; uname -sr 2>/dev/null
    echo @@uptime; cat /proc/uptime 2>/dev/null
    echo @@load; cat /proc/loadavg 2>/dev/null
    echo @@cpus; (nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo 2>/dev/null)
    echo @@mem; grep -E '^(MemTotal|MemAvailable|SwapTotal|SwapFree):' /proc/meminfo 2>/dev/null
    echo @@cpu1; head -n 1 /proc/stat 2>/dev/null
    echo @@net1; cat /proc/net/dev 2>/dev/null
    sleep 1
    echo @@cpu2; head -n 1 /proc/stat 2>/dev/null
    echo @@net2; cat /proc/net/dev 2>/dev/null
    echo @@disk; df -P -k 2>/dev/null
    echo @@last; (last -n 5 -w 2>/dev/null | head -n 5)
    """

    public static let services = "systemctl list-units --type=service --all --no-legend --no-pager --plain --full 2>&1"
    public static let containers = "docker ps -a --format '{{.ID}}|{{.Names}}|{{.Image}}|{{.State}}|{{.Status}}|{{.Ports}}' 2>&1"
    public static let processes = "ps -eo pid=,user=,pcpu=,pmem=,etime=,comm= --sort=-pcpu 2>&1 | head -n 20"
    public static let ports = "(ss -tlnpH 2>/dev/null || ss -tlnH 2>/dev/null || netstat -tln 2>/dev/null)"

    public enum Priority: String, CaseIterable, Sendable {
        case all, warning, error
        var flag: String {
            switch self {
            case .all: ""
            case .warning: " -p warning"
            case .error: " -p err"
            }
        }
    }

    /// `journalctl` for the whole system or one unit. Nil when the unit name is not a plain one.
    public static func journal(unit: String? = nil, priority: Priority = .all, lines: Int = 200) -> String? {
        var command = "journalctl -n \(min(max(lines, 10), 1000)) --no-pager -o short-iso\(priority.flag)"
        if let unit {
            guard isUnitName(unit) else { return nil }
            command += " -u " + quote(unit)
        }
        return command + " 2>&1"
    }

    /// systemd unit names: letters, digits and `@ . _ : -` only, never starting with a dash.
    public static func isUnitName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 256, name.first != "-" else { return false }
        return name.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "@._:-".unicodeScalars.contains($0)) }
    }

    /// Single-quotes text for a POSIX shell.
    public static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
