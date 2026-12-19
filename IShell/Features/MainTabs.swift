import SwiftUI

struct MainTabs: View {
    enum Tab: String { case overview, terminals, settings }

    // `-demoTab terminals` (screenshots) starts on another tab.
    @State private var tab = Tab(rawValue: UserDefaults.standard.string(forKey: "demoTab") ?? "") ?? .overview

    var body: some View {
        TabView(selection: $tab) {
            OverviewView()
                .tabItem { Label("tab.overview", systemImage: "square.grid.2x2") }
                .tag(Tab.overview)
            TerminalsView()
                .tabItem { Label("tab.terminals", systemImage: "terminal") }
                .tag(Tab.terminals)
            SettingsView()
                .tabItem { Label("tab.settings", systemImage: "gearshape") }
                .tag(Tab.settings)
        }
        .tint(Ink.amber)
        .toolbarBackground(Ink.chrome, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    }
}
