import SwiftUI
import UIKit

/// One server: what we know of it, the key to install, and the way in.
struct ServerScreen: View {
    private let store: ServerStore
    @Environment(\.dismiss) private var dismiss
    @State private var session: ServerSession
    @State private var terminal = false
    @State private var monitor: MonitorModel?
    @State private var monitoring = false
    @State private var confirmDelete = false
    @State private var confirmReset = false
    @State private var copied = false

    init(server: Server, store: ServerStore) {
        self.store = store
        _session = State(initialValue: ServerSession(server: server, store: store))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                statusCard
                Card(title: "servers.details") {
                    line("servers.address", session.server.address, first: true)
                    line("servers.user", session.server.user)
                    Row {
                        Text("servers.login").foregroundStyle(Ink.text2)
                    } trailing: {
                        Label(session.server.auth.title, systemImage: session.server.auth.symbol)
                            .font(Face.text(14)).foregroundStyle(Ink.text)
                    }
                    if let pinned = session.server.pinnedKey {
                        line("servers.hostKey", short(pinned), mono: true)
                    }
                }
                if session.server.pinnedKey != nil {
                    Text("servers.hostKeyNote").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                }
                if let key = session.server.publicKey {
                    Card(title: "servers.publicKey") {
                        Text(key).font(Face.mono(11)).textSelection(.enabled)
                            .environment(\.layoutDirection, .leftToRight)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    }
                    Button {
                        UIPasteboard.general.string = key
                        copied = true
                    } label: {
                        Label(copied ? "servers.copied" : "servers.copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(AmberButton(quiet: true))
                }
                Button("servers.delete", role: .destructive) { confirmDelete = true }
                    .buttonStyle(AmberButton(quiet: true)).padding(.top, 6)
                Text("servers.deleteNote").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
                    .multilineTextAlignment(.center)
            }
            .padding(14)
        }
        .inkPage()
        .navigationTitle(session.server.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Ink.chrome, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .navigationDestination(isPresented: $terminal) { SSHTerminalScreen(session: session) }
        .navigationDestination(isPresented: $monitoring) {
            if let monitor { MonitorView(model: monitor) }
        }
        .confirmationDialog("servers.deleteConfirm", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("servers.delete", role: .destructive) {
                session.disconnect()
                store.remove(session.server.id)
                dismiss()
            }
        }
        .confirmationDialog("servers.resetConfirm", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("servers.reset", role: .destructive) { session.forgetPinnedKey() }
        } message: { Text("servers.resetNote") }
    }

    // MARK: The way in

    @ViewBuilder private var statusCard: some View {
        switch session.state {
        case .idle, .connected:
            Button { open(monitoring: true) } label: { Label("monitor.open", systemImage: "gauge.with.dots.needle.67percent") }
                .buttonStyle(AmberButton())
            Button { open() } label: { Label("servers.open", systemImage: "terminal") }
                .buttonStyle(AmberButton(quiet: true))
        case .connecting:
            Card {
                HStack(spacing: 12) { ProgressView().tint(Ink.amber); Text("servers.connecting") }.padding(14)
            }
        case .askingHostKey:
            if let request = session.hostKeyRequest {
                Card(title: "servers.newServer") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("servers.newServerNote").font(Face.text(14)).foregroundStyle(Ink.text2)
                        Text(request.algorithm).font(Face.mono(12)).foregroundStyle(Ink.text3)
                        Text(request.fingerprint).font(Face.mono(13)).textSelection(.enabled)
                            .environment(\.layoutDirection, .leftToRight)
                        HStack(spacing: 10) {
                            Button("servers.refuse") { session.decide(false) }.buttonStyle(AmberButton(quiet: true))
                            Button("servers.trust") { session.decide(true) }.buttonStyle(AmberButton())
                        }
                    }
                    .padding(14)
                }
            }
        case let .failed(problem):
            failure(problem)
        }
    }

    @ViewBuilder private func failure(_ problem: ServerSession.Problem) -> some View {
        if case let .hostKeyChanged(expected, got) = problem {
            // A hard stop: nothing here connects. Resetting the pin is deliberate, behind a confirmation.
            Card(title: "servers.changedTitle") {
                VStack(alignment: .leading, spacing: 10) {
                    Label("servers.changed", systemImage: "exclamationmark.triangle.fill")
                        .font(Face.text(14, .medium)).foregroundStyle(Ink.stop)
                    Text("servers.changedNote").font(Face.text(13)).foregroundStyle(Ink.text2)
                    labelled("servers.pinned", expected)
                    labelled("servers.offered", got)
                    Button("servers.reset") { confirmReset = true }.buttonStyle(AmberButton(quiet: true))
                }
                .padding(14)
            }
        } else {
            Card(title: "servers.failedTitle") {
                VStack(alignment: .leading, spacing: 10) {
                    Text(message(for: problem)).font(Face.text(14)).foregroundStyle(Ink.text2)
                    if case let .unreachable(why) = problem, !why.isEmpty {
                        Text(why).font(Face.mono(11)).foregroundStyle(Ink.text3)
                    }
                    Button("servers.retry") { open(monitoring: false) }.buttonStyle(AmberButton())
                }
                .padding(14)
            }
        }
    }

    private func message(for problem: ServerSession.Problem) -> LocalizedStringKey {
        switch problem {
        case .hostKeyChanged: "servers.changed"
        case .hostKeyRejected: "servers.error.rejected"
        case .loginRefused: "servers.error.refused"
        case .noCommonAlgorithm: "servers.error.algorithm"
        case .keyUnavailable: "servers.error.keyGone"
        case .faceIDCancelled: "servers.error.faceID"
        case .unreachable: "servers.error.unreachable"
        case .closed: "servers.error.closed"
        }
    }

    private func open(monitoring: Bool = false) {
        Task {
            if !session.isConnected { await session.connect() }
            guard session.state == .connected else { return }
            if monitoring {
                monitor = MonitorModel(serverName: session.server.name, source: .live(session))
                self.monitoring = true
            } else {
                terminal = true
            }
        }
    }

    private func line(_ label: LocalizedStringKey, _ value: String, first: Bool = false, mono: Bool = false) -> some View {
        Row(first: first) {
            Text(label).foregroundStyle(Ink.text2)
        } trailing: {
            Text(value).font(mono ? Face.mono(13) : Face.text(15)).lineLimit(1).minimumScaleFactor(0.7)
                .environment(\.layoutDirection, .leftToRight)
        }
    }

    private func labelled(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Face.text(11, .medium, relativeTo: .caption)).foregroundStyle(Ink.text3).textCase(.uppercase)
            Text(value).font(Face.mono(12)).environment(\.layoutDirection, .leftToRight).textSelection(.enabled)
        }
    }

    /// `SHA256:` and the first 16 characters, enough to compare at a glance.
    private func short(_ fingerprint: String) -> String {
        fingerprint.count > 24 ? String(fingerprint.prefix(24)) + "…" : fingerprint
    }
}
