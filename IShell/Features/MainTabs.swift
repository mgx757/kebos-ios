import SwiftUI

struct MainTabs: View {
    enum Tab: String { case overview, servers, terminals, settings }

    @Environment(AppModel.self) private var model
    @Environment(ServerStore.self) private var servers
    // `-demoTab terminals` (screenshots) starts on another tab.
    @State private var tab: Tab?

    var body: some View {
        TabView(selection: Binding(get: { tab ?? start }, set: { tab = $0 })) {
            Group {
                if model.paired == nil { PairView() } else { OverviewView() }
            }
            .tabItem { Label(model.paired == nil ? "tab.computer" : "tab.overview", systemImage: "square.grid.2x2") }
            .tag(Tab.overview)
            ServersView()
                .tabItem { Label("tab.servers", systemImage: "server.rack") }
                .tag(Tab.servers)
            if model.paired != nil {
                TerminalsView()
                    .tabItem { Label("tab.terminals", systemImage: "terminal") }
                    .tag(Tab.terminals)
            }
            SettingsView()
                .tabItem { Label("tab.settings", systemImage: "gearshape") }
                .tag(Tab.settings)
        }
        .tint(Ink.amber)
        .toolbarBackground(Ink.chrome, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    }

    /// Where the app opens: a tab named on the command line, else the computer, or the servers when no computer is paired but servers exist.
    private var start: Tab {
        if let named = Tab(rawValue: UserDefaults.standard.string(forKey: "demoTab") ?? "") { return named }
        return model.paired == nil && !servers.servers.isEmpty ? .servers : .overview
    }
}
