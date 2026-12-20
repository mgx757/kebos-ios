import Foundation
import IShellSSH
import Observation

/// The commands saved on this phone, in a file in Application Support. Nothing secret belongs in one:
/// the editor says so, and the file is protected while the phone is locked.
@MainActor @Observable final class QuickCommandStore {
    private(set) var commands: [QuickCommand]
    @ObservationIgnored private let url: URL?

    init() {
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            url = nil
            commands = QuickCommand.starters.prefix(4).map { QuickCommand(name: $0.name, command: $0.command) }
            return
        }
        let directory = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        url = directory.appendingPathComponent("quick-commands.json")
        commands = (url.flatMap { try? Data(contentsOf: $0) }).flatMap { try? JSONDecoder().decode([QuickCommand].self, from: $0) } ?? []
    }

    func commands(for server: Server.ID) -> [QuickCommand] { commands.filter { $0.applies(to: server) } }

    func save(_ command: QuickCommand) {
        guard command.isValid else { return }
        if let index = commands.firstIndex(where: { $0.id == command.id }) {
            commands[index] = command
        } else {
            commands.append(command)
        }
        persist()
    }

    func remove(_ id: QuickCommand.ID) {
        commands.removeAll { $0.id == id }
        persist()
    }

    /// A server was deleted: what was only for it goes too.
    func removeAll(for server: Server.ID) {
        commands.removeAll { $0.serverId == server }
        persist()
    }

    /// The read-only starting points, for commands not yet on the list.
    func addStarters(for server: Server.ID?) {
        let known = Set(commands.filter { $0.applies(to: server ?? UUID()) || $0.serverId == nil }.map(\.command))
        for starter in QuickCommand.starters where !known.contains(starter.command) {
            commands.append(QuickCommand(name: starter.name, command: starter.command, serverId: server))
        }
        persist()
    }

    private func persist() {
        guard let url, let data = try? JSONEncoder().encode(commands) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }
}
