import IShellCore
import SwiftUI

/// What the PC shows, read-only: health, projects, ports and sessions.
struct DashboardView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmForget = false

    var body: some View {
        NavigationStack {
            List {
                statusSection
                if let health = model.dashboard.health {
                    Section("dashboard.health") {
                        HealthRow(label: "dashboard.cpu", percent: Int(health.cpuPercent))
                        HealthRow(label: "dashboard.memory", percent: Int(health.memoryUsedPercent))
                        LabeledContent("dashboard.appMemory") {
                            Text("\(health.appMemoryMb) MB").environment(\.layoutDirection, .leftToRight)
                        }
                    }
                }
                Section("dashboard.projects") {
                    if model.dashboard.projects.isEmpty {
                        Text("dashboard.noProjects").foregroundStyle(.secondary)
                    }
                    ForEach(model.dashboard.projects, id: \.id) { project in
                        HStack {
                            Text(project.name)
                            Spacer()
                            StateBadge(state: project.state)
                        }
                    }
                }
                if !model.dashboard.alerts.isEmpty {
                    Section("dashboard.alerts") {
                        ForEach(model.dashboard.alerts) { alert in
                            VStack(alignment: .leading, spacing: 2) {
                                if let name = model.dashboard.projectName(alert.projectId) {
                                    Text(name).font(.caption).foregroundStyle(.secondary)
                                }
                                Text(alert.message)
                            }
                        }
                    }
                }
                Section("dashboard.ports") {
                    if model.dashboard.ports.isEmpty {
                        Text("dashboard.noPorts").foregroundStyle(.secondary)
                    }
                    ForEach(model.dashboard.ports, id: \.port) { port in
                        LabeledContent {
                            Text(port.process).foregroundStyle(.secondary)
                                .environment(\.layoutDirection, .leftToRight)
                        } label: {
                            Text(String(port.port)).monospacedDigit()
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                }
                Section("dashboard.sessions") {
                    if model.dashboard.sessions.isEmpty {
                        Text("dashboard.noSessions").foregroundStyle(.secondary)
                    }
                    ForEach(model.dashboard.sessions, id: \.id) { session in
                        LabeledContent {
                            Text(session.status == .running ? "dashboard.running" : "dashboard.exited")
                                .foregroundStyle(.secondary)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(session.name)
                                Text(session.shell).font(.caption).foregroundStyle(.secondary)
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                        }
                    }
                }
                Section {
                    Button("dashboard.forget", role: .destructive) { confirmForget = true }
                } footer: {
                    Text("dashboard.forgetNote")
                }
            }
            .navigationTitle(model.paired?.name ?? "")
            .confirmationDialog("dashboard.forgetConfirm", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("dashboard.forget", role: .destructive) { model.forget() }
            }
        }
    }

    @ViewBuilder private var statusSection: some View {
        Section {
            switch model.link {
            case .online:
                Label("link.online", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .connecting:
                HStack(spacing: 12) { ProgressView(); Text("link.connecting") }
            case .offline:
                Label("link.offline", systemImage: "wifi.slash").foregroundStyle(.orange)
            case .removed:
                VStack(alignment: .leading, spacing: 8) {
                    Label("link.removed", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text("link.removedNote").font(.footnote)
                }
            }
        } footer: {
            if model.link == .online { Text("link.readOnly") }
        }
    }
}

private struct HealthRow: View {
    let label: LocalizedStringKey
    let percent: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label)
                Spacer()
                Text("\(percent)%").monospacedDigit().environment(\.layoutDirection, .leftToRight)
            }
            ProgressView(value: Double(min(max(percent, 0), 100)), total: 100)
                .tint(percent >= 90 ? Color.red : (percent >= 75 ? Color.orange : Color.accentColor))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct StateBadge: View {
    let state: ProjectState

    var body: some View {
        switch state {
        case .ready: Label("state.ready", systemImage: "circle.fill").foregroundStyle(.green)
        case .starting: Label("state.starting", systemImage: "circle.dotted").foregroundStyle(.orange)
        case .stopped: Label("state.stopped", systemImage: "circle").foregroundStyle(.secondary)
        }
    }
}
