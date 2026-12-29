import SwiftUI

@main
struct IShellApp: App {
    @State private var model = AppModel()
    @State private var servers = ServerStore()
    @State private var activity = ActivityLog()
    @State private var quickCommands = QuickCommandStore()
    @State private var lock = AppLock()
    @Environment(\.scenePhase) private var phase

    init() { Face.registerFonts() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(servers)
                .environment(activity)
                .environment(quickCommands)
                .environment(lock)
                .overlay { if lock.covers(phase: phase) { LockCover(lock: lock) } }
                .tint(Ink.amber)
                .onChange(of: phase, initial: true) { _, phase in
                    // iOS ends a connection a few seconds after the app leaves
                    // the screen, so the app closes it itself and opens it again.
                    if phase == .active {
                        servers.reloadIfNeeded()
                        quickCommands.reloadIfNeeded()
                        activity.reloadIfNeeded()
                    }
                    if phase == .active { model.start() } else if phase == .background { model.stop() }
                    if phase == .background { lock.didEnterBackground() }
                    if phase == .active { Task { await lock.didBecomeActive() } }
                }
        }
    }
}
