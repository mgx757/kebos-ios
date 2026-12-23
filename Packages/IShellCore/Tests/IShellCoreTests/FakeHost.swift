import Foundation
@testable import IShellCore

/// One end of an in-memory connection.
final class PipeEnd: Transport, @unchecked Sendable {
    private let outgoing: AsyncStream<Data>.Continuation
    private var incoming: AsyncStream<Data>.Iterator

    init(outgoing: AsyncStream<Data>.Continuation, incoming: AsyncStream<Data>) {
        self.outgoing = outgoing
        self.incoming = incoming.makeAsyncIterator()
    }

    static func pair() -> (PipeEnd, PipeEnd) {
        let (aToB, aToBIn) = AsyncStream.makeStream(of: Data.self)
        let (bToA, bToAIn) = AsyncStream.makeStream(of: Data.self)
        return (PipeEnd(outgoing: aToBIn, incoming: bToA), PipeEnd(outgoing: bToAIn, incoming: aToB))
    }

    func send(_ data: Data) async throws { outgoing.yield(data) }

    func receive() async throws -> Data {
        guard let data = await incoming.next() else { throw ClientError.closed }
        return data
    }

    func close() { outgoing.finish() }
}

/// What the PC does, written from the specification and checked with the
/// same signature code the phone uses.
final class FakeHost: @unchecked Sendable {
    enum Mode {
        case normal
        case refusePairing
        case speakVersion(UInt64)
        case oversizeBeforeSignIn
        /// Holds the `terminalWrite` tier and checks `input.open` like the PC does.
        case typing
        /// Also holds `terminalCreate` and checks `session.create` like the PC does.
        case creating
        /// Holds the `actions` tier and checks project actions and `logs.read` like the PC does.
        case acting
        /// Signs the phone in with these tiers.
        case holding([Tier])
        /// Holds the `approvals` tier, shows this request and checks the answer like the PC does.
        case asking(Approval)
    }

    let cert = Data(repeating: 0xcd, count: 32)
    let connection = Data(repeating: 0xa0, count: 16)
    let nonce = Data(repeating: 0x05, count: 32)
    let deviceId = "00112233445566778899aabbccddeeff"
    let token = "AbCdEfGhIjKlMnOp-_12"
    var mode = Mode.normal
    var knownKey: Data?
    private let end: PipeEnd
    private var buffer: FrameBuffer
    private(set) var sawSignIn = false
    private(set) var lastCounter: UInt64 = 0
    /// The sessions a good `input.open` was accepted for.
    private(set) var opened: [String] = []
    /// How many terminals a good `session.create` was accepted for.
    private(set) var created = 0
    /// What was done to projects: (type, project) of every good signed action.
    private(set) var done: [(String, String)] = []
    /// The answers that counted: (approval, allowed).
    private(set) var answers: [(String, Bool)] = []
    /// What the PC is about to run, when it is not what it sent.
    var aboutToRun: Approval?
    /// What a good `logs.read` asked for: (project, log, offset).
    private(set) var logReads: [(String, String, UInt64)] = []

    init(end: PipeEnd, mode: Mode = .normal, knownKey: Data? = nil) {
        self.end = end
        self.mode = mode
        self.knownKey = knownKey
        buffer = FrameBuffer(limit: Limits.maxFrame)
    }

    func send(_ body: Body, id: UInt64 = 0) async throws {
        try await end.send(Wire.frame(Envelope(id: id, body: body)))
    }

    func read() async throws -> Envelope {
        while true {
            if let payload = try buffer.next() {
                guard case let .message(envelope) = Wire.parse(payload, strict: true) else {
                    throw ClientError.badMessage
                }
                return envelope
            }
            buffer.append(try await end.receive())
        }
    }

    func error(_ code: WireCode, _ message: String) async throws {
        try await send(.error(WireError(code: code, message: message)))
    }

    /// Runs one connection to its end.
    func run() async {
        do { try await serve() } catch { end.close() }
    }

    private func serve() async throws {
        guard case .hello = try await read().body else { return }
        if case let .speakVersion(version) = mode {
            try await send(.hello(Hello(app: "kebos-shell", appVersion: "1.9.0", protocol: [version])))
            return
        }
        try await send(.hello(Hello(app: "kebos-shell", appVersion: "1.9.0")))
        if case .oversizeBeforeSignIn = mode {
            // A frame of 5,000 bytes before the phone is signed in.
            var frame = Data([0x88, 0x13, 0, 0])
            frame.append(Data(repeating: 0x20, count: 5000))
            try await end.send(frame)
            return
        }
        try await send(.challenge(Challenge(nonce: nonce, connection: connection)))
        let message = try await read()
        switch message.body {
        case let .pair(pair):
            if case .refusePairing = mode {
                try await error(.permissionDenied, "The pairing was not allowed.")
                return
            }
            let signed = Transcript.pair(
                cert: cert, connection: connection, token: pair.token, publicKey: pair.publicKey)
            guard pair.token == token, let signed,
                  Signature.verify(publicKey: pair.publicKey, message: signed, signature: pair.signature)
            else {
                try await error(.permissionDenied, "The pairing was not allowed.")
                return
            }
            knownKey = pair.publicKey
            try await send(.pairPending(PairPending(code: "123456")))
            try await send(.paired(Paired(deviceId: deviceId)))
            end.close()
        case let .auth(auth):
            guard let key = knownKey, let device = Hex.decode(auth.deviceId),
                  Signature.verify(
                      publicKey: key,
                      message: Transcript.auth(cert: cert, connection: connection, nonce: nonce, device: device),
                      signature: auth.signature)
            else {
                try await error(.authFailed, "The sign-in was not accepted.")
                return
            }
            sawSignIn = true
            if case .typing = mode {
                try await send(.ready(Ready(deviceId: auth.deviceId, tiers: [.read, .terminal, .terminalWrite])))
                try await send(snapshot)
                try await typing(device: device, key: key)
                return
            }
            if case .acting = mode {
                try await send(.ready(Ready(deviceId: auth.deviceId, tiers: [.read, .actions])))
                try await send(snapshot)
                try await acting(device: device, key: key)
                return
            }
            if case let .asking(approval) = mode {
                try await send(.ready(Ready(deviceId: auth.deviceId, tiers: [], approvals: true)))
                try await send(.approval(approval))
                try await asking(aboutToRun ?? approval, device: device, key: key)
                return
            }
            if case let .holding(tiers) = mode {
                try await send(.ready(Ready(deviceId: auth.deviceId, tiers: tiers)))
                try await send(snapshot)
                return
            }
            if case .creating = mode {
                try await send(.ready(Ready(
                    deviceId: auth.deviceId, tiers: [.read, .terminal, .terminalWrite, .terminalCreate])))
                try await send(snapshot)
                try await typing(device: device, key: key)
                return
            }
            try await send(.ready(Ready(deviceId: auth.deviceId, tiers: [.read])))
            try await send(snapshot)
        default:
            try await error(.invalidInput, "Not expected.")
        }
    }

    /// `input.open` as the PC checks it: the signature over this device, this
    /// connection, a counter that went up and the session.
    private func typing(device: Data, key: Data) async throws {
        while true {
            let message = try await read()
            if case let .sessionCreate(create) = message.body {
                let bytes = Transcript.action(
                    device: device, connection: connection, counter: create.counter,
                    code: .sessionCreate, parameters: [])
                guard create.counter > lastCounter, let bytes,
                      Signature.verify(publicKey: key, message: bytes, signature: create.signature)
                else {
                    try await send(.error(WireError(code: .authFailed, message: "No.")), id: message.id)
                    continue
                }
                lastCounter = create.counter
                created += 1
                try await send(.sessionCreated(SessionCreated(sessionId: "new\(created)")), id: message.id)
                continue
            }
            guard case let .inputOpen(open) = message.body else { continue }
            let bytes = Transcript.action(
                device: device, connection: connection, counter: open.counter,
                code: .inputOpen, parameters: [open.sessionId])
            guard open.counter > lastCounter, let bytes,
                  Signature.verify(publicKey: key, message: bytes, signature: open.signature)
            else {
                try await send(.error(WireError(code: .authFailed, message: "No.")), id: message.id)
                continue
            }
            lastCounter = open.counter
            opened.append(open.sessionId)
            try await send(.inputWindow(InputWindow(sessionId: open.sessionId, seconds: 300)), id: message.id)
        }
    }

    private func verified(_ message: Envelope, device: Data, key: Data, counter: UInt64, signature: Data,
                          code: Transcript.ActionCode, parameters: [String]) async throws -> Bool {
        let bytes = Transcript.action(
            device: device, connection: connection, counter: counter, code: code, parameters: parameters)
        guard counter > lastCounter, let bytes, Signature.verify(publicKey: key, message: bytes, signature: signature)
        else {
            try await send(.error(WireError(code: .authFailed, message: "No.")), id: message.id)
            return false
        }
        lastCounter = counter
        return true
    }

    /// Project actions and logs as the PC checks them.
    private func acting(device: Data, key: Data) async throws {
        while true {
            let message = try await read()
            switch message.body {
            case let .projectStart(a), let .projectStop(a), let .projectRestart(a):
                let code: Transcript.ActionCode
                let state: ProjectState
                switch message.body {
                case .projectStart: (code, state) = (.projectStart, .starting)
                case .projectStop: (code, state) = (.projectStop, .stopped)
                default: (code, state) = (.projectRestart, .starting)
                }
                guard try await verified(message, device: device, key: key, counter: a.counter,
                                         signature: a.signature, code: code, parameters: [a.projectId])
                else { continue }
                if a.projectId == "gone" {
                    try await send(.error(WireError(code: .notFound, message: "No.")), id: message.id)
                    continue
                }
                done.append((message.body.type, a.projectId))
                try await send(.event(EventBody(event: .projectState(projectId: a.projectId, state: state))), id: message.id)
            case let .logsList(list):
                try await send(.logs(Logs(projectId: list.projectId, logs: [
                    LogInfo(id: "log-1", startedAt: 1_700_000_000, size: 11),
                ])), id: message.id)
            case let .logsRead(read):
                guard try await verified(message, device: device, key: key, counter: read.counter,
                                         signature: read.signature, code: .logsRead,
                                         parameters: [read.projectId, read.logId])
                else { continue }
                logReads.append((read.projectId, read.logId, read.offset))
                let all = Data("hello world".utf8)
                let from = Int(min(read.offset, UInt64(all.count)))
                let to = min(from + Int(read.length), all.count)
                try await send(.logChunk(LogChunk(
                    projectId: read.projectId, logId: read.logId, offset: read.offset,
                    data: all[from ..< to], end: to == all.count)), id: message.id)
            default:
                continue
            }
        }
    }

    /// One request, answered once. The bytes are built from what would run.
    private func asking(_ approval: Approval, device: Data, key: Data) async throws {
        var open = true
        while true {
            let message = try await read()
            let answer: ApprovalAnswer
            let allow: Bool
            switch message.body {
            case let .approvalAllow(a): (answer, allow) = (a, true)
            case let .approvalDeny(a): (answer, allow) = (a, false)
            default: continue
            }
            guard open, answer.approvalId == approval.approvalId else {
                try await send(.error(WireError(code: .notFound, message: "No.")), id: message.id)
                continue
            }
            guard try await verified(
                message, device: device, key: key, counter: answer.counter, signature: answer.signature,
                code: allow ? .approvalAllow : .approvalDeny,
                parameters: [approval.approvalId, approval.tab ?? "", approval.tool, approval.target,
                             approval.folder ?? "", approval.detail])
            else { continue }
            open = false
            answers.append((approval.approvalId, allow))
            try await send(.approvalClosed(ApprovalClosed(approvalId: approval.approvalId)), id: message.id)
        }
    }

    var snapshot: Body {
        .snapshot(Snapshot(
            projects: [ProjectInfo(id: "web-api", name: "Web API", state: .ready)],
            sessions: [], ports: [PortInfo(port: 3000, pid: 42, process: "node.exe")],
            health: Health(appMemoryMb: 120, cpuPercent: 7, memoryUsedPercent: 61)))
    }
}
