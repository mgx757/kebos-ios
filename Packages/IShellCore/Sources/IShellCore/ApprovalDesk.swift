import Foundation

/// The agent's request on the screen, the answers on their way, and how the last one went.
///
/// The PC has one request open at a time, and only it knows whether an answer counted: an
/// `approval.closed` with the answer's own id. One with id 0 says only that the request is
/// gone, whoever answered it.
public struct ApprovalDesk: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case waiting
        /// Being signed (Face ID), or sent and not answered yet.
        case answering(allow: Bool)
    }

    public struct Request: Equatable, Sendable {
        public let approval: Approval
        public let deadline: Date
        public internal(set) var phase = Phase.waiting
        var visibleSince: Date?

        /// Whole seconds left, never below 0.
        public func secondsLeft(at now: Date) -> Int {
            max(0, Int(deadline.timeIntervalSince(now).rounded(.up)))
        }
    }

    public enum Outcome: Equatable, Sendable {
        case allowed
        case denied
        /// The answer came after the request was closed: it did nothing.
        case tooLate
        /// Closed before this phone answered: on the PC, on another phone, or cancelled.
        case closedElsewhere
        /// Nobody answered in time, which is a denial.
        case expired
        /// The PC said no.
        case refused(WireCode)
        /// The answer left and nothing came back, so it may have counted.
        case unconfirmed
    }

    public struct Notice: Equatable, Sendable, Identifiable {
        public let id: Int
        public let outcome: Outcome
    }

    /// How long a request must have been on the screen before it can be allowed.
    public static let settle: TimeInterval = 0.7

    public private(set) var request: Request?
    public private(set) var notice: Notice?
    private var notices = 0
    private struct Sent: Equatable, Sendable {
        var approvalId: String
        var allow: Bool
    }
    private var sent: [UInt64: Sent] = [:]
    /// Answers being signed or sent whose id is not known here yet.
    private var leaving = 0
    /// Replies that came before `sent(id:)` did.
    private var early: [UInt64: Body] = [:]

    public init() {}

    // MARK: On the screen

    /// The request is fully on the screen from `now` on.
    public mutating func visible(_ approvalId: String, at now: Date) {
        guard request?.approval.approvalId == approvalId else { return }
        request?.visibleSince = now
    }

    /// It is covered, or the app is not in front.
    public mutating func covered() { request?.visibleSince = nil }

    /// Whether `approval`, exactly as it was shown, can be answered now.
    public func mayAnswer(_ approval: Approval, allow: Bool, at now: Date) -> Bool {
        guard let request, request.approval == approval, request.phase == .waiting, now < request.deadline
        else { return false }
        guard allow else { return true }
        guard let since = request.visibleSince else { return false }
        return now.timeIntervalSince(since) >= Self.settle
    }

    public mutating func dismissNotice(_ id: Int) {
        if notice?.id == id { notice = nil }
    }

    // MARK: Answering

    /// Starts an answer. False when it may not start; then nothing may be signed.
    public mutating func begin(_ approval: Approval, allow: Bool, at now: Date) -> Bool {
        guard mayAnswer(approval, allow: allow, at: now) else { return false }
        request?.phase = .answering(allow: allow)
        leaving += 1
        notice = nil
        return true
    }

    /// The signed answer left under this id.
    public mutating func sent(id: UInt64, _ approval: Approval, allow: Bool) {
        leaving = max(0, leaving - 1)
        sent[id] = Sent(approvalId: approval.approvalId, allow: allow)
        if let body = early.removeValue(forKey: id) { settle(id, body) }
        if leaving == 0 { early = [:] }
    }

    /// Face ID was cancelled, or the answer could not leave: the request waits again.
    public mutating func abandon(_ approval: Approval) {
        leaving = max(0, leaving - 1)
        if leaving == 0 { early = [:] }
        if request?.approval.approvalId == approval.approvalId { request?.phase = .waiting }
    }

    /// Nothing came back for this answer in time.
    public mutating func unanswered(id: UInt64) {
        guard let answer = sent.removeValue(forKey: id) else { return }
        close(answer.approvalId)
        say(.unconfirmed)
    }

    // MARK: From the PC

    /// A message from the PC. Whether it was about a request.
    public mutating func apply(_ envelope: Envelope, at now: Date) -> Bool {
        switch envelope.body {
        case let .approval(approval):
            request = Request(approval: approval, deadline: now.addingTimeInterval(TimeInterval(approval.seconds)))
            return true
        case let .approvalClosed(closed):
            if envelope.id != 0 {
                if sent[envelope.id] != nil {
                    settle(envelope.id, envelope.body)
                } else if leaving > 0 {
                    early[envelope.id] = envelope.body
                }
            } else if request?.approval.approvalId == closed.approvalId {
                // An answer on its way gets its own reply, which says how it went.
                let waiting = request?.phase == .waiting
                request = nil
                if waiting { say(.closedElsewhere) }
            }
            return true
        case .error:
            if sent[envelope.id] != nil {
                settle(envelope.id, envelope.body)
                return true
            }
            if leaving > 0, envelope.id != 0 { early[envelope.id] = envelope.body }
            return false
        default:
            return false
        }
    }

    /// Time went by: a request that ran out closes.
    public mutating func tick(at now: Date) {
        guard let request, now >= request.deadline else { return }
        self.request = nil
        if request.phase == .waiting { say(.expired) }
    }

    /// The connection ended. The PC sends the request again if it is still open when the
    /// phone is back.
    public mutating func connectionLost() {
        request = nil
        early = [:]
        if !sent.isEmpty { say(.unconfirmed) }
        sent = [:]
    }

    // MARK: Inside

    private mutating func settle(_ id: UInt64, _ body: Body) {
        guard let answer = sent.removeValue(forKey: id) else { return }
        switch body {
        case .approvalClosed:
            close(answer.approvalId)
            say(answer.allow ? .allowed : .denied)
        case let .error(error) where error.code == .notFound:
            close(answer.approvalId)
            say(.tooLate)
        case let .error(error):
            if error.code == .permissionDenied {
                close(answer.approvalId)
            } else if request?.approval.approvalId == answer.approvalId {
                // Still open on the PC: it can be answered again.
                request?.phase = .waiting
            }
            say(.refused(error.code))
        default:
            break
        }
    }

    private mutating func close(_ approvalId: String) {
        if request?.approval.approvalId == approvalId { request = nil }
    }

    private mutating func say(_ outcome: Outcome) {
        notices += 1
        notice = Notice(id: notices, outcome: outcome)
    }
}
