import IShellSSH
import SwiftUI
import UIKit

/// One server: what we know of it, the key to install, and the way in.
struct ServerScreen: View {
    private let store: ServerStore
    @Environment(\.dismiss) private var dismiss
    @Environment(ActivityLog.self) private var activity
    @Environment(QuickCommandStore.self) private var quick
    @State private var session: ServerSession
    @State private var terminal = false
    @State private var monitor: MonitorModel?
    @State private var monitoring = false
    @State private var commands = false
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
                controlCard
                recentCard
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
        .navigationDestination(isPresented: $commands) { QuickCommandsView(session: session) }
        .navigationDestination(isPresented: $monitoring) {
            if let monitor { MonitorView(model: monitor) }
        }
        .confirmationDialog("servers.deleteConfirm", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("servers.delete", role: .destructive) {
                session.disconnect()
                quick.removeAll(for: session.server.id)
                store.remove(session.server.id)
                dismiss()
            }
        }
        .confirmationDialog("servers.resetConfirm", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("servers.reset", role: .destructive) { session.forgetPinnedKey() }
        } message: { Text("servers.resetNote") }
    }

    // MARK: Control

    @State private var levelFailed = false

    private var controlCard: some View {
        VStack(spacing: 8) {
            Card(title: "control.title") {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("control.title", selection: Binding(
                        get: { session.server.controlLevel },
                        set: { change(to: $0) })
                    ) {
                        Text("control.watch").tag(ControlLevel.watch)
                        Text("control.services").tag(ControlLevel.services)
                    }
                    .pickerStyle(.segmented)
                    Text(session.server.controlLevel == .watch ? "control.watchNote" : "control.servicesNote")
                        .font(Face.text(13)).foregroundStyle(Ink.text2)
                    if levelFailed {
                        Label("control.faceIDFailed", systemImage: "faceid").font(Face.text(12)).foregroundStyle(Ink.stop)
                    }
                }
                .padding(14)
            }
            Text("control.terminalNote").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
        }
    }

    /// Raising the level asks for Face ID; lowering it does not.
    private func change(to level: ControlLevel) {
        levelFailed = false
        guard level > session.server.controlLevel else { session.setLevel(level); return }
        Task {
            if await FaceIDAuthorizer().authorize(reason: String(localized: "control.faceIDReason")) {
                session.setLevel(level)
            } else {
                levelFailed = true
            }
        }
    }

    @ViewBuilder private var recentCard: some View {
        let recent = activity.recent(for: session.server.id, limit: 5)
        if !recent.isEmpty {
            Card(title: "control.recent") {
                ForEach(Array(recent.enumerated()), id: \.element.id) { index, entry in
                    Row(first: index == 0) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.target).font(Face.mono(13)).lineLimit(1)
                                .environment(\.layoutDirection, .leftToRight)
                            Text(entry.date, style: .relative).font(Face.text(11)).foregroundStyle(Ink.text3)
                        }
                    } trailing: {
                        Label(verbName(entry.verb), systemImage: entry.ok ? "checkmark" : "xmark")
                            .font(Face.text(12)).foregroundStyle(entry.ok ? Ink.go : Ink.stop)
                    }
                }
            }
        }
    }

    private func verbName(_ raw: String) -> String {
        raw == "run" ? String(localized: "quick.ran") : (ServiceVerb(rawValue: raw) ?? .restart).label
    }

    // MARK: The way in

    @ViewBuilder private var statusCard: some View {
        switch session.state {
        case .idle, .connected:
            Button { open(monitoring: true) } label: { Label("monitor.open", systemImage: "gauge.with.dots.needle.67percent") }
                .buttonStyle(AmberButton())
            Button { open() } label: { Label("servers.open", systemImage: "terminal") }
                .buttonStyle(AmberButton(quiet: true))
            Button { openCommands() } label: { Label("quick.title", systemImage: "bolt") }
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

    private func openCommands() {
        Task {
            if !session.isConnected { await session.connect() }
            guard session.state == .connected else { return }
            commands = true
        }
    }

    private func open(monitoring: Bool = false) {
        Task {
            if !session.isConnected { await session.connect() }
            guard session.state == .connected else { return }
            if monitoring {
                let server = session.server
                monitor = MonitorModel(serverName: server.name, source: .live(session),
                                       record: { activity.record($0, on: server, ok: $1) })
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
