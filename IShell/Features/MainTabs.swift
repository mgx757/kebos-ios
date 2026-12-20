import SwiftUI

struct MainTabs: View {
    enum Tab: String { case overview, servers, terminals, activity, settings }

    @Environment(AppModel.self) private var model
    @Environment(ServerStore.self) private var servers
    // `-demoTab terminals` (screenshots) starts on another tab.
    @State private var tab: Tab?

    var body: some View {
        TabView(selection: Binding(get: { tab ?? start }, set: { tab = $0 })) {
            Group {
                if model.paired == nil { PairView() } else { OverviewView() }
            }
            .tabItem { Label(model.paired == nil ? LocalizedStringKey("tab.computer") : LocalizedStringKey("tab.overview"), systemImage: "square.grid.2x2") }
            .tag(Tab.overview)
            ServersView()
                .tabItem { Label("tab.servers", systemImage: "server.rack") }
                .tag(Tab.servers)
            if model.paired != nil {
                TerminalsView()
                    .tabItem { Label("tab.terminals", systemImage: "terminal") }
                    .tag(Tab.terminals)
            }
            ActivityView()
                .tabItem { Label("tab.activity", systemImage: "clock.arrow.circlepath") }
                .tag(Tab.activity)
            SettingsView()
                .tabItem { Label("tab.settings", systemImage: "gearshape") }
                .tag(Tab.settings)
        }
        .tint(Ink.amber)
        .sheet(isPresented: Binding(get: { model.addingPC }, set: { model.addingPC = $0 })) { PairView() }
        .toolbarBackground(Ink.chrome, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    }

    /// Where the app opens: a tab named on the command line, else the computer, or the servers when no computer is paired but servers exist.
    private var start: Tab {
        if let named = Tab(rawValue: UserDefaults.standard.string(forKey: "demoTab") ?? "") { return named }
        return model.paired == nil && !servers.servers.isEmpty ? .servers : .overview
    }
}
