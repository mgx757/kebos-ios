import Foundation

// Every message of protocol v1 (docs/protocol/v1.md in kebos-shell). Names of
// fields are the JSON names. Binary values are `Data`, which JSON carries as
// standard base64 with padding.

public enum Tier: String, Codable, Equatable, Sendable {
    case read, actions, terminal, terminalWrite, terminalCreate
}

public enum ProjectState: String, Codable, Equatable, Sendable {
    case starting, ready, stopped
}

public enum SessionState: String, Codable, Equatable, Sendable {
    case running, exited
}

public enum WireCode: String, Codable, Equatable, Sendable {
    case invalidInput = "invalid_input"
    case notFound = "not_found"
    case alreadyRunning = "already_running"
    case busy
    case io
    case shuttingDown = "shutting_down"
    case permissionDenied = "permission_denied"
    case authFailed = "auth_failed"
    case rateLimited = "rate_limited"
    case unsupportedVersion = "unsupported_version"
}

public struct ProjectInfo: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var state: ProjectState
}

public struct SessionInfo: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var shell: String
    public var status: SessionState
}

public struct PortInfo: Codable, Equatable, Sendable {
    public var port: UInt16
    public var pid: UInt32
    public var process: String
}

public struct Health: Codable, Equatable, Sendable {
    public var appMemoryMb: UInt32
    public var cpuPercent: UInt8
    public var memoryUsedPercent: UInt8
}

public struct LogInfo: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var startedAt: UInt64
    public var size: UInt64
}

public enum Event: Codable, Equatable, Sendable {
    case projectState(projectId: String, state: ProjectState)
    case alert(projectId: String?, message: String)
    case sample(cpuPercent: UInt8, memoryUsedPercent: UInt8)

    private enum Keys: String, CodingKey {
        case kind, projectId, state, message, cpuPercent, memoryUsedPercent
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "projectState":
            self = .projectState(
                projectId: try c.decode(String.self, forKey: .projectId),
                state: try c.decode(ProjectState.self, forKey: .state))
        case "alert":
            self = .alert(
                projectId: try c.decodeIfPresent(String.self, forKey: .projectId),
                message: try c.decode(String.self, forKey: .message))
        case "sample":
            self = .sample(
                cpuPercent: try c.decode(UInt8.self, forKey: .cpuPercent),
                memoryUsedPercent: try c.decode(UInt8.self, forKey: .memoryUsedPercent))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: c, debugDescription: "unknown event")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case let .projectState(projectId, state):
            try c.encode("projectState", forKey: .kind)
            try c.encode(projectId, forKey: .projectId)
            try c.encode(state, forKey: .state)
        case let .alert(projectId, message):
            try c.encode("alert", forKey: .kind)
            // `null`, not an absent field.
            try c.encode(projectId, forKey: .projectId)
            try c.encode(message, forKey: .message)
        case let .sample(cpu, memory):
            try c.encode("sample", forKey: .kind)
            try c.encode(cpu, forKey: .cpuPercent)
            try c.encode(memory, forKey: .memoryUsedPercent)
        }
    }
}

// MARK: - Bodies

public struct Hello: Codable, Equatable, Sendable {
    public var app: String
    public var appVersion: String
    public var `protocol`: [UInt64]
    public init(app: String, appVersion: String, protocol versions: [UInt64] = [Limits.version]) {
        self.app = app
        self.appVersion = appVersion
        self.protocol = versions
    }
}

public struct Challenge: Codable, Equatable, Sendable {
    public var nonce: Data
    public var connection: Data
}

public struct Auth: Codable, Equatable, Sendable {
    public var deviceId: String
    public var signature: Data
    public init(deviceId: String, signature: Data) {
        self.deviceId = deviceId
        self.signature = signature
    }
}

public struct Ready: Codable, Equatable, Sendable {
    public var deviceId: String
    public var tiers: [Tier]
    /// The phone may answer agents. A field of its own and absent when it may not,
    /// because an iShell from before it refuses a tier it doesn't know.
    public var approvals: Bool

    public init(deviceId: String, tiers: [Tier], approvals: Bool = false) {
        self.deviceId = deviceId
        self.tiers = tiers
        self.approvals = approvals
    }

    private enum Keys: String, CodingKey { case deviceId, tiers, approvals }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        deviceId = try c.decode(String.self, forKey: .deviceId)
        tiers = try c.decode([Tier].self, forKey: .tiers)
        approvals = try c.decodeIfPresent(Bool.self, forKey: .approvals) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(deviceId, forKey: .deviceId)
        try c.encode(tiers, forKey: .tiers)
        if approvals { try c.encode(true, forKey: .approvals) }
    }
}

public struct Pair: Codable, Equatable, Sendable {
    public var token: String
    public var publicKey: Data
    public var deviceName: String
    public var signature: Data
    public init(token: String, publicKey: Data, deviceName: String, signature: Data) {
        self.token = token
        self.publicKey = publicKey
        self.deviceName = deviceName
        self.signature = signature
    }
}

public struct PairPending: Codable, Equatable, Sendable {
    public var code: String
}

public struct Paired: Codable, Equatable, Sendable {
    public var deviceId: String
}

public struct Snapshot: Codable, Equatable, Sendable {
    public var projects: [ProjectInfo]
    public var sessions: [SessionInfo]
    public var ports: [PortInfo]
    public var health: Health
}

public struct EventBody: Codable, Equatable, Sendable {
    public var event: Event

    public init(event: Event) { self.event = event }
}

/// `project.start`, `project.stop` and `project.restart`.
public struct ProjectAction: Codable, Equatable, Sendable {
    public var projectId: String
    public var counter: UInt64
    public var signature: Data
    public init(projectId: String, counter: UInt64, signature: Data) {
        self.projectId = projectId
        self.counter = counter
        self.signature = signature
    }
}

public struct LogsList: Codable, Equatable, Sendable {
    public var projectId: String
    public init(projectId: String) { self.projectId = projectId }
}

public struct Logs: Codable, Equatable, Sendable {
    public var projectId: String
    public var logs: [LogInfo]
}

public struct LogsRead: Codable, Equatable, Sendable {
    public var projectId: String
    public var logId: String
    public var offset: UInt64
    public var length: UInt32
    public var counter: UInt64
    public var signature: Data
    public init(projectId: String, logId: String, offset: UInt64, length: UInt32,
                counter: UInt64, signature: Data) {
        self.projectId = projectId
        self.logId = logId
        self.offset = offset
        self.length = length
        self.counter = counter
        self.signature = signature
    }
}

public struct LogChunk: Codable, Equatable, Sendable {
    public var projectId: String
    public var logId: String
    public var offset: UInt64
    public var data: Data
    public var end: Bool
}

public struct OutputAttach: Codable, Equatable, Sendable {
    public var sessionId: String
    public var fromSeq: UInt64?
    public init(sessionId: String, fromSeq: UInt64?) {
        self.sessionId = sessionId
        self.fromSeq = fromSeq
    }

    private enum Keys: String, CodingKey { case sessionId, fromSeq }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        sessionId = try c.decode(String.self, forKey: .sessionId)
        fromSeq = try c.decodeIfPresent(UInt64.self, forKey: .fromSeq)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(sessionId, forKey: .sessionId)
        // `null` means "from the newest".
        try c.encode(fromSeq, forKey: .fromSeq)
    }
}

public struct Output: Codable, Equatable, Sendable {
    public var sessionId: String
    public var seq: UInt64
    public var data: Data
}

public struct Ack: Codable, Equatable, Sendable {
    public var sessionId: String
    public var seq: UInt64
    public init(sessionId: String, seq: UInt64) {
        self.sessionId = sessionId
        self.seq = seq
    }
}

public struct Detach: Codable, Equatable, Sendable {
    public var sessionId: String
    public init(sessionId: String) { self.sessionId = sessionId }
}

public struct InputOpen: Codable, Equatable, Sendable {
    public var sessionId: String
    public var counter: UInt64
    public var signature: Data
    public init(sessionId: String, counter: UInt64, signature: Data) {
        self.sessionId = sessionId
        self.counter = counter
        self.signature = signature
    }
}

/// `session.create`: opens one ordinary session on the PC. No parameters are signed.
public struct SessionCreate: Codable, Equatable, Sendable {
    public var counter: UInt64
    public var signature: Data
    public init(counter: UInt64, signature: Data) {
        self.counter = counter
        self.signature = signature
    }
}

public struct SessionCreated: Codable, Equatable, Sendable {
    public var sessionId: String
    public init(sessionId: String) { self.sessionId = sessionId }
}

/// `session.close`: only a session this phone opened.
public struct SessionClose: Codable, Equatable, Sendable {
    public var sessionId: String
    public init(sessionId: String) { self.sessionId = sessionId }
}

public struct InputWindow: Codable, Equatable, Sendable {
    public var sessionId: String
    public var seconds: UInt32
    public init(sessionId: String, seconds: UInt32) {
        self.sessionId = sessionId
        self.seconds = seconds
    }
}

public struct InputWrite: Codable, Equatable, Sendable {
    public var sessionId: String
    public var data: Data
    public init(sessionId: String, data: Data) {
        self.sessionId = sessionId
        self.data = data
    }
}

public struct Resize: Codable, Equatable, Sendable {
    public var sessionId: String
    public var cols: UInt16
    public var rows: UInt16
    public init(sessionId: String, cols: UInt16, rows: UInt16) {
        self.sessionId = sessionId
        self.cols = cols
        self.rows = rows
    }
}

/// What an agent asks to do, in full. The phone shows every field, and signs every
/// field but `seconds`.
public struct Approval: Codable, Equatable, Sendable {
    public var approvalId: String
    /// The tab the agent runs in; `nil` when it runs outside the app.
    public var tab: String?
    /// `run_command`, `start_project` and so on. A later PC may add some.
    public var tool: String
    public var target: String
    /// The folder a command runs in.
    public var folder: String?
    /// The exact command, or what the action does.
    public var detail: String
    /// How long is left to answer.
    public var seconds: UInt32

    public init(approvalId: String, tab: String?, tool: String, target: String,
                folder: String?, detail: String, seconds: UInt32) {
        self.approvalId = approvalId
        self.tab = tab
        self.tool = tool
        self.target = target
        self.folder = folder
        self.detail = detail
        self.seconds = seconds
    }

    /// The signed parameters, in order.
    public var parameters: [String] { [approvalId, tab ?? "", tool, target, folder ?? "", detail] }

    private enum Keys: String, CodingKey { case approvalId, tab, tool, target, folder, detail, seconds }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(approvalId, forKey: .approvalId)
        // `null`, not an absent field.
        try c.encode(tab, forKey: .tab)
        try c.encode(tool, forKey: .tool)
        try c.encode(target, forKey: .target)
        try c.encode(folder, forKey: .folder)
        try c.encode(detail, forKey: .detail)
        try c.encode(seconds, forKey: .seconds)
    }
}

/// `approval.allow` (once) and `approval.deny`.
public struct ApprovalAnswer: Codable, Equatable, Sendable {
    public var approvalId: String
    public var counter: UInt64
    public var signature: Data
    public init(approvalId: String, counter: UInt64, signature: Data) {
        self.approvalId = approvalId
        self.counter = counter
        self.signature = signature
    }
}

public struct ApprovalClosed: Codable, Equatable, Sendable {
    public var approvalId: String
    public init(approvalId: String) { self.approvalId = approvalId }
}

public struct WireError: Codable, Equatable, Sendable {
    public var code: WireCode
    public var message: String
}

// MARK: - The message

public enum Body: Equatable, Sendable {
    case hello(Hello)
    case challenge(Challenge)
    case auth(Auth)
    case ready(Ready)
    case pair(Pair)
    case pairPending(PairPending)
    case paired(Paired)
    case snapshot(Snapshot)
    case event(EventBody)
    case projectStart(ProjectAction)
    case projectStop(ProjectAction)
    case projectRestart(ProjectAction)
    case logsList(LogsList)
    case logs(Logs)
    case logsRead(LogsRead)
    case logChunk(LogChunk)
    case outputAttach(OutputAttach)
    case output(Output)
    case ack(Ack)
    case detach(Detach)
    case inputOpen(InputOpen)
    case inputWindow(InputWindow)
    case inputWrite(InputWrite)
    case resize(Resize)
    case sessionCreate(SessionCreate)
    case sessionCreated(SessionCreated)
    case sessionClose(SessionClose)
    case approval(Approval)
    case approvalAllow(ApprovalAnswer)
    case approvalDeny(ApprovalAnswer)
    case approvalClosed(ApprovalClosed)
    case ping
    case pong
    case error(WireError)

    /// The `type` of every body, to tell an unknown type from a damaged message.
    public static let types: Set<String> = [
        "hello", "challenge", "auth", "ready", "pair", "pairPending", "paired",
        "snapshot", "event", "project.start", "project.stop", "project.restart",
        "logs.list", "logs", "logs.read", "logChunk", "output.attach", "output",
        "ack", "detach", "input.open", "input.window", "input.write", "resize",
        "session.create", "session.created", "session.close",
        "approval", "approval.allow", "approval.deny", "approval.closed",
        "ping", "pong", "error",
    ]

    public var type: String {
        switch self {
        case .hello: return "hello"
        case .challenge: return "challenge"
        case .auth: return "auth"
        case .ready: return "ready"
        case .pair: return "pair"
        case .pairPending: return "pairPending"
        case .paired: return "paired"
        case .snapshot: return "snapshot"
        case .event: return "event"
        case .projectStart: return "project.start"
        case .projectStop: return "project.stop"
        case .projectRestart: return "project.restart"
        case .logsList: return "logs.list"
        case .logs: return "logs"
        case .logsRead: return "logs.read"
        case .logChunk: return "logChunk"
        case .outputAttach: return "output.attach"
        case .output: return "output"
        case .ack: return "ack"
        case .detach: return "detach"
        case .inputOpen: return "input.open"
        case .inputWindow: return "input.window"
        case .inputWrite: return "input.write"
        case .resize: return "resize"
        case .sessionCreate: return "session.create"
        case .sessionCreated: return "session.created"
        case .sessionClose: return "session.close"
        case .approval: return "approval"
        case .approvalAllow: return "approval.allow"
        case .approvalDeny: return "approval.deny"
        case .approvalClosed: return "approval.closed"
        case .ping: return "ping"
        case .pong: return "pong"
        case .error: return "error"
        }
    }

    /// The fields of the body, read from the same JSON object as `v`, `id`
    /// and `type`.
    static func decode(type: String, from d: Decoder) throws -> Body {
        switch type {
        case "hello": return .hello(try Hello(from: d))
        case "challenge": return .challenge(try Challenge(from: d))
        case "auth": return .auth(try Auth(from: d))
        case "ready": return .ready(try Ready(from: d))
        case "pair": return .pair(try Pair(from: d))
        case "pairPending": return .pairPending(try PairPending(from: d))
        case "paired": return .paired(try Paired(from: d))
        case "snapshot": return .snapshot(try Snapshot(from: d))
        case "event": return .event(try EventBody(from: d))
        case "project.start": return .projectStart(try ProjectAction(from: d))
        case "project.stop": return .projectStop(try ProjectAction(from: d))
        case "project.restart": return .projectRestart(try ProjectAction(from: d))
        case "logs.list": return .logsList(try LogsList(from: d))
        case "logs": return .logs(try Logs(from: d))
        case "logs.read": return .logsRead(try LogsRead(from: d))
        case "logChunk": return .logChunk(try LogChunk(from: d))
        case "output.attach": return .outputAttach(try OutputAttach(from: d))
        case "output": return .output(try Output(from: d))
        case "ack": return .ack(try Ack(from: d))
        case "detach": return .detach(try Detach(from: d))
        case "input.open": return .inputOpen(try InputOpen(from: d))
        case "input.window": return .inputWindow(try InputWindow(from: d))
        case "input.write": return .inputWrite(try InputWrite(from: d))
        case "resize": return .resize(try Resize(from: d))
        case "session.create": return .sessionCreate(try SessionCreate(from: d))
        case "session.created": return .sessionCreated(try SessionCreated(from: d))
        case "session.close": return .sessionClose(try SessionClose(from: d))
        case "approval": return .approval(try Approval(from: d))
        case "approval.allow": return .approvalAllow(try ApprovalAnswer(from: d))
        case "approval.deny": return .approvalDeny(try ApprovalAnswer(from: d))
        case "approval.closed": return .approvalClosed(try ApprovalClosed(from: d))
        case "ping": return .ping
        case "pong": return .pong
        case "error": return .error(try WireError(from: d))
        default:
            throw DecodingError.dataCorrupted(
                .init(codingPath: d.codingPath, debugDescription: "unknown type \(type)"))
        }
    }

    func encodeFields(to e: Encoder) throws {
        switch self {
        case let .hello(p): try p.encode(to: e)
        case let .challenge(p): try p.encode(to: e)
        case let .auth(p): try p.encode(to: e)
        case let .ready(p): try p.encode(to: e)
        case let .pair(p): try p.encode(to: e)
        case let .pairPending(p): try p.encode(to: e)
        case let .paired(p): try p.encode(to: e)
        case let .snapshot(p): try p.encode(to: e)
        case let .event(p): try p.encode(to: e)
        case let .projectStart(p), let .projectStop(p), let .projectRestart(p): try p.encode(to: e)
        case let .logsList(p): try p.encode(to: e)
        case let .logs(p): try p.encode(to: e)
        case let .logsRead(p): try p.encode(to: e)
        case let .logChunk(p): try p.encode(to: e)
        case let .outputAttach(p): try p.encode(to: e)
        case let .output(p): try p.encode(to: e)
        case let .ack(p): try p.encode(to: e)
        case let .detach(p): try p.encode(to: e)
        case let .inputOpen(p): try p.encode(to: e)
        case let .inputWindow(p): try p.encode(to: e)
        case let .inputWrite(p): try p.encode(to: e)
        case let .resize(p): try p.encode(to: e)
        case let .sessionCreate(p): try p.encode(to: e)
        case let .sessionCreated(p): try p.encode(to: e)
        case let .sessionClose(p): try p.encode(to: e)
        case let .approval(p): try p.encode(to: e)
        case let .approvalAllow(p), let .approvalDeny(p): try p.encode(to: e)
        case let .approvalClosed(p): try p.encode(to: e)
        case .ping, .pong: break
        case let .error(p): try p.encode(to: e)
        }
    }
}

/// One message: the version, the id a reply repeats, and the body.
public struct Envelope: Codable, Equatable, Sendable {
    public var v: UInt64
    public var id: UInt64
    public var body: Body

    public init(id: UInt64, body: Body) {
        self.v = Limits.version
        self.id = id
        self.body = body
    }

    private enum Keys: String, CodingKey { case v, id, type }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        v = try c.decode(UInt64.self, forKey: .v)
        id = try c.decode(UInt64.self, forKey: .id)
        let type = try c.decode(String.self, forKey: .type)
        body = try Body.decode(type: type, from: decoder)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(v, forKey: .v)
        try c.encode(id, forKey: .id)
        try c.encode(body.type, forKey: .type)
        try body.encodeFields(to: encoder)
    }
}
