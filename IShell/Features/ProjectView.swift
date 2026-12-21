import IShellCore
import SwiftUI

/// One project of the PC: its state, start / stop / restart, and its run logs.
/// An action needs the PC's "actions" setting for this phone, and each one
/// asks for Face ID.
struct ProjectView: View {
    let projectId: String
    @Environment(AppModel.self) private var model
    @State private var pending: Client.ProjectActionKind?

    private var project: ProjectInfo? { model.dashboard.projects.first { $0.id == projectId } }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if model.link != .online { LinkBanner(link: model.link) }
                if let project {
                    Card {
                        Row(first: true) {
                            Initial(name: project.name)
                            Text(project.name).lineLimit(1)
                        } trailing: {
                            StateBadge(state: project.state)
                        }
                    }
                    if model.canControlProjects {
                        controls(project)
                        outcome
                        Card(title: "control.project.logs") {
                            NavigationLink {
                                LogsListView(projectId: projectId, name: project.name)
                            } label: {
                                Row(first: true) {
                                    Image(systemName: "doc.text").foregroundStyle(Ink.amber)
                                    Text("control.project.runLogs")
                                } trailing: {
                                    Image(systemName: "chevron.forward").font(.system(size: 12))
                                        .foregroundStyle(Ink.text4)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        Text("control.project.faceNote").font(Face.text(12, relativeTo: .caption))
                            .foregroundStyle(Ink.text3).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    } else {
                        EmptyState(icon: "lock", title: "control.project.offTitle", message: "control.project.offNote")
                    }
                } else {
                    EmptyState(icon: "questionmark.folder", title: "control.project.goneTitle", message: "control.project.goneNote")
                }
            }
            .padding(14)
        }
        .inkPage()
        .navigationTitle(project?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Ink.chrome, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .onDisappear { model.dismissOutcome(projectId) }
        .confirmationDialog(
            "control.project.confirm", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible, presenting: pending
        ) { kind in
            Button(verb(kind), role: kind == .stop ? .destructive : nil) { model.perform(kind, on: projectId) }
        } message: { _ in
            Text(verbatim: project?.name ?? "")
        }
    }

    @ViewBuilder private func controls(_ project: ProjectInfo) -> some View {
        let busy = model.control.isBusy(projectId) || model.link != .online
        let stopped = project.state == .stopped
        VStack(spacing: 10) {
            Button { pending = .start } label: { Label("control.project.start", systemImage: "play.fill") }
                .buttonStyle(AmberButton()).disabled(busy || !stopped)
            HStack(spacing: 10) {
                Button { pending = .restart } label: { Label("control.project.restart", systemImage: "arrow.clockwise") }
                    .buttonStyle(AmberButton(quiet: true)).disabled(busy || stopped)
                Button { pending = .stop } label: { Label("control.project.stop", systemImage: "stop.fill") }
                    .buttonStyle(AmberButton(quiet: true)).disabled(busy || stopped)
            }
        }
        .opacity(busy ? 0.6 : 1)
    }

    @ViewBuilder private var outcome: some View {
        switch model.control.outcome(of: projectId) {
        case nil:
            EmptyView()
        case .working?:
            Banner(tone: Ink.amber, icon: nil) { Text("control.project.working") }
        case let .done(state)?:
            Banner(tone: Ink.go, icon: "checkmark.circle.fill") {
                Text(state == .stopped ? LocalizedStringKey("control.project.doneStopped") : LocalizedStringKey("control.project.doneStarting"))
            }
        case let .failed(code)?:
            Banner(tone: Ink.stop, icon: "xmark.octagon.fill") { Text(failure(code)) }
        }
    }

    private func verb(_ kind: Client.ProjectActionKind) -> LocalizedStringKey {
        switch kind {
        case .start: "control.project.start"
        case .stop: "control.project.stop"
        case .restart: "control.project.restart"
        }
    }

    private func failure(_ code: WireCode?) -> LocalizedStringKey {
        switch code {
        case .permissionDenied?: "control.project.denied"
        case .notFound?: "control.project.gone"
        case .authFailed?: "control.project.authFailed"
        case .alreadyRunning?: "control.project.already"
        default: "control.project.noAnswer"
        }
    }
}

/// A line that says how an action went.
private struct Banner<Content: View>: View {
    let tone: Color
    let icon: String?
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) {
            if let icon { Image(systemName: icon) } else { ProgressView().tint(tone) }
            content
            Spacer(minLength: 0)
        }
        .font(Face.text(14, .medium))
        .foregroundStyle(tone)
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tone.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.medium))
    }
}

/// The runs of a project that have a log, newest first.
struct LogsListView: View {
    let projectId: String
    let name: String
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if model.link != .online { LinkBanner(link: model.link) }
                switch model.logLists[projectId] {
                case nil, .loading?:
                    ProgressView().tint(Ink.amber).padding(.top, 40)
                case let .failed(code)?:
                    EmptyState(
                        icon: "exclamationmark.triangle",
                        title: "control.project.logsFailed",
                        message: code == .permissionDenied ? "control.project.denied" : "control.project.noAnswer")
                case let .ready(logs)?:
                    if logs.isEmpty {
                        EmptyState(icon: "doc", title: "control.project.noLogs", message: "control.project.noLogsNote")
                    } else {
                        Card(title: "control.project.runLogs", trailing: String(logs.count)) {
                            ForEach(Array(logs.enumerated()), id: \.element.id) { index, log in
                                NavigationLink {
                                    LogTextView(projectId: projectId, log: log)
                                } label: {
                                    Row(first: index == 0) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(Date(timeIntervalSince1970: TimeInterval(log.startedAt)).formatted(
                                                date: .abbreviated, time: .shortened))
                                            Text(ByteCountFormatter.string(fromByteCount: Int64(log.size), countStyle: .file))
                                                .font(Face.mono(11)).foregroundStyle(Ink.text3)
                                        }
                                    } trailing: {
                                        Image(systemName: "chevron.forward").font(.system(size: 12))
                                            .foregroundStyle(Ink.text4)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(14)
        }
        .inkPage()
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Ink.chrome, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .onAppear { model.loadLogs(of: projectId) }
    }
}

/// One run's log as text. The end comes first, in one signed piece; earlier
/// pieces are asked for on request, each with its own Face ID.
struct LogTextView: View {
    let projectId: String
    let log: LogInfo
    @Environment(AppModel.self) private var model

    private var view: AppModel.LogView? { model.logViews[log.id] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let view, view.pieces.earlierRequest != nil, !view.loading {
                    Button { model.readLog(log, of: projectId, piece: .earlier) } label: {
                        Label("control.project.earlier", systemImage: "arrow.up.to.line")
                    }
                    .buttonStyle(AmberButton(quiet: true))
                }
                if let view, !view.pieces.pieces.isEmpty {
                    Text(verbatim: view.pieces.text)
                        .font(Face.mono(12))
                        .textSelection(.enabled)
                        .environment(\.layoutDirection, .leftToRight)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if let view, !view.loading, view.failed == nil {
                    Text("control.project.logEmpty").foregroundStyle(Ink.text3)
                }
                if view?.loading ?? true {
                    HStack { ProgressView().tint(Ink.amber); Text("control.project.waitingLog").foregroundStyle(Ink.text3) }
                }
                if let code = view?.failed {
                    Text(code == .permissionDenied ? LocalizedStringKey("control.project.denied") : LocalizedStringKey("control.project.noAnswer"))
                        .foregroundStyle(Ink.stop)
                    Button { model.readLog(log, of: projectId) } label: { Label("control.project.retry", systemImage: "arrow.clockwise") }
                        .buttonStyle(AmberButton(quiet: true))
                }
                if let view, view.pieces.laterRequest != nil, !view.loading, !view.pieces.pieces.isEmpty {
                    Button { model.readLog(log, of: projectId, piece: .later) } label: {
                        Label("control.project.later", systemImage: "arrow.down.to.line")
                    }
                    .buttonStyle(AmberButton(quiet: true))
                }
                Text("control.project.logNote").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
            }
            .padding(14)
        }
        .inkPage()
        .navigationTitle(Text(Date(timeIntervalSince1970: TimeInterval(log.startedAt)).formatted(date: .abbreviated, time: .shortened)))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Ink.chrome, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .onAppear { model.readLog(log, of: projectId) }
        .onDisappear { model.closeLog(log.id) }
    }
}
