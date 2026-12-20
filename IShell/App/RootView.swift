import IShellCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.paired == nil, model.isDemo {
            // Screenshots of the pairing screen. Without a computer the app still opens: the servers work on their own.
            PairView()
        } else if model.isDemo, ProcessInfo.processInfo.arguments.contains("-demo-monitor") {
            // For screenshots: a server's monitor with made-up values, on the pane named by `-demoPane`.
            NavigationStack {
                MonitorView(model: MonitorModel(
                    serverName: "web-1", source: .demo,
                    pane: MonitorModel.Pane(rawValue: UserDefaults.standard.string(forKey: "demoPane") ?? "") ?? .overview,
                    authorizer: AlwaysAuthorizer()))
            }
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
