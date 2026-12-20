import IShellCore
import SwiftUI

/// The PC's terminal sessions; a running one opens live and read-only.
struct TerminalsView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 14) {
                    if model.link != .online { LinkBanner(link: model.link) }
                    if !model.canWatchTerminals {
                        EmptyState(icon: "lock", title: "terminals.offTitle", message: "dashboard.terminalOff")
                    } else if model.dashboard.sessions.isEmpty {
                        EmptyState(icon: "terminal", title: "terminals.noneTitle", message: "terminals.noneNote")
                    } else {
                        Card(title: "terminals.title", trailing: String(model.dashboard.sessions.count)) {
                            ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                                if session.status == .running {
                                    NavigationLink(value: session.id) {
                                        SessionRow(session: session, first: index == 0)
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    SessionRow(session: session, first: index == 0)
                                }
                            }
                        }
                        Text("terminals.readOnly").font(Face.text(12, relativeTo: .caption))
                            .foregroundStyle(Ink.text3).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(14)
            }
            .inkPage()
            .navigationTitle("tab.terminals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Ink.chrome, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { newButton }
                ToolbarItem(placement: .topBarTrailing) { StatusPill(link: model.link) }
            }
            .navigationDestination(for: String.self) { id in
                if let session = model.dashboard.sessions.first(where: { $0.id == id }) {
                    TerminalScreen(session: session)
                }
            }
            .onChange(of: model.justCreated) { _, _ in openCreated() }
            .onChange(of: model.dashboard.sessions) { _, _ in openCreated() }
            .alert(creationTitle, isPresented: failed) {
                Button("terminals.ok", role: .cancel) { model.dismissCreation() }
            } message: {
                Text(creationMessage)
            }
        }
    }

    /// The new terminal opens as soon as the PC's list shows it.
    private func openCreated() {
        guard let id = model.justCreated,
              model.dashboard.sessions.contains(where: { $0.id == id && $0.status == .running }) else { return }
        model.openedCreated()
        path = [id]
    }

    @ViewBuilder private var newButton: some View {
        if model.canCreateTerminals, model.link == .online {
            if model.creation == .creating {
                ProgressView()
            } else {
                Button { model.newTerminal() } label: { Image(systemName: "plus") }
                    .accessibilityLabel("terminals.new")
            }
        }
    }

    private var failed: Binding<Bool> {
        Binding(
            get: { if case .failed = model.creation { return true } else { return false } },
            set: { if !$0 { model.dismissCreation() } })
    }

    private var creationTitle: LocalizedStringKey { "terminals.createFailedTitle" }

    private var creationMessage: LocalizedStringKey {
        guard case let .failed(code) = model.creation else { return "terminals.createFailed" }
        switch code {
        case .permissionDenied?: return "terminals.createDenied"
        case .busy?: return "terminals.createBusy"
        case .rateLimited?: return "terminals.createLimit"
        default: return "terminals.createFailed"
        }
    }

    /// Running ones first.
    private var sessions: [SessionInfo] {
        model.dashboard.sessions.filter { $0.status == .running } + model.dashboard.sessions.filter { $0.status != .running }
    }
}

private struct SessionRow: View {
    let session: SessionInfo
    let first: Bool

    var body: some View {
        let running = session.status == .running
        Row(first: first) {
            Image(systemName: "terminal").font(.system(size: 14))
                .foregroundStyle(running ? Ink.amber : Ink.text4)
                .frame(width: 30, height: 30)
                .background(Ink.raised, in: RoundedRectangle(cornerRadius: Radius.small))
            VStack(alignment: .leading, spacing: 2) {
                Text(session.name).lineLimit(1).foregroundStyle(running ? Ink.text : Ink.text3)
                Text(session.shell).font(Face.mono(11)).foregroundStyle(Ink.text3)
                    .environment(\.layoutDirection, .leftToRight)
            }
        } trailing: {
            HStack(spacing: 8) {
                if running {
                    Dot(color: Ink.go)
                    Image(systemName: "chevron.forward").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Ink.text4)
                } else {
                    Text("terminals.ended").font(Face.text(12, .medium, relativeTo: .caption))
                        .foregroundStyle(Ink.text3)
                }
            }
        }
        .contentShape(Rectangle())
    }
}
