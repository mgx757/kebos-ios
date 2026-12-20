import Foundation

/// A command saved to run again: in a terminal, or on its own with the result shown.
public struct QuickCommand: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var command: String
    /// The one server it belongs to; nil means every server.
    public var serverId: UUID?
    /// In a terminal: press Return after typing it. Off, the command is typed and waits for the person.
    public var pressReturn: Bool

    public init(id: UUID = UUID(), name: String, command: String, serverId: UUID? = nil, pressReturn: Bool = true) {
        self.id = id
        self.name = name
        self.command = command
        self.serverId = serverId
        self.pressReturn = pressReturn
    }

    /// The text without the lines and blanks around it; what is typed and what is run.
    public var text: String {
        command.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A name and a command that is not empty and holds no control character a terminal would act on
    /// (Escape, Backspace, Return in the middle, NUL ...). Tabs and line breaks are fine.
    public var isValid: Bool {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, !text.isEmpty else { return false }
        return !text.unicodeScalars.contains { $0.value < 0x20 && $0 != "\t" && $0 != "\n" || $0.value == 0x7F }
    }

    /// What goes to a terminal. Lines are joined with Return, as if they were typed one by one.
    public var terminalBytes: Data {
        var out = text.replacingOccurrences(of: "\n", with: "\r")
        if pressReturn { out += "\r" }
        return Data(out.utf8)
    }

    /// Whether it belongs on the list of this server.
    public func applies(to server: UUID) -> Bool { serverId == nil || serverId == server }

    /// Starting points: read-only, so adding them is safe.
    public static let starters: [(name: String, command: String)] = [
        ("Disk space", "df -h"),
        ("Memory", "free -h"),
        ("Who is logged in", "w"),
        ("Docker containers", "docker ps -a"),
        ("Failed services", "systemctl --failed --no-pager"),
        ("Recent errors", "journalctl -p err -n 50 --no-pager"),
        ("Listening ports", "ss -tlnp"),
    ]
}
