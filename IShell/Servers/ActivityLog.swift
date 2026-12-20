import Foundation
import IShellSSH
import Observation

/// What this phone did on servers: which server, which action, when, and whether it worked.
/// Names only, never output or anything typed: nothing in it can be a secret.
struct ActivityEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var date = Date()
    var serverId: UUID
    var serverName: String
    var verb: String
    var target: String
    var isContainer: Bool
    var ok: Bool
}

extension ActivityEntry {
    /// What was done, as a word: Start, Stop, Restart, or Ran for a saved command.
    static func verbLabel(_ raw: String) -> String {
        raw == "run" ? String(localized: "quick.ran") : (ServiceVerb(rawValue: raw) ?? .restart).label
    }
}

@MainActor @Observable final class ActivityLog {
    private(set) var entries: [ActivityEntry]
    @ObservationIgnored private let url: URL?

    init() {
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            url = nil
            entries = []
            return
        }
        let directory = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        url = directory.appendingPathComponent("activity-log.json")
        entries = (url.flatMap { try? Data(contentsOf: $0) }).flatMap { try? JSONDecoder().decode([ActivityEntry].self, from: $0) } ?? []
    }

    func record(_ action: ServerAction, on server: Server, ok: Bool) {
        entries.insert(ActivityEntry(
            serverId: server.id, serverName: server.name, verb: action.verb.rawValue,
            target: action.target, isContainer: action.isContainer, ok: ok), at: 0)
        entries = Array(entries.prefix(200))
        guard let url, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    /// A saved command was run and its result shown. Only its name is kept, never the command or what came back.
    func recordRun(named name: String, on server: Server, ok: Bool) {
        entries.insert(ActivityEntry(
            serverId: server.id, serverName: server.name, verb: "run",
            target: name, isContainer: false, ok: ok), at: 0)
        entries = Array(entries.prefix(200))
        guard let url, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    func clear() {
        entries = []
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }

    func recent(for server: Server.ID, limit: Int = 5) -> [ActivityEntry] {
        Array(entries.lazy.filter { $0.serverId == server }.prefix(limit))
    }
}
