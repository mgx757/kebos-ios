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
    @ObservationIgnored private let file: ListFile<ActivityEntry>?

    init() {
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            file = nil
            entries = []
            return
        }
        let file = ListFile<ActivityEntry>(name: "activity-log.json")
        self.file = file
        entries = file.load()
    }

    /// Reads the list again if it couldn't be read when the app started.
    func reloadIfNeeded() {
        if let file, !file.isLoaded { entries = file.load() }
    }

    func record(_ action: ServerAction, on server: Server, ok: Bool) {
        entries.insert(ActivityEntry(
            serverId: server.id, serverName: server.name, verb: action.verb.rawValue,
            target: action.target, isContainer: action.isContainer, ok: ok), at: 0)
        entries = Array(entries.prefix(200))
        file?.save(entries)
    }

    /// A saved command was run and its result shown. Only its name is kept, never the command or what came back.
    func recordRun(named name: String, on server: Server, ok: Bool) {
        entries.insert(ActivityEntry(
            serverId: server.id, serverName: server.name, verb: "run",
            target: name, isContainer: false, ok: ok), at: 0)
        entries = Array(entries.prefix(200))
        file?.save(entries)
    }

    func clear() {
        entries = []
        file?.save(entries)
    }

    func recent(for server: Server.ID, limit: Int = 5) -> [ActivityEntry] {
        Array(entries.lazy.filter { $0.serverId == server }.prefix(limit))
    }
}
