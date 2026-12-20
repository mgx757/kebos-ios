import Foundation
import Observation
import SwiftUI

/// Asks for Face ID when the app comes back from the background, and hides what it shows while it is not
/// in front (the app switcher keeps a picture of the last screen). Off until the person turns it on.
@MainActor @Observable final class AppLock {
    private static let key = "appLockEnabled"

    private(set) var isEnabled: Bool
    private(set) var locked = false
    /// Face ID was asked and not given: the screen stays covered with a way to try again.
    private(set) var failed = false
    @ObservationIgnored private let authorizer: ActionAuthorizer
    @ObservationIgnored private var asking = false

    init(authorizer: ActionAuthorizer = FaceIDAuthorizer()) {
        // Screenshots and demos never lock.
        self.authorizer = ProcessInfo.processInfo.arguments.contains("-demo") ? AlwaysAuthorizer() : authorizer
        isEnabled = !ProcessInfo.processInfo.arguments.contains("-demo") && UserDefaults.standard.bool(forKey: Self.key)
    }

    /// Turning it on proves it works first, so nobody locks themselves out of a phone without a passcode.
    func setEnabled(_ on: Bool) async -> Bool {
        if on {
            guard await authorizer.authorize(reason: String(localized: "applock.enableReason")) else { return false }
        }
        isEnabled = on
        locked = false
        failed = false
        UserDefaults.standard.set(on, forKey: Self.key)
        return true
    }

    /// The app left the screen: next time it must be unlocked.
    func didEnterBackground() {
        if isEnabled { locked = true }
    }

    /// The app is in front again: ask, once.
    func didBecomeActive() async {
        guard isEnabled, locked, !asking else { return }
        await unlock()
    }

    func unlock() async {
        guard !asking else { return }
        asking = true
        defer { asking = false }
        if await authorizer.authorize(reason: String(localized: "applock.reason")) {
            locked = false
            failed = false
        } else {
            failed = true
        }
    }

    /// Whether the cover is up: while locked, and while the app is only passing through (switcher, Control Center).
    func covers(phase: ScenePhase) -> Bool { isEnabled && (locked || phase != .active) }
}

/// The cover: nothing of the app shows through.
struct LockCover: View {
    let lock: AppLock

    var body: some View {
        ZStack {
            Ink.page.ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "lock.fill").font(.system(size: 38)).foregroundStyle(Ink.amber)
                Text("applock.locked").font(Face.text(17, .medium))
                if lock.locked {
                    Button { Task { await lock.unlock() } } label: { Label("applock.unlock", systemImage: "faceid") }
                        .buttonStyle(AmberButton()).frame(maxWidth: 240)
                    if lock.failed {
                        Text("applock.failed").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
                    }
                }
            }
        }
    }
}
