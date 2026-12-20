import IShellCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.paired == nil, model.isDemo {
            // Screenshots of the pairing screen. Without a computer the app still opens: the servers work on their own.
            PairView()
        } else if model.isDemo, ProcessInfo.processInfo.arguments.contains("-demo-terminal"),
                  let session = model.dashboard.sessions.first {
            NavigationStack { TerminalScreen(session: session) }
                .task {
                    // For screenshots: the state with a write window open.
                    if ProcessInfo.processInfo.arguments.contains("-demo-typing") { model.startTyping(session.id) }
                }
        } else {
            MainTabs()
        }
    }
}
