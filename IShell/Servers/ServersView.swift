import SwiftUI

/// The servers this phone can log in to over SSH, with or without a computer paired.
struct ServersView: View {
    @Environment(ServerStore.self) private var store
    @State private var adding = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if store.servers.isEmpty {
                        EmptyState(icon: "server.rack", title: "servers.noneTitle", message: "servers.noneNote")
                        Button { adding = true } label: { Label("servers.add", systemImage: "plus") }
                            .buttonStyle(AmberButton())
                    } else {
                        Card(title: "servers.title", trailing: String(store.servers.count)) {
                            ForEach(Array(store.servers.enumerated()), id: \.element.id) { index, server in
                                NavigationLink {
                                    ServerScreen(server: server, store: store)
                                } label: {
                                    ServerRow(server: server, first: index == 0)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(14)
            }
            .inkPage()
            .navigationTitle("tab.servers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Ink.chrome, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { adding = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("servers.add")
                }
            }
            .sheet(isPresented: $adding) { AddServerView() }
        }
    }
}

private struct ServerRow: View {
    let server: Server
    let first: Bool

    var body: some View {
        Row(first: first) {
            HStack(spacing: 10) {
                Initial(name: server.name)
                VStack(alignment: .leading, spacing: 2) {
                    Text(server.name).font(Face.text(15, .medium)).lineLimit(1)
                    Text(server.login).font(Face.mono(12)).foregroundStyle(Ink.text3).lineLimit(1)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
        } trailing: {
            Image(systemName: server.auth.symbol).font(.system(size: 13)).foregroundStyle(Ink.text3)
            Image(systemName: "chevron.forward").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.text4)
        }
        .contentShape(Rectangle())
    }
}

extension Server.Auth {
    var symbol: String {
        switch self {
        case .secureEnclave: "lock.shield"
        case .software, .ed25519: "key"
        case .password: "textformat.abc"
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .secureEnclave: "servers.auth.enclave"
        case .software, .ed25519: "servers.auth.key"
        case .password: "servers.auth.password"
        }
    }

    /// The same words as a plain string.
    var name: String {
        switch self {
        case .secureEnclave: String(localized: "servers.auth.enclave")
        case .software, .ed25519: String(localized: "servers.auth.key")
        case .password: String(localized: "servers.auth.password")
        }
    }
}
