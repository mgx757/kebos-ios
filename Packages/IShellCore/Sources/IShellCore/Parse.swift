import Foundation

/// What the bytes of one frame turned out to be.
public enum Parsed: Equatable, Sendable {
    case message(Envelope)
    /// A well-formed message of a type this version doesn't know.
    case unknownType(id: UInt64)
    case unsupportedVersion(id: UInt64)
    /// Not JSON, not an object, no `v`, `id` or `type`, a body that doesn't match
    /// its type, or a value outside the limits.
    case invalid
}

private struct Header: Decodable {
    var v: UInt64
    var id: UInt64
    var type: String
}

public enum Wire {
    /// Turns the payload of one frame into what it is.
    ///
    /// With `strict` a field the type doesn't list is refused too, as the PC
    /// does for what the phone sends. The phone reads what the PC sends with
    /// `strict: false`, so a later PC can add fields.
    public static func parse(_ payload: Data, strict: Bool = false) -> Parsed {
        guard
            let object = try? JSONSerialization.jsonObject(with: payload),
            let fields = object as? [String: Any],
            let header = try? JSONDecoder().decode(Header.self, from: payload)
        else { return .invalid }
        if header.id > Limits.maxCounter { return .invalid }
        if header.v != Limits.version { return .unsupportedVersion(id: header.id) }
        if !Body.types.contains(header.type) { return .unknownType(id: header.id) }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: payload),
              within(envelope.body)
        else { return .invalid }
        if strict {
            guard let again = try? JSONEncoder().encode(envelope),
                  let echoed = try? JSONSerialization.jsonObject(with: again),
                  sameKeys(fields, echoed)
            else { return .invalid }
        }
        return .message(envelope)
    }

    /// The frame for `envelope`.
    public static func frame(_ envelope: Envelope) throws -> Data {
        try Frame.encode(JSONEncoder().encode(envelope))
    }

    /// True when two JSON values have the same fields at every level.
    private static func sameKeys(_ a: Any, _ b: Any) -> Bool {
        if let a = a as? [String: Any], let b = b as? [String: Any] {
            guard Set(a.keys) == Set(b.keys) else { return false }
            return a.keys.allSatisfy { sameKeys(a[$0] as Any, b[$0] as Any) }
        }
        if let a = a as? [Any], let b = b as? [Any] {
            return a.count == b.count && zip(a, b).allSatisfy { sameKeys($0, $1) }
        }
        return true
    }
}

// MARK: - Limits (section "Limits" of the specification)

enum Check {
    /// 1 to 64 characters from `A-Z a-z 0-9 _ . : -`.
    static func ident(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        return (1 ... 64).contains(bytes.count) && bytes.allSatisfy {
            ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5a)
                || ($0 >= 0x61 && $0 <= 0x7a) || $0 == 0x5f || $0 == 0x2e
                || $0 == 0x3a || $0 == 0x2d
        }
    }

    /// Not empty, at most `most` characters, no control characters.
    static func text(_ text: String, _ most: Int) -> Bool {
        !text.isEmpty && text.unicodeScalars.count <= most && text.unicodeScalars.allSatisfy {
            $0.value >= 0x20 && !(0x7f ... 0x9f).contains($0.value)
        }
    }

    /// Like `text`, but its lines may end with `\n`.
    static func lines(_ text: String, _ most: Int) -> Bool {
        !text.isEmpty && text.unicodeScalars.count <= most && text.unicodeScalars.allSatisfy {
            $0 == "\n" || ($0.value >= 0x20 && !(0x7f ... 0x9f).contains($0.value))
        }
    }

    /// 32 lower-case hexadecimal characters.
    static func deviceId(_ text: String) -> Bool {
        text.utf8.count == 32 && text.utf8.allSatisfy {
            ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66)
        }
    }

    static func signed(_ counter: UInt64, _ signature: Data) -> Bool {
        counter <= Limits.maxCounter && signature.count == 64
    }
}

func within(_ body: Body) -> Bool {
    switch body {
    case let .hello(p):
        return Check.text(p.app, 32) && Check.text(p.appVersion, 32)
            && (1 ... 8).contains(p.protocol.count)
    case let .challenge(p):
        return p.nonce.count == 32 && p.connection.count == 16
    case let .auth(p):
        return Check.deviceId(p.deviceId) && p.signature.count == 64
    case let .ready(p):
        return Check.deviceId(p.deviceId) && p.tiers.count <= Limits.maxTiers
    case let .pair(p):
        return (16 ... 64).contains(p.token.utf8.count)
            && p.token.utf8.allSatisfy {
                ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5a)
                    || ($0 >= 0x61 && $0 <= 0x7a) || $0 == 0x2d || $0 == 0x5f
            }
            && p.publicKey.count == 65 && p.publicKey.first == 4
            && Check.text(p.deviceName, 64) && p.signature.count == 64
    case let .pairPending(p):
        return p.code.utf8.count == 6 && p.code.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    case let .paired(p):
        return Check.deviceId(p.deviceId)
    case let .snapshot(p):
        return p.projects.count <= 256 && p.sessions.count <= 256 && p.ports.count <= 1024
            && p.projects.allSatisfy { Check.ident($0.id) && Check.text($0.name, 128) }
            && p.sessions.allSatisfy {
                Check.ident($0.id) && Check.text($0.name, 128) && Check.text($0.shell, 64)
            }
            && p.ports.allSatisfy { Check.text($0.process, 128) }
            && p.health.cpuPercent <= 100 && p.health.memoryUsedPercent <= 100
    case let .event(p):
        switch p.event {
        case let .projectState(projectId, _): return Check.ident(projectId)
        case let .alert(projectId, message):
            return (projectId.map(Check.ident) ?? true) && Check.text(message, 200)
        case let .sample(cpu, memory): return cpu <= 100 && memory <= 100
        }
    case let .projectStart(p), let .projectStop(p), let .projectRestart(p):
        return Check.ident(p.projectId) && Check.signed(p.counter, p.signature)
    case let .logsList(p):
        return Check.ident(p.projectId)
    case let .logs(p):
        return Check.ident(p.projectId) && p.logs.count <= 256 && p.logs.allSatisfy { Check.ident($0.id) }
    case let .logsRead(p):
        return Check.ident(p.projectId) && Check.ident(p.logId)
            && (1 ... 256 * 1024).contains(Int(p.length)) && Check.signed(p.counter, p.signature)
    case let .logChunk(p):
        return Check.ident(p.projectId) && Check.ident(p.logId) && p.data.count <= 256 * 1024
    case let .outputAttach(p):
        return Check.ident(p.sessionId)
    case let .ack(p):
        return Check.ident(p.sessionId)
    case let .detach(p):
        return Check.ident(p.sessionId)
    case let .output(p):
        return Check.ident(p.sessionId) && p.data.count <= 64 * 1024
    case let .inputOpen(p):
        return Check.ident(p.sessionId) && Check.signed(p.counter, p.signature)
    case let .inputWindow(p):
        return Check.ident(p.sessionId) && (1 ... 300).contains(Int(p.seconds))
    case let .inputWrite(p):
        return Check.ident(p.sessionId) && (1 ... Limits.maxInput).contains(p.data.count)
    case let .resize(p):
        return Check.ident(p.sessionId) && (1 ... 1000).contains(Int(p.cols))
            && (1 ... 1000).contains(Int(p.rows))
    case let .sessionCreate(p):
        return Check.signed(p.counter, p.signature)
    case let .sessionCreated(p):
        return Check.ident(p.sessionId)
    case let .sessionClose(p):
        return Check.ident(p.sessionId)
    case let .approval(p):
        return Check.ident(p.approvalId) && (p.tab.map { Check.text($0, 128) } ?? true)
            && Check.ident(p.tool) && Check.text(p.target, 1024)
            && (p.folder.map { Check.text($0, 1024) } ?? true)
            && Check.lines(p.detail, Limits.maxDetail) && (1 ... 600).contains(p.seconds)
    case let .approvalAllow(p), let .approvalDeny(p):
        return Check.ident(p.approvalId) && Check.signed(p.counter, p.signature)
    case let .approvalClosed(p):
        return Check.ident(p.approvalId)
    case .ping, .pong:
        return true
    case let .error(p):
        return Check.text(p.message, 200)
    }
}
