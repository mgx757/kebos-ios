import Foundation
import LocalAuthentication

/// Asks the person to confirm with Face ID (or the passcode when Face ID is not available) before the
/// app does something on a server, or before it is allowed to do more.
protocol ActionAuthorizer: Sendable {
    func authorize(reason: String) async -> Bool
}

struct FaceIDAuthorizer: ActionAuthorizer {
    func authorize(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}

/// For `-demo`: says yes without asking.
struct AlwaysAuthorizer: ActionAuthorizer {
    func authorize(reason: String) async -> Bool { true }
}
