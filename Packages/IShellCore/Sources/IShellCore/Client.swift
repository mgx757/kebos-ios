import Foundation

/// The network under a `Client`: a stream of bytes to and from the PC. The app
/// provides one over TLS with the certificate pinned; tests provide a pipe.
public protocol Transport: Sendable {
    func send(_ data: Data) async throws
    /// The next bytes to arrive, possibly part of a frame. Throws when the
    /// connection has ended.
    func receive() async throws -> Data
    func close()
}

/// The phone's key. The real one lives in the Secure Enclave and asks for
/// Face ID when it signs.
public protocol DeviceKey: Sendable {
    /// 65 bytes: `04 ‖ X ‖ Y`.
    var publicKey: Data { get }
    /// 64 bytes: `r ‖ s`, a signature of SHA-256 of `message`.
    func sign(_ message: Data) async throws -> Data
}

public enum ClientError: Error, Equatable {
    /// The connection ended.
    case closed
    /// The PC answered with an `error`.
    case refused(WireCode, String)
    /// Bytes that are not a frame or a message of this version.
    case badMessage
    /// A message that doesn't belong at this step.
    case unexpected(String)
    /// The PC doesn't speak version 1.
    case unsupportedProtocol
    /// The key or a parameter could not be put into a signature.
    case cannotSign
    /// The key did not sign: Face ID was cancelled, or the key is gone.
    case signingFailed
}

/// One connection to OLUZA Shell: the handshake, pairing, sign-in, and then the
/// messages both ways. It never touches the network itself, only its
/// `Transport`.
public actor Client {
    private let transport: Transport
    private let appVersion: String
    private var buffer = FrameBuffer(limit: Limits.preAuthFrame)
    private var nextId: UInt64 = 1
    private var connection = Data()
    private var deviceBytes = Data()
    /// The counter of the last signed action; the PC wants each one higher.
    private var counter: UInt64 = 0
    /// Whether the PC lets this phone answer agents, as it said at sign-in.
    public private(set) var mayAnswerAgents = false

    public init(transport: Transport, appVersion: String) {
        self.transport = transport
        self.appVersion = appVersion
    }

    // MARK: Pairing and sign-in

    /// Pairs this phone with the PC that showed `invite`, then returns the id
    /// the PC gave it. `onCode` gets the six digits the PC shows too, for the
    /// user to compare before pressing Allow there. The PC ends the connection
    /// after this, and the phone connects again and signs in.
    public func pair(
        invite: PairingInvite, deviceName: String, key: DeviceKey,
        onCode: @Sendable (String) -> Void
    ) async throws -> String {
        let challenge = try await handshake()
        guard
            let transcript = Transcript.pair(
                cert: invite.certSha256, connection: challenge.connection,
                token: invite.token, publicKey: key.publicKey)
        else { throw ClientError.cannotSign }
        let signature = try await Self.sign(transcript, with: key)
        try await send(
            .pair(Pair(token: invite.token, publicKey: key.publicKey,
                       deviceName: deviceName, signature: signature)))
        guard case let .pairPending(pending) = try await next().body else {
            throw ClientError.unexpected("pairPending")
        }
        onCode(pending.code)
        guard case let .paired(paired) = try await next().body else {
            throw ClientError.unexpected("paired")
        }
        return paired.deviceId
    }

    /// Signs, and tells a signature that wasn't made from a connection that ended.
    private static func sign(_ message: Data, with key: DeviceKey) async throws -> Data {
        do { return try await key.sign(message) } catch { throw ClientError.signingFailed }
    }

    /// Signs in as a phone that was paired before. Returns the tiers it holds.
    public func signIn(deviceId: String, certSha256: Data, key: DeviceKey) async throws -> [Tier] {
        guard let device = Hex.decode(deviceId), device.count == 16 else {
            throw ClientError.cannotSign
        }
        let challenge = try await handshake()
        deviceBytes = device
        let transcript = Transcript.auth(
            cert: certSha256, connection: challenge.connection,
            nonce: challenge.nonce, device: device)
        try await send(.auth(Auth(deviceId: deviceId, signature: try await Self.sign(transcript, with: key))))
        guard case let .ready(ready) = try await next().body else {
            throw ClientError.unexpected("ready")
        }
        buffer.limit = Limits.maxFrame
        mayAnswerAgents = ready.approvals
        return ready.tiers
    }

    /// Asks the PC for a write window on `session`: signs this device, this
    /// connection, the next counter and the session with `key` (Face ID, for a
    /// Secure Enclave key), and sends it. The PC answers with `input.window` or
    /// an `error`; the id returned is the one that answer repeats.
    public func openInput(session: String, key: DeviceKey) async throws -> UInt64 {
        guard !deviceBytes.isEmpty, !connection.isEmpty else { throw ClientError.cannotSign }
        let next = counter + 1
        guard next <= Limits.maxCounter,
              let transcript = Transcript.action(
                  device: deviceBytes, connection: connection, counter: next,
                  code: .inputOpen, parameters: [session])
        else { throw ClientError.cannotSign }
        // The counter is spent even if the signing fails or is cancelled: a
        // number the PC never saw does no harm, and one it saw is never reused.
        counter = next
        let signature = try await key.sign(transcript)
        return try await send(.inputOpen(InputOpen(sessionId: session, counter: next, signature: signature)))
    }

    /// Asks the PC to open a new terminal: signs this device, this connection and the next
    /// counter with `key` (Face ID, for a Secure Enclave key), with no parameters. The PC
    /// answers with `session.created` or an `error`; the id returned is the one that
    /// answer repeats.
    public func createSession(key: DeviceKey) async throws -> UInt64 {
        guard !deviceBytes.isEmpty, !connection.isEmpty else { throw ClientError.cannotSign }
        let next = counter + 1
        guard next <= Limits.maxCounter,
              let transcript = Transcript.action(
                  device: deviceBytes, connection: connection, counter: next,
                  code: .sessionCreate, parameters: [])
        else { throw ClientError.cannotSign }
        counter = next
        let signature = try await key.sign(transcript)
        return try await send(.sessionCreate(SessionCreate(counter: next, signature: signature)))
    }

    /// What the phone may do to a project. Never edit, add or remove one.
    public enum ProjectActionKind: Sendable {
        case start, stop, restart

        var code: Transcript.ActionCode {
            switch self {
            case .start: return .projectStart
            case .stop: return .projectStop
            case .restart: return .projectRestart
            }
        }
    }

    /// Starts, stops or restarts a project: signs this device, this connection, the next
    /// counter and the project with `key` (Face ID, for a Secure Enclave key). The PC
    /// answers with the `event` for the project's new state, or an `error`; the id
    /// returned is the one that answer repeats.
    public func projectAction(_ kind: ProjectActionKind, project: String, key: DeviceKey) async throws -> UInt64 {
        let (counter, signature) = try await sign(kind.code, parameters: [project], key: key)
        let action = ProjectAction(projectId: project, counter: counter, signature: signature)
        switch kind {
        case .start: return try await send(.projectStart(action))
        case .stop: return try await send(.projectStop(action))
        case .restart: return try await send(.projectRestart(action))
        }
    }

    /// Asks which runs of a project have a log. No signature; answered by `logs`.
    public func listLogs(project: String) async throws -> UInt64 {
        try await send(.logsList(LogsList(projectId: project)))
    }

    /// Asks for a piece of a run's log, signed for this project and this log. Answered by
    /// `logChunk` or an `error`.
    public func readLog(project: String, log: String, offset: UInt64, length: UInt32, key: DeviceKey) async throws -> UInt64 {
        guard (1 ... LogPieces.maxChunk).contains(length) else { throw ClientError.cannotSign }
        let (counter, signature) = try await sign(.logsRead, parameters: [project, log], key: key)
        return try await send(.logsRead(LogsRead(
            projectId: project, logId: log, offset: offset, length: length,
            counter: counter, signature: signature)))
    }

    /// Allows an agent's request once, or denies it: signs every field of `approval` as it
    /// was received and shown (Face ID, for a Secure Enclave key). Only an
    /// `approval.closed` that repeats the id returned means that the answer counted.
    public func answer(_ approval: Approval, allow: Bool, key: DeviceKey) async throws -> UInt64 {
        let (counter, signature) = try await sign(
            allow ? .approvalAllow : .approvalDeny, parameters: approval.parameters, key: key)
        let answer = ApprovalAnswer(approvalId: approval.approvalId, counter: counter, signature: signature)
        return try await send(allow ? .approvalAllow(answer) : .approvalDeny(answer))
    }

    /// Signs one action with the next counter. The counter is spent even if the signing
    /// fails or is cancelled.
    private func sign(_ code: Transcript.ActionCode, parameters: [String], key: DeviceKey) async throws -> (UInt64, Data) {
        guard !deviceBytes.isEmpty, !connection.isEmpty else { throw ClientError.cannotSign }
        let next = counter + 1
        guard next <= Limits.maxCounter,
              let transcript = Transcript.action(
                  device: deviceBytes, connection: connection, counter: next,
                  code: code, parameters: parameters)
        else { throw ClientError.cannotSign }
        counter = next
        return (next, try await key.sign(transcript))
    }

    /// The connection label that signed actions must carry.
    public var connectionLabel: Data { connection }

    // MARK: After sign-in

    /// Sends a message and returns the id it carries, which the PC's reply
    /// repeats.
    @discardableResult
    public func send(_ body: Body) async throws -> UInt64 {
        let id = nextId
        nextId += 1
        try await transport.send(Wire.frame(Envelope(id: id, body: body)))
        return id
    }

    /// The next message from the PC, `error` included. A `ping` is answered
    /// with a `pong` and not returned.
    public func receive() async throws -> Envelope {
        while true {
            let envelope = try await read()
            if case .ping = envelope.body {
                try await transport.send(Wire.frame(Envelope(id: envelope.id, body: .pong)))
                continue
            }
            return envelope
        }
    }

    public func close() {
        transport.close()
    }

    // MARK: Inside

    private func handshake() async throws -> Challenge {
        try await send(.hello(Hello(app: "ishell", appVersion: appVersion)))
        guard case let .hello(hello) = try await next().body else {
            throw ClientError.unexpected("hello")
        }
        guard hello.protocol.contains(Limits.version) else { throw ClientError.unsupportedProtocol }
        guard case let .challenge(challenge) = try await next().body else {
            throw ClientError.unexpected("challenge")
        }
        connection = challenge.connection
        return challenge
    }

    /// The next message, where an `error` from the PC is thrown.
    private func next() async throws -> Envelope {
        let envelope = try await read()
        if case let .error(error) = envelope.body {
            throw ClientError.refused(error.code, error.message)
        }
        return envelope
    }

    private func read() async throws -> Envelope {
        while true {
            let payload: Data?
            do {
                payload = try buffer.next()
            } catch {
                throw ClientError.badMessage
            }
            if let payload {
                switch Wire.parse(payload) {
                case let .message(envelope): return envelope
                case .invalid, .unsupportedVersion: throw ClientError.badMessage
                case .unknownType: continue  // a later PC may know more
                }
            } else {
                buffer.append(try await transport.receive())
            }
        }
    }
}
