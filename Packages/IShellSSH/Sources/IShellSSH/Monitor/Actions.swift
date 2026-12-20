import Foundation

/// How far the app may go on a server by itself, set per server on the phone.
/// A terminal is not limited by this: it is the whole account.
public enum ControlLevel: Int, Codable, Comparable, Sendable, CaseIterable {
    /// Look only. The default.
    case watch = 1
    /// Start, stop and restart services and containers.
    case services = 2
    // 3 (files, firewall, updates) is for later.

    public static func < (a: ControlLevel, b: ControlLevel) -> Bool { a.rawValue < b.rawValue }
}

public enum ServiceVerb: String, CaseIterable, Sendable { case start, stop, restart }

/// Something the phone asks a server to do. Each is one fixed command with
/// names that were checked; nothing else can be built.
public enum ServerAction: Equatable, Sendable, Hashable {
    case service(String, ServiceVerb)
    case container(String, ServiceVerb)

    public var level: ControlLevel { .services }
    public var verb: ServiceVerb { switch self { case let .service(_, v), let .container(_, v): v } }
    public var target: String { switch self { case let .service(n, _), let .container(n, _): n } }
    public var isContainer: Bool { if case .container = self { true } else { false } }
    /// Stopping can take something down; restarting drops its connections for a moment.
    public var isDisruptive: Bool { verb != .start }

    /// Docker names and ids: letters, digits and `_ . -`, not starting with a symbol.
    public static func isContainerName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 128, let first = name.unicodeScalars.first,
              first.isASCII, CharacterSet.alphanumerics.contains(first) else { return false }
        return name.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "_.-".unicodeScalars.contains($0)) }
    }

    public var isValid: Bool {
        switch self {
        case let .service(name, _): MonitorCommands.isUnitName(name)
        case let .container(name, _): Self.isContainerName(name)
        }
    }

    /// The command, or nil when a name is not a plain one. `sudo -n` never asks for a password
    /// (it fails instead), and only `systemctl` needs it, only when the user is not root.
    public func command(sudo: Bool) -> String? {
        guard isValid else { return nil }
        switch self {
        case let .service(name, verb):
            return (sudo ? "sudo -n " : "") + "systemctl \(verb.rawValue) \(MonitorCommands.quote(name)) 2>&1"
        case let .container(name, verb):
            return "docker \(verb.rawValue) \(MonitorCommands.quote(name)) 2>&1"
        }
    }
}

public struct ActionResult: Equatable, Sendable {
    public var status: Int?
    public var output: String
    public init(status: Int?, output: String) { self.status = status; self.output = output }
    public var ok: Bool { status == 0 }
    /// `sudo -n` refused because it needs a password.
    public var needsPassword: Bool { output.contains("a password is required") || output.contains("a terminal is required") }
    public var noSudo: Bool { output.contains("sudo: not found") || output.contains("sudo: command not found") }
}

public enum ActionError: Error, Equatable, Sendable {
    /// The server's control level is lower than the action needs.
    case levelTooLow(needed: ControlLevel)
    case invalid
}

extension SSHClient {
    /// Does it, if the level allows. The level is checked here as well as on the screen,
    /// so no screen can forget to.
    public func perform(_ action: ServerAction, level: ControlLevel, sudo: Bool) async throws -> ActionResult {
        guard level >= action.level else { throw ActionError.levelTooLow(needed: action.level) }
        guard let command = action.command(sudo: sudo) else { throw ActionError.invalid }
        let result = try await run(command, maxBytes: 16 * 1024)
        return ActionResult(status: result.status, output: result.text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
