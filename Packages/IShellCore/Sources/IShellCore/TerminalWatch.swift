import Foundation

/// The sessions this phone is watching, and what it owes the PC for each:
/// the attach to send, the acknowledgements, and where to resume after the
/// connection came back. No I/O; the app sends what this returns.
public struct TerminalWatch: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case watching
        /// The PC detached it: the session ended or may no longer be shown.
        case ended
        /// The PC refused (`permission_denied`, `not_found`, `busy`).
        case refused(WireCode)
    }

    struct Entry: Equatable, Sendable {
        var status = Status.watching
        /// The newest chunk shown; a reconnect resumes after it.
        var shown: UInt64?
        /// The newest chunk not yet acknowledged.
        var unacked: UInt64?
        /// The id of the attach message, to match an `error` to it.
        var request: UInt64?
    }

    var entries: [String: Entry] = [:]

    public init() {}

    public func status(of session: String) -> Status? { entries[session]?.status }

    public var sessions: [String] { entries.keys.sorted() }

    /// Starts watching (or starts over): ask for the newest history.
    public mutating func open(_ session: String) -> Body {
        entries[session] = Entry()
        return .outputAttach(OutputAttach(sessionId: session, fromSeq: nil))
    }

    /// Records the id the attach was sent with.
    public mutating func sent(attach session: String, id: UInt64) {
        entries[session]?.request = id
    }

    /// Stops watching.
    public mutating func close(_ session: String) -> Body? {
        guard entries.removeValue(forKey: session) != nil else { return nil }
        return .detach(Detach(sessionId: session))
    }

    /// After the connection was lost and came back: attach again, after the
    /// last chunk shown, to every session that was being watched.
    public mutating func resume() -> [Body] {
        var out: [Body] = []
        for session in sessions {
            guard var entry = entries[session], entry.status == .watching else { continue }
            entry.unacked = nil
            entries[session] = entry
            out.append(.outputAttach(OutputAttach(sessionId: session, fromSeq: entry.shown)))
        }
        return out
    }

    /// Attaches a watched session again where it left off. The PC ends a write
    /// window when a session is attached again, so this is how the phone ends
    /// one early without closing the terminal.
    public func reattach(_ session: String) -> Body? {
        guard let entry = entries[session], entry.status == .watching else { return nil }
        return .outputAttach(OutputAttach(sessionId: session, fromSeq: entry.shown))
    }

    /// Output arrived. The bytes to show, or nil if this session isn't watched
    /// (a late chunk after `close`).
    public mutating func receive(_ output: Output) -> Data? {
        guard var entry = entries[output.sessionId], entry.status == .watching else { return nil }
        // A resumed stream never goes back; ignore anything we already showed.
        if let shown = entry.shown, output.seq <= shown { return nil }
        entry.shown = output.seq
        entry.unacked = output.seq
        entries[output.sessionId] = entry
        return output.data
    }

    /// The PC detached a session.
    public mutating func detached(_ session: String) {
        if entries[session] != nil { entries[session]?.status = .ended }
    }

    /// An `error` came back for message `id`. Whether it was an attach.
    public mutating func failed(id: UInt64, code: WireCode) -> Bool {
        guard let session = entries.first(where: { $0.value.request == id })?.key else { return false }
        entries[session]?.status = .refused(code)
        return true
    }

    /// The acknowledgements to send now: one per session with output not yet
    /// acknowledged. The app calls this a few times a second, not per chunk.
    public mutating func acks() -> [Body] {
        var out: [Body] = []
        for session in sessions {
            guard let seq = entries[session]?.unacked else { continue }
            entries[session]?.unacked = nil
            out.append(.ack(Ack(sessionId: session, seq: seq)))
        }
        return out
    }
}
