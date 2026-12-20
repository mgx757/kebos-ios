import Foundation

/// Where each project action stands: waiting for the PC, done, or refused.
public struct ProjectControl: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        /// Signed and sent, or being signed; the PC has not answered.
        case working
        /// The PC did it and the project is in this state now.
        case done(ProjectState)
        /// The PC said no (`nil`: it did not answer in time).
        case failed(WireCode?)
    }

    public private(set) var outcomes: [String: Outcome] = [:]
    private var pending: [UInt64: String] = [:]

    public init() {}

    public func outcome(of project: String) -> Outcome? { outcomes[project] }

    /// One action at a time per project.
    public func isBusy(_ project: String) -> Bool { outcomes[project] == .working }

    public mutating func begin(_ project: String) {
        outcomes[project] = .working
    }

    /// The signed message left under this id.
    public mutating func sent(id: UInt64, project: String) {
        pending[id] = project
    }

    /// Signing was cancelled or the connection went: nothing was sent.
    public mutating func abandon(_ project: String) {
        outcomes[project] = nil
        pending = pending.filter { $0.value != project }
    }

    /// An answer that never came.
    public mutating func timedOut(_ project: String) {
        guard outcomes[project] == .working else { return }
        pending = pending.filter { $0.value != project }
        outcomes[project] = .failed(nil)
    }

    public mutating func dismiss(_ project: String) {
        if outcomes[project] != .working { outcomes[project] = nil }
    }

    /// A message from the PC. Whether it answered an action.
    public mutating func answered(_ envelope: Envelope) -> Bool {
        guard let project = pending[envelope.id] else { return false }
        switch envelope.body {
        case let .event(body):
            guard case let .projectState(id, state) = body.event, id == project else { return false }
            outcomes[project] = .done(state)
        case let .error(error):
            outcomes[project] = .failed(error.code)
        default:
            return false
        }
        pending[envelope.id] = nil
        return true
    }

    /// The connection ended: nothing that was waiting will be answered.
    public mutating func connectionLost() {
        for (project, outcome) in outcomes where outcome == .working { outcomes[project] = .failed(nil) }
        pending = [:]
    }
}
