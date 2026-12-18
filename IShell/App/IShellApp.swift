import SwiftUI

@main
struct IShellApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    init() { Face.registerFonts() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(Ink.amber)
                .onChange(of: phase, initial: true) { _, phase in
                    // iOS ends a connection a few seconds after the app leaves
                    // the screen, so the app closes it itself and opens it again.
                    if phase == .active { model.start() } else if phase == .background { model.stop() }
                }
        }
    }
}
