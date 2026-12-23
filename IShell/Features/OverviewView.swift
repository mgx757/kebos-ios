import IShellCore
import SwiftUI

/// What the PC shows, read-only: numbers, health, projects, alerts and ports.
struct OverviewView: View {
    @Environment(AppModel.self) private var model
    // `-demoProject web` (screenshots) opens a project.
    @State private var path: [String] = UserDefaults.standard.string(forKey: "demoProject").map { [$0] } ?? []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 14) {
                    if model.link != .online { LinkBanner(link: model.link) }
                    if model.approvals.request != nil {
                        Button { model.reopenApproval() } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "hand.raised.fill")
                                Text("approval.waiting")
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.forward").font(.system(size: 12))
                            }
                            .font(Face.text(14, .medium)).foregroundStyle(Ink.amber)
                            .padding(.horizontal, 14).padding(.vertical, 11)
                            .background(Ink.amberWash, in: RoundedRectangle(cornerRadius: Radius.medium))
                            .overlay(RoundedRectangle(cornerRadius: Radius.medium).stroke(Ink.amberLine, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                    HStack(spacing: 10) {
                        Tile(value: String(model.dashboard.readyCount) + "/" + String(model.dashboard.projects.count),
                             label: "kpi.projects", tone: Ink.go)
                        Tile(value: String(model.dashboard.runningSessions), label: "kpi.sessions", tone: Ink.amber)
                        Tile(value: String(model.dashboard.ports.count), label: "kpi.ports")
                    }
                    if let health = model.dashboard.health {
                        Card(title: "dashboard.health") {
                            HealthRow(first: true, label: "dashboard.cpu", percent: Int(health.cpuPercent))
                            HealthRow(label: "dashboard.memory", percent: Int(health.memoryUsedPercent))
                            Row {
                                Text("dashboard.appMemory").foregroundStyle(Ink.text2)
                            } trailing: {
                                Text(String(health.appMemoryMb) + " MB").font(Face.mono(13))
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                        }
                    }
                    Card(title: "dashboard.projects", trailing: count(model.dashboard.projects.count)) {
                        if model.dashboard.projects.isEmpty { Empty(key: "dashboard.noProjects") }
                        ForEach(Array(model.dashboard.projects.enumerated()), id: \.element.id) { index, project in
                            NavigationLink(value: project.id) {
                                Row(first: index == 0) {
                                    Initial(name: project.name)
                                    Text(project.name).lineLimit(1)
                                } trailing: {
                                    StateBadge(state: project.state)
                                    Image(systemName: "chevron.forward").font(.system(size: 12))
                                        .foregroundStyle(Ink.text4)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if !model.dashboard.alerts.isEmpty {
                        Card(title: "dashboard.alerts", trailing: count(model.dashboard.alerts.count)) {
                            ForEach(Array(model.dashboard.alerts.enumerated()), id: \.element.id) { index, alert in
                                Row(first: index == 0) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 14)).foregroundStyle(Ink.amber)
                                    VStack(alignment: .leading, spacing: 2) {
                                        if let name = model.dashboard.projectName(alert.projectId) {
                                            Text(name).font(Face.text(12, .medium, relativeTo: .caption))
                                                .foregroundStyle(Ink.amber)
                                        }
                                        Text(alert.message).font(Face.text(14))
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
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(14)
            }
            .inkPage()
            .navigationTitle(model.paired?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Ink.chrome, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { StatusPill(link: model.link) }
            }
            .navigationDestination(for: String.self) { id in ProjectView(projectId: id) }
        }
    }

    private func count(_ n: Int) -> String? { n == 0 ? nil : String(n) }
}

private struct Empty: View {
    let key: LocalizedStringKey
    var body: some View {
        Text(key).font(Face.text(13, relativeTo: .footnote)).foregroundStyle(Ink.text3)
            .padding(.horizontal, 14).padding(.bottom, 14)
    }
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
                    Text(String(percent) + "%").font(Face.mono(13, .medium))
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

struct StateBadge: View {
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
