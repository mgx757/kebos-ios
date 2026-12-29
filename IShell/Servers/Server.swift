import Foundation
import IShellSSH
import Observation

/// A server the phone logs in to over SSH. Holds nothing secret: keys and
/// passwords are in the Keychain (`ServerSecrets`), found by `id`.
struct Server: Codable, Identifiable, Equatable {
    enum Auth: String, Codable {
        /// A P-256 key made inside the Secure Enclave; each login asks for Face ID.
        case secureEnclave
        /// A P-256 key in the Keychain: the simulator has no Secure Enclave, and a P-256 key can be imported.
        case software
        /// An imported Ed25519 key, in the Keychain behind Face ID.
        case ed25519
        case password
    }

    var id = UUID()
    var name: String
    var host: String
    var port = 22
    var user: String
    var auth: Auth
    /// The `authorized_keys` line of our key, to show again; nil for a password.
    var publicKey: String?
    /// The server's key as first seen (SHA-256). A different one later is a hard stop.
    var pinnedKey: String?
    var pinnedAlgorithm: String?
    /// How much the app may do on this server by itself: 1 watch, 2 services, 3 everything.
    /// Kept now, enforced when those actions exist; a terminal is always the whole account.
    var level = 1
    var createdAt = Date()

    var controlLevel: ControlLevel { ControlLevel(rawValue: level) ?? .watch }
    var address: String { port == 22 ? host : "\(host):\(port)" }
    var login: String { "\(user)@\(address)" }
}

/// One of the app's lists, as a JSON file in Application Support. A file that is there but can't be
/// read must never be replaced by the empty list the app then starts with.
@MainActor final class ListFile<Item: Codable> {
    private let url: URL
    /// The file was read, or there is none. Until then nothing is written.
    private(set) var isLoaded = false

    init(name: String, directory: URL? = nil) {
        let folder = directory ?? (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        url = folder.appendingPathComponent(name)
    }

    func load() -> [Item] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            isLoaded = true
            return []
        } catch {
            // Still protected, because the phone hasn't been unlocked: read again later.
            return []
        }
        if let items = try? JSONDecoder().decode([Item].self, from: data) {
            isLoaded = true
            return items
        }
        // Damaged, or from a newer version: keep it beside the new one.
        let kept = url.appendingPathExtension("unreadable")
        try? FileManager.default.removeItem(at: kept)
        isLoaded = (try? FileManager.default.moveItem(at: url, to: kept)) != nil
        return []
    }

    func save(_ items: [Item]) {
        guard isLoaded, let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }
}

/// The list of servers, in a file in Application Support.
@MainActor @Observable final class ServerStore {
    private(set) var servers: [Server]
    @ObservationIgnored private let file: ListFile<Server>?

    /// The real list. `-demo` shows made-up servers and never touches the disk.
    init() {
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            file = nil
            servers = Self.demo
            return
        }
        let file = ListFile<Server>(name: "server-list.json")
        self.file = file
        servers = file.load()
    }

    /// For tests: a store in a given folder.
    init(directory: URL) {
        let file = ListFile<Server>(name: "server-list.json", directory: directory)
        self.file = file
        servers = file.load()
    }

    /// Reads the list again if it couldn't be read when the app started.
    func reloadIfNeeded() {
        if let file, !file.isLoaded { servers = file.load() }
    }

    func server(_ id: Server.ID) -> Server? { servers.first { $0.id == id } }

    func add(_ server: Server) {
        servers.append(server)
        save()
    }

    func update(_ server: Server) {
        guard let index = servers.firstIndex(where: { $0.id == server.id }) else { return }
        servers[index] = server
        save()
    }

    func remove(_ id: Server.ID) {
        servers.removeAll { $0.id == id }
        ServerSecrets.delete(for: id)
        save()
    }

    private func save() {
        file?.save(servers)
    }

    private static var demo: [Server] {
        [
            Server(name: "web-1", host: "web-1.example.com", user: "deploy", auth: .secureEnclave,
                   publicKey: "ecdsa-sha2-nistp256 AAAA… iShell", pinnedKey: "SHA256:demo", pinnedAlgorithm: "ssh-ed25519"),
            Server(name: "db", host: "10.0.0.12", port: 2222, user: "ops", auth: .ed25519,
                   pinnedKey: "SHA256:demo", pinnedAlgorithm: "ssh-ed25519"),
            Server(name: "staging", host: "staging.example.com", user: "root", auth: .password),
        ]
    }
}
