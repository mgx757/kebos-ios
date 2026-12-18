import IShellCore
import SwiftUI

/// What the PC shows, read-only: health, projects, ports and sessions.
struct DashboardView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmForget = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 14) {
                    LinkBanner(link: model.link)
                    if let health = model.dashboard.health {
                        Card(title: "dashboard.health") {
                            HealthRow(first: true, label: "dashboard.cpu", percent: Int(health.cpuPercent))
                            HealthRow(label: "dashboard.memory", percent: Int(health.memoryUsedPercent))
                            Row {
                                Text("dashboard.appMemory").foregroundStyle(Ink.text2)
                            } trailing: {
                                Text("\(health.appMemoryMb) MB").font(Face.mono(13))
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                        }
                    }
                    Card(title: "dashboard.projects", trailing: count(model.dashboard.projects.count)) {
                        if model.dashboard.projects.isEmpty {
                            Empty(key: "dashboard.noProjects")
                        }
                        ForEach(Array(model.dashboard.projects.enumerated()), id: \.element.id) { index, project in
                            Row(first: index == 0) {
                                Text(project.name).lineLimit(1)
                            } trailing: {
                                StateBadge(state: project.state)
                            }
                        }
                    }
                    if !model.dashboard.alerts.isEmpty {
                        Card(title: "dashboard.alerts") {
                            ForEach(Array(model.dashboard.alerts.enumerated()), id: \.element.id) { index, alert in
                                Row(first: index == 0) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        if let name = model.dashboard.projectName(alert.projectId) {
                                            Text(name).font(Face.text(12, .medium, relativeTo: .caption))
                                                .foregroundStyle(Ink.amber)
                                        }
                                        Text(alert.message)
                                    }
                                } trailing: { EmptyView() }
                            }
                        }
                    }
                    Card(title: "dashboard.ports", trailing: count(model.dashboard.ports.count)) {
                        if model.dashboard.ports.isEmpty { Empty(key: "dashboard.noPorts") }
                        ForEach(Array(model.dashboard.ports.enumerated()), id: \.element.port) { index, port in
                            Row(first: index == 0) {
                                Text(String(port.port)).font(Face.mono(14, .medium)).foregroundStyle(Ink.amber)
                                    .environment(\.layoutDirection, .leftToRight)
                            } trailing: {
                                Text(port.process).font(Face.mono(12)).foregroundStyle(Ink.text3)
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                        }
                    }
                    Card(title: "dashboard.sessions", trailing: count(model.dashboard.sessions.count)) {
                        if model.dashboard.sessions.isEmpty { Empty(key: "dashboard.noSessions") }
                        ForEach(Array(model.dashboard.sessions.enumerated()), id: \.element.id) { index, session in
                            if model.canWatchTerminals && session.status == .running {
                                NavigationLink {
                                    TerminalScreen(session: session)
                                } label: {
                                    SessionRow(session: session, first: index == 0, opens: true)
                                }
                                .buttonStyle(.plain)
                            } else {
                                SessionRow(session: session, first: index == 0, opens: false)
                            }
                        }
                        if !model.canWatchTerminals && !model.dashboard.sessions.isEmpty {
                            Text("dashboard.terminalOff").font(Face.text(12, relativeTo: .caption))
                                .foregroundStyle(Ink.text3)
                                .padding(.horizontal, 14).padding(.vertical, 11)
                        }
                    }
                    VStack(spacing: 8) {
                        Button("dashboard.forget") { confirmForget = true }
                            .buttonStyle(AmberButton(quiet: true))
                        Text("dashboard.forgetNote").font(Face.text(12, relativeTo: .caption))
                            .foregroundStyle(Ink.text3).multilineTextAlignment(.center)
                    }
                    .padding(.top, 6)
                    .id("bottom")
                }
                .padding(14)
            }
            .onAppear {
                // For screenshots of the end of the page.
                if model.isDemo, ProcessInfo.processInfo.arguments.contains("-demo-bottom") {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            }
            .inkPage()
            .navigationTitle(model.paired?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Ink.chrome, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .confirmationDialog("dashboard.forgetConfirm", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("dashboard.forget", role: .destructive) { model.forget() }
            }
        }
    }

    private func count(_ n: Int) -> String? { n == 0 ? nil : String(n) }
}

private struct SessionRow: View {
    let session: SessionInfo
    let first: Bool
    let opens: Bool

    var body: some View {
        Row(first: first) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.name).lineLimit(1)
                Text(session.shell).font(Face.mono(11)).foregroundStyle(Ink.text3)
                    .environment(\.layoutDirection, .leftToRight)
            }
        } trailing: {
            HStack(spacing: 8) {
                Text(session.status == .running ? "dashboard.running" : "dashboard.exited")
                    .font(Face.text(12, .medium, relativeTo: .caption))
                    .foregroundStyle(session.status == .running ? Ink.go : Ink.text3)
                if opens {
                    Image(systemName: "chevron.forward").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Ink.text4)
                }
            }
        }
        .contentShape(Rectangle())
    }
}

private struct Empty: View {
    let key: LocalizedStringKey
    var body: some View {
        Text(key).font(Face.text(13, relativeTo: .footnote)).foregroundStyle(Ink.text3)
            .padding(.horizontal, 14).padding(.bottom, 14)
    }
}

/// Connection state, in the desktop's pill style.
struct LinkBanner: View {
    let link: AppModel.Link

    var body: some View {
        HStack(spacing: 10) {
            switch link {
            case .online:
                Dot(color: Ink.go)
                Text("link.online").foregroundStyle(Ink.go)
                Spacer()
                Text("link.readOnly").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
            case .connecting:
                ProgressView().tint(Ink.amber)
                Text("link.connecting").foregroundStyle(Ink.amber)
                Spacer()
            case .offline:
                Dot(color: Ink.amber)
                Text("link.offline").foregroundStyle(Ink.amber)
                Spacer()
            case .removed:
                Dot(color: Ink.stop)
                VStack(alignment: .leading, spacing: 4) {
                    Text("link.removed").foregroundStyle(Ink.stop)
                    Text("link.removedNote").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text2)
                }
                Spacer()
            }
        }
        .font(Face.text(14, .medium))
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(tint, in: RoundedRectangle(cornerRadius: Radius.medium))
        .overlay(RoundedRectangle(cornerRadius: Radius.medium).stroke(Ink.line, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        switch link {
        case .online: Ink.goWash
        case .connecting, .offline: Ink.amberWash
        case .removed: Ink.stopWash
        }
    }
}

struct Dot: View {
    let color: Color
    var body: some View { Circle().fill(color).frame(width: 8, height: 8) }
}

private struct HealthRow: View {
    var first = false
    let label: LocalizedStringKey
    let percent: Int

    var body: some View {
        let value = min(max(percent, 0), 100)
        let tone = percent >= 90 ? Ink.stop : (percent >= 75 ? Ink.amber : Ink.go)
        VStack(spacing: 0) {
            if !first { Rectangle().fill(Ink.line).frame(height: 1) }
            VStack(spacing: 8) {
                HStack {
                    Text(label).foregroundStyle(Ink.text2)
                    Spacer()
                    Text("\(percent)%").font(Face.mono(13, .medium))
                        .environment(\.layoutDirection, .leftToRight)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Ink.raised)
                        Capsule().fill(tone).frame(width: geo.size.width * Double(value) / 100)
                    }
                }
                .frame(height: 5)
                .environment(\.layoutDirection, .leftToRight)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct StateBadge: View {
    let state: ProjectState

    var body: some View {
        HStack(spacing: 6) {
            switch state {
            case .ready: Dot(color: Ink.go); Text("state.ready").foregroundStyle(Ink.go)
            case .starting: Dot(color: Ink.amber); Text("state.starting").foregroundStyle(Ink.amber)
            case .stopped: Dot(color: Ink.text4); Text("state.stopped").foregroundStyle(Ink.text3)
            }
        }
        .font(Face.text(12, .medium, relativeTo: .caption))
    }
}
