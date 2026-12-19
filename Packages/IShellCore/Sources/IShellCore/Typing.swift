import Foundation

/// Text typed on the phone, collected and cut into the pieces the PC accepts.
///
/// The PC takes 20 messages a second from a phone and an `input.write` of up
/// to 64 KiB, so keys are gathered for a moment and sent together instead of
/// one message each. A piece never ends inside a UTF-8 character: the PC
/// refuses bytes that are not text.
public struct InputBuffer: Equatable, Sendable {
    private var pending = Data()

    public init() {}

    public var isEmpty: Bool { pending.isEmpty }

    public mutating func append(_ bytes: Data) { pending.append(bytes) }

    public mutating func clear() { pending.removeAll() }

    /// Everything collected so far, in order, as pieces of at most `limit` bytes.
    public mutating func drain(limit: Int = Limits.maxInput) -> [Data] {
        precondition(limit >= 4, "a piece must hold any one character")
        var out: [Data] = []
        var start = pending.startIndex
        while start < pending.endIndex {
            var end = min(start + limit, pending.endIndex)
            if end < pending.endIndex {
                // Back up to the start of the character the cut would split.
                while end > start, pending[end] & 0xC0 == 0x80 { end -= 1 }
                if end == start { end = min(start + limit, pending.endIndex) }
            }
            out.append(Data(pending[start ..< end]))
            start = end
        }
        pending.removeAll()
        return out
    }
}

/// The write windows the PC has opened for this connection's sessions. A
/// window is the PC's to keep: it ends on `detach`, on a new attach, when the
/// session ends, when the tier is taken away and with the connection, so this
/// forgets all of them when the connection does.
public struct TypingWindows: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// The signature was asked for or sent; the PC has not answered.
        case opening
        case open(until: Date)
        /// The PC said no (`permission_denied`, `auth_failed`, `not_found`).
        case refused(WireCode)
    }

    struct Entry: Equatable, Sendable {
        var state = State.opening
        var request: UInt64?
    }

    var entries: [String: Entry] = [:]

    public init() {}

    /// What typing into `session` is, right now. `nil`: no window.
    public func state(of session: String, now: Date = Date()) -> State? {
        guard let entry = entries[session] else { return nil }
        if case let .open(until) = entry.state, until <= now { return nil }
        return entry.state
    }

    public func isOpen(_ session: String, now: Date = Date()) -> Bool {
        if case .open = state(of: session, now: now) { return true }
        return false
    }

    /// The user asked to type: the signature is being made.
    public mutating func begin(_ session: String) {
        entries[session] = Entry()
    }

    /// The signed `input.open` went out with message id `id`.
    public mutating func sent(open session: String, id: UInt64) {
        entries[session]?.request = id
    }

    /// The PC opened the window.
    public mutating func granted(_ window: InputWindow, now: Date = Date()) {
        guard entries[window.sessionId] != nil else { return }
        entries[window.sessionId]?.state = .open(until: now.addingTimeInterval(TimeInterval(window.seconds)))
    }

    /// An `error` came back for message `id`. Whether it was an `input.open`.
    public mutating func failed(id: UInt64, code: WireCode) -> Bool {
        guard let session = entries.first(where: { $0.value.request == id })?.key else { return false }
        entries[session]?.state = .refused(code)
        return true
    }

    /// Typing was given up (Face ID was cancelled, or the message could not be sent).
    public mutating func close(_ session: String) {
        entries.removeValue(forKey: session)
    }

    public mutating func closeAll() {
        entries.removeAll()
    }
}
