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

/// The list of servers, in a file in Application Support.
@MainActor @Observable final class ServerStore {
    private(set) var servers: [Server]
    @ObservationIgnored private let url: URL?

    /// The real list. `-demo` shows made-up servers and never touches the disk.
    init() {
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            url = nil
            servers = Self.demo
            return
        }
        let directory = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        url = directory.appendingPathComponent("server-list.json")
        servers = (url.flatMap { try? Data(contentsOf: $0) }).flatMap { try? JSONDecoder().decode([Server].self, from: $0) } ?? []
    }

    /// For tests: a store in a given folder.
    init(directory: URL) {
        url = directory.appendingPathComponent("server-list.json")
        servers = (url.flatMap { try? Data(contentsOf: $0) }).flatMap { try? JSONDecoder().decode([Server].self, from: $0) } ?? []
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
        guard let url, let data = try? JSONEncoder().encode(servers) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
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
