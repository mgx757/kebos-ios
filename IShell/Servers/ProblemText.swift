import SwiftUI

extension ServerSession.Problem {
    /// The sentence that says what went wrong and what to do.
    var textKey: LocalizedStringKey {
        switch self {
        case .hostKeyChanged: "servers.changed"
        case .hostKeyRejected: "servers.error.rejected"
        case .loginRefused: "servers.error.refused"
        case .noCommonAlgorithm: "servers.error.algorithm"
        case .keyUnavailable: "servers.error.keyGone"
        case .faceIDCancelled: "servers.error.faceID"
        case .unreachable: "servers.error.unreachable"
        case .closed: "servers.error.closed"
        }
    }
}

extension ServerSession.Problem {
    /// The same sentence as a plain string, for places that build text themselves.
    var sentence: String {
        switch self {
        case .hostKeyChanged: String(localized: "servers.changed")
        case .hostKeyRejected: String(localized: "servers.error.rejected")
        case .loginRefused: String(localized: "servers.error.refused")
        case .noCommonAlgorithm: String(localized: "servers.error.algorithm")
        case .keyUnavailable: String(localized: "servers.error.keyGone")
        case .faceIDCancelled: String(localized: "servers.error.faceID")
        case let .unreachable(why): why.isEmpty ? String(localized: "servers.error.unreachable") : "\(String(localized: "servers.error.unreachable")) (\(why))"
        case .closed: String(localized: "servers.error.closed")
        }
    }
}
