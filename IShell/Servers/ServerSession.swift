import Foundation
import IShellSSH
import Observation

/// One login to one server and the terminal on it. The screens watch `state`.
@MainActor @Observable final class ServerSession {
    enum State: Equatable {
        case idle
        case connecting
        /// Waiting for the person to accept or refuse a server never seen.
        case askingHostKey
        case connected
        case failed(Problem)
    }

    /// What went wrong, in terms the screens have words for.
    enum Problem: Equatable {
        case hostKeyChanged(expected: String, got: String)
        case hostKeyRejected
        case loginRefused
        case noCommonAlgorithm
        case keyUnavailable
        case faceIDCancelled
        case unreachable(String)
        case closed
    }

    struct HostKeyRequest: Equatable {
        let algorithm: String
        let fingerprint: String
    }

    private(set) var state: State = .idle
    private(set) var hostKeyRequest: HostKeyRequest?
    private(set) var server: Server
    /// The shell ended (the program exited or the connection dropped).
    private(set) var shellEnded = false

    @ObservationIgnored private let store: ServerStore
    @ObservationIgnored private var client: SSHClient?
    @ObservationIgnored private var shell: ShellSession?
    @ObservationIgnored private var answer: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var reader: Task<Void, Never>?

    init(server: Server, store: ServerStore) {
        self.server = server
        self.store = store
    }

    var isConnected: Bool { state == .connected && (client?.isOpen ?? false) }

    // MARK: Connecting

    func connect() async {
        guard state != .connecting, state != .askingHostKey else { return }
        state = .connecting
        let server = server
        let credential: SSHCredential
        do {
            // Face ID may appear here (and again for a Secure Enclave key when the login signs).
            credential = try await Task.detached { try ServerKeys.credential(for: server) }.value
        } catch ServerSecrets.Failure.cancelled {
            state = .failed(.faceIDCancelled)
            return
        } catch {
            state = .failed(.keyUnavailable)
            return
        }
        do {
            let client = try await SSHClient.connect(
                host: server.host, port: server.port, user: server.user, credential: credential,
                trust: HostTrust(pinned: server.pinnedKey), approval: Ask(owner: self))
            self.client = client
            if server.pinnedKey == nil {
                self.server.pinnedKey = client.fingerprint
                self.server.pinnedAlgorithm = client.algorithm
                store.update(self.server)
            }
            state = .connected
        } catch let failure as SSHFailure {
            state = .failed(Self.problem(failure))
        } catch {
            state = .failed(.unreachable("\(error)"))
        }
    }

    /// The answer to the host key question.
    func decide(_ accept: Bool) {
        hostKeyRequest = nil
        answer?.resume(returning: accept)
        answer = nil
        if state == .askingHostKey { state = .connecting }
    }

    fileprivate func ask(algorithm: String, fingerprint: String) async -> Bool {
        hostKeyRequest = HostKeyRequest(algorithm: algorithm, fingerprint: fingerprint)
        state = .askingHostKey
        return await withCheckedContinuation { answer = $0 }
    }

    func setLevel(_ level: ControlLevel) {
        server.level = level.rawValue
        store.update(server)
    }

    /// Forget the pinned key, after the person confirmed they meant to (the server was reinstalled).
    func forgetPinnedKey() {
        server.pinnedKey = nil
        server.pinnedAlgorithm = nil
        store.update(server)
        if case .failed(.hostKeyChanged) = state { state = .idle }
    }

    // MARK: The terminal

    /// Opens the shell and feeds what it prints to `sink`. One at a time: an earlier one ends.
    /// Keep what it returns, to end that shell with `closeShell`.
    func openShell(cols: Int, rows: Int, sink: @escaping @MainActor (Data) -> Void) async -> ShellSession? {
        guard let client else { return nil }
        if let shell { closeShell(shell) }
        shellEnded = false
        do {
            let opened = try await client.openShell(cols: cols, rows: rows)
            // Another screen opened one meanwhile.
            if let shell { closeShell(shell) }
            shell = opened
            reader = Task { [weak self] in
                for await chunk in opened.output { sink(chunk) }
                // Not when it was closed here, or replaced by a newer one.
                if let self, self.shell === opened { self.shellEnded = true }
            }
            return opened
        } catch {
            shellEnded = true
            return nil
        }
    }

    /// Ends a shell and keeps the login. A newer shell is not touched.
    func closeShell(_ old: ShellSession) {
        if shell === old {
            reader?.cancel()
            reader = nil
            shell = nil
        }
        old.close()
    }

    /// Runs something on the connection, for the monitor. Fails if there is none.
    func withClient<T>(_ body: (SSHClient) async throws -> T) async throws -> T {
        guard let client, client.isOpen else { throw SSHFailure.closed(nil) }
        return try await body(client)
    }

    func type(_ bytes: Data) { shell?.write(bytes) }
    func resize(cols: Int, rows: Int) { shell?.resize(cols: cols, rows: rows) }

    func disconnect() {
        reader?.cancel()
        shell?.close()
        shell = nil
        let client = client
        self.client = nil
        Task { await client?.close() }
        if state == .connected { state = .idle }
    }

    private static func problem(_ failure: SSHFailure) -> Problem {
        switch failure {
        case let .hostKeyChanged(expected, got): .hostKeyChanged(expected: expected, got: got)
        case .hostKeyRejected: .hostKeyRejected
        case .loginRefused: .loginRefused
        case .noCommonAlgorithm: .noCommonAlgorithm
        case .keyUnavailable: .keyUnavailable
        case let .unreachable(why): .unreachable(why)
        case .closed: .closed
        }
    }

    /// Passes the question to the screen.
    private struct Ask: HostKeyApproval {
        let owner: ServerSession
        func approve(host: String, port: Int, algorithm: String, fingerprint: String) async -> Bool {
            await owner.ask(algorithm: algorithm, fingerprint: fingerprint)
        }
    }
}
