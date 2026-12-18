import IShellCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.paired == nil {
            PairView()
        } else if model.isDemo, ProcessInfo.processInfo.arguments.contains("-demo-terminal"),
                  let session = model.dashboard.sessions.first {
            NavigationStack { TerminalScreen(session: session) }
        } else {
            DashboardView()
        }
    }
}
