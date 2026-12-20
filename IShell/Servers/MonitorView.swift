import IShellSSH
import SwiftUI

/// Looking at a server: how it is doing, its services, containers, processes and logs. Read-only.
struct MonitorView: View {
    @State var model: MonitorModel
    /// The overview refreshes itself while it is on screen.
    private let refreshSeconds = 10

    var body: some View {
        VStack(spacing: 0) {
            panes
            ScrollView {
                VStack(spacing: 14) {
                    switch model.pane {
                    case .overview: OverviewPane(state: model.overview)
                    case .services: ServicesPane(state: model.services, canAct: model.canAct,
                                                 showLogs: { model.showLogs(of: $0) }, act: { model.request($0) })
                    case .docker: DockerPane(state: model.containers, canAct: model.canAct) { model.request($0) }
                    case .processes: ProcessesPane(processes: model.processes, ports: model.ports)
                    case .logs: LogsPane(model: model)
                    }
                }
                .padding(14)
            }
            .refreshable { await model.load(model.pane) }
        }
        .safeAreaInset(edge: .top, spacing: 0) { OutcomeBanner(model: model) }
        .confirmationDialog(
            model.pending.map { $0.verb.question(target: $0.target, server: model.serverName) } ?? "",
            isPresented: Binding(get: { model.pending != nil }, set: { if !$0 { model.pending = nil } }),
            titleVisibility: .visible, presenting: model.pending
        ) { action in
            Button(action.verb.label, role: action.isDisruptive ? .destructive : nil) { Task { await model.confirm() } }
        } message: { _ in
            Text("monitor.confirmNote")
        }
        .inkPage()
        .navigationTitle(model.serverName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Ink.chrome, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task(id: model.pane) {
            // Load now, and again every few seconds on the overview.
            await model.load(model.pane)
            while model.pane == .overview, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(refreshSeconds))
                if Task.isCancelled { break }
                await model.load(.overview)
            }
        }
    }

    private var panes: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MonitorModel.Pane.allCases) { pane in
                    Button { model.pane = pane } label: {
                        Text(title(pane)).font(Face.text(14, .medium))
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .foregroundStyle(model.pane == pane ? Ink.onAmber : Ink.text2)
                            .background(model.pane == pane ? Ink.amber : Ink.raised, in: Capsule())
                            .overlay(Capsule().stroke(model.pane == pane ? .clear : Ink.line2, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .background(Ink.chrome)
    }

    private func title(_ pane: MonitorModel.Pane) -> LocalizedStringKey {
        switch pane {
        case .overview: "monitor.overview"
        case .services: "monitor.services"
        case .docker: "monitor.docker"
        case .processes: "monitor.processes"
        case .logs: "monitor.logs"
        }
    }
}

// MARK: Shared pieces

/// Says what a pane has when it has no values yet.
private struct Gate<Value, Content: View>: View {
    let state: Load<Value>
    @ViewBuilder var content: (Value) -> Content

    var body: some View {
        switch state {
        case .idle, .loading:
            HStack(spacing: 12) { ProgressView().tint(Ink.amber); Text("monitor.loading") }
                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                .background(Ink.card, in: RoundedRectangle(cornerRadius: Radius.medium))
                .overlay(RoundedRectangle(cornerRadius: Radius.medium).stroke(Ink.line, lineWidth: 1))
        case let .unavailable(why):
            EmptyState(icon: "nosign", title: "monitor.unavailable", message: LocalizedStringKey(why.isEmpty ? " " : why))
        case .failed:
            EmptyState(icon: "wifi.exclamationmark", title: "monitor.failed", message: "monitor.failedNote")
        case let .ready(value):
            content(value)
        }
    }
}

private struct MeterRow: View {
    var first = false
    let label: LocalizedStringKey
    let percent: Double
    let detail: String

    var body: some View {
        let value = min(max(percent, 0), 100)
        let tone = value >= 90 ? Ink.stop : (value >= 75 ? Ink.amber : Ink.go)
        VStack(spacing: 0) {
            if !first { Rectangle().fill(Ink.line).frame(height: 1) }
            VStack(spacing: 8) {
                HStack {
                    Text(label).foregroundStyle(Ink.text2)
                    Spacer()
                    Text(detail).font(Face.mono(12)).foregroundStyle(Ink.text3)
                    Text(String(Int(value.rounded())) + "%").font(Face.mono(13, .medium))
                }
                .environment(\.layoutDirection, .leftToRight)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Ink.raised)
                        Capsule().fill(tone).frame(width: geo.size.width * value / 100)
                    }
                }
                .frame(height: 5)
                .environment(\.layoutDirection, .leftToRight)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
        }
    }
}

private struct ValueRow: View {
    var first = false
    let label: LocalizedStringKey
    let value: String
    var body: some View {
        Row(first: first) {
            Text(label).foregroundStyle(Ink.text2)
        } trailing: {
            Text(value).font(Face.mono(13)).lineLimit(1).minimumScaleFactor(0.7)
                .environment(\.layoutDirection, .leftToRight)
        }
    }
}

enum Fmt {
    /// 1.5 GB, from kilobytes.
    static func size(kb: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(kb) * 1024, countStyle: .binary)
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .binary) + "/s"
    }

    /// "12d 3h" in the language of the phone.
    static func uptime(_ seconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter.string(from: seconds) ?? ""
    }
}

// MARK: Panes

private struct OverviewPane: View {
    let state: Load<ServerOverview>

    var body: some View {
        Gate(state: state) { o in
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    Tile(value: o.uptimeSeconds.map(Fmt.uptime) ?? "–", label: "monitor.uptime")
                    Tile(value: o.load.first.map { String(format: "%.2f", $0) } ?? "–", label: "monitor.load",
                         tone: loadTone(o))
                    Tile(value: o.cpuCount.map(String.init) ?? "–", label: "monitor.cores")
                }
                Card(title: "monitor.machine") {
                    ValueRow(first: true, label: "monitor.host", value: o.host)
                    if !o.os.isEmpty { ValueRow(label: "monitor.os", value: o.os) }
                    if !o.kernel.isEmpty { ValueRow(label: "monitor.kernel", value: o.kernel) }
                    if o.load.count == 3 {
                        ValueRow(label: "monitor.loadAverage", value: o.load.map { String(format: "%.2f", $0) }.joined(separator: "  "))
                    }
                }
                if o.cpuPercent != nil || o.memoryPercent != nil {
                    Card(title: "monitor.usage") {
                        if let cpu = o.cpuPercent {
                            MeterRow(first: true, label: "monitor.cpu", percent: cpu, detail: "")
                        }
                        if let memory = o.memoryPercent, let used = o.memoryUsedKB, let total = o.memoryTotalKB {
                            MeterRow(first: o.cpuPercent == nil, label: "monitor.memory", percent: memory,
                                     detail: Fmt.size(kb: used) + " / " + Fmt.size(kb: total))
                        }
                        if let swap = o.swapTotalKB, swap > 0, let free = o.swapFreeKB {
                            MeterRow(label: "monitor.swap", percent: Double(swap - free) / Double(swap) * 100,
                                     detail: Fmt.size(kb: swap - free) + " / " + Fmt.size(kb: swap))
                        }
                    }
                }
                if let down = o.receiveBytesPerSecond, let up = o.transmitBytesPerSecond {
                    Card(title: "monitor.network") {
                        ValueRow(first: true, label: "monitor.download", value: Fmt.rate(down))
                        ValueRow(label: "monitor.upload", value: Fmt.rate(up))
                    }
                }
                if !o.disks.isEmpty {
                    Card(title: "monitor.disks") {
                        ForEach(Array(o.disks.enumerated()), id: \.element.id) { index, disk in
                            MeterRow(first: index == 0, label: LocalizedStringKey(disk.mount), percent: Double(disk.percent),
                                     detail: Fmt.size(kb: disk.usedKB) + " / " + Fmt.size(kb: disk.totalKB))
                        }
                    }
                }
                if !o.lastLogins.isEmpty {
                    Card(title: "monitor.logins") {
                        ForEach(Array(o.lastLogins.enumerated()), id: \.offset) { index, line in
                            Row(first: index == 0) {
                                Text(line).font(Face.mono(11)).foregroundStyle(Ink.text2).lineLimit(2)
                                    .environment(\.layoutDirection, .leftToRight)
                            } trailing: { EmptyView() }
                        }
                    }
                }
            }
        }
    }

    /// Load per core: past 1 is more work than cores.
    private func loadTone(_ o: ServerOverview) -> Color {
        guard let load = o.load.first, let cores = o.cpuCount, cores > 0 else { return Ink.text }
        let share = load / Double(cores)
        return share >= 1 ? Ink.stop : (share >= 0.7 ? Ink.amber : Ink.go)
    }
}

private struct ServicesPane: View {
    let state: Load<[SystemdUnit]>
    let canAct: Bool
    let showLogs: (String) -> Void
    let act: (ServerAction) -> Void
    @State private var onlyProblems = false

    var body: some View {
        Gate(state: state) { units in
            let failed = units.filter(\.isFailed).count, running = units.filter(\.isRunning).count
            let shown = onlyProblems ? units.filter(\.isFailed) : units
            HStack(spacing: 10) {
                Tile(value: String(running), label: "monitor.running", tone: Ink.go)
                Tile(value: String(failed), label: "monitor.failedUnits", tone: failed > 0 ? Ink.stop : Ink.text)
                Tile(value: String(units.count), label: "monitor.all")
            }
            Toggle("monitor.onlyFailed", isOn: $onlyProblems).tint(Ink.amber)
                .padding(.horizontal, 4)
            if shown.isEmpty {
                EmptyState(icon: "checkmark.circle", title: "monitor.noFailed", message: "monitor.noFailedNote")
            } else {
                Card(title: "monitor.services", trailing: String(shown.count)) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, unit in
                        Menu {
                            Button { showLogs(unit.name) } label: { Label("monitor.showLog", systemImage: "text.alignleft") }
                            if canAct {
                                ForEach(ServiceVerb.allCases, id: \.self) { verb in
                                    Button(role: verb == .stop ? .destructive : nil) { act(.service(unit.name, verb)) } label: {
                                        Label(verb.label, systemImage: verb.symbol)
                                    }
                                }
                            }
                        } label: {
                            Row(first: index == 0) {
                                Dot(color: tone(unit))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(unit.shortName).font(Face.text(15)).lineLimit(1)
                                    if !unit.description.isEmpty {
                                        Text(unit.description).font(Face.text(12, relativeTo: .caption))
                                            .foregroundStyle(Ink.text3).lineLimit(1)
                                    }
                                }
                            } trailing: {
                                Text(unit.sub).font(Face.mono(11)).foregroundStyle(tone(unit))
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text(canAct ? LocalizedStringKey("monitor.tapForActions") : LocalizedStringKey("monitor.tapForLogs"))
                    .font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
            }
        }
    }

    private func tone(_ unit: SystemdUnit) -> Color {
        unit.isFailed ? Ink.stop : (unit.isRunning ? Ink.go : Ink.text3)
    }
}

private struct DockerPane: View {
    let state: Load<[DockerContainer]>
    let canAct: Bool
    let act: (ServerAction) -> Void

    var body: some View {
        Gate(state: state) { containers in
            if containers.isEmpty {
                EmptyState(icon: "shippingbox", title: "monitor.noContainers", message: "monitor.noContainersNote")
            } else {
                Card(title: "monitor.docker", trailing: String(containers.count)) {
                    ForEach(Array(containers.enumerated()), id: \.element.id) { index, container in
                        Menu {
                            ForEach(ServiceVerb.allCases.filter { container.isRunning ? $0 != .start : $0 == .start }, id: \.self) { verb in
                                Button(role: verb == .stop ? .destructive : nil) { act(.container(container.name, verb)) } label: {
                                    Label(verb.label, systemImage: verb.symbol)
                                }
                            }
                        } label: {
                        Row(first: index == 0) {
                            Dot(color: container.isRunning ? Ink.go : Ink.text3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(container.name).font(Face.text(15)).lineLimit(1)
                                Text(container.image).font(Face.mono(11)).foregroundStyle(Ink.text3).lineLimit(1)
                                    .environment(\.layoutDirection, .leftToRight)
                                if !container.ports.isEmpty {
                                    Text(container.ports).font(Face.mono(10)).foregroundStyle(Ink.text4).lineLimit(1)
                                        .environment(\.layoutDirection, .leftToRight)
                                }
                            }
                        } trailing: {
                            Text(container.status).font(Face.text(11)).foregroundStyle(Ink.text3).lineLimit(2)
                                .multilineTextAlignment(.trailing).frame(maxWidth: 120, alignment: .trailing)
                        }
                        .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!canAct)
                    }
                }
            }
        }
    }
}

private struct ProcessesPane: View {
    let processes: Load<[ProcessRow]>
    let ports: Load<[ListeningPort]>

    var body: some View {
        Gate(state: processes) { rows in
            Card(title: "monitor.topProcesses", trailing: "CPU %") {
                ForEach(Array(rows.prefix(12).enumerated()), id: \.element.id) { index, row in
                    Row(first: index == 0) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.command).font(Face.text(14)).lineLimit(1)
                            Text("\(row.user) · \(row.pid) · \(row.elapsed)").font(Face.mono(10)).foregroundStyle(Ink.text3)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    } trailing: {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(String(format: "%.1f", row.cpu)).font(Face.mono(13, .medium))
                            Text(String(format: "%.1f%% mem", row.memory)).font(Face.mono(10)).foregroundStyle(Ink.text3)
                        }
                        .environment(\.layoutDirection, .leftToRight)
                    }
                }
            }
        }
        Gate(state: ports) { list in
            Card(title: "monitor.ports", trailing: String(list.count)) {
                if list.isEmpty { Text("dashboard.noPorts").foregroundStyle(Ink.text3).padding(14) }
                ForEach(Array(list.enumerated()), id: \.element.id) { index, port in
                    Row(first: index == 0) {
                        Text(String(port.port)).font(Face.mono(14, .medium))
                            .environment(\.layoutDirection, .leftToRight)
                        Text(port.process ?? "").font(Face.text(13)).foregroundStyle(Ink.text2)
                    } trailing: {
                        Text(port.address).font(Face.mono(11)).foregroundStyle(Ink.text3)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }
            }
        }
    }
}

private struct LogsPane: View {
    @Bindable var model: MonitorModel
    @State private var search = ""

    var body: some View {
        VStack(spacing: 10) {
            Picker("monitor.logs", selection: $model.logPriority) {
                Text("monitor.logAll").tag(MonitorCommands.Priority.all)
                Text("monitor.logWarnings").tag(MonitorCommands.Priority.warning)
                Text("monitor.logErrors").tag(MonitorCommands.Priority.error)
            }
            .pickerStyle(.segmented)
            .onChange(of: model.logPriority) { _, _ in Task { await model.load(.logs) } }
            if let unit = model.logUnit {
                HStack {
                    Label(unit, systemImage: "line.3.horizontal.decrease").font(Face.mono(12)).foregroundStyle(Ink.amber)
                        .environment(\.layoutDirection, .leftToRight)
                    Spacer()
                    Button("monitor.allLogs") {
                        model.logUnit = nil
                        Task { await model.load(.logs) }
                    }
                    .font(Face.text(13, .medium))
                }
            }
            TextField("monitor.search", text: $search)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(10)
                .background(Ink.well, in: RoundedRectangle(cornerRadius: Radius.small))
                .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(Ink.line2, lineWidth: 1))
            Gate(state: model.logs) { text in
                let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
                    .filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
                if lines.isEmpty {
                    EmptyState(icon: "text.alignleft", title: "monitor.noLogs", message: "monitor.noLogsNote")
                } else {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(lines.suffix(400).enumerated()), id: \.offset) { _, line in
                            Text(line).font(Face.mono(10.5)).foregroundStyle(color(of: line))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .environment(\.layoutDirection, .leftToRight)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(12)
                    .background(Ink.well, in: RoundedRectangle(cornerRadius: Radius.medium))
                    .overlay(RoundedRectangle(cornerRadius: Radius.medium).stroke(Ink.line, lineWidth: 1))
                }
            }
        }
    }

    private func color(of line: String) -> Color {
        let lower = line.lowercased()
        if lower.contains("error") || lower.contains("failed") || lower.contains("fatal") { return Ink.stop }
        if lower.contains("warn") { return Ink.amber }
        return Ink.text2
    }
}

/// What happened to the last action, on top of the screen until dismissed.
private struct OutcomeBanner: View {
    let model: MonitorModel

    var body: some View {
        if model.working {
            HStack(spacing: 10) { ProgressView().tint(Ink.amber); Text("monitor.working") }
                .font(Face.text(14)).padding(12).frame(maxWidth: .infinity).background(Ink.chrome)
        } else if let outcome = model.outcome {
            let shown = text(outcome)
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: shown.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(shown.ok ? Ink.go : Ink.stop)
                VStack(alignment: .leading, spacing: 2) {
                    Text(shown.title).font(Face.text(14, .medium))
                    if let note = shown.note { Text(note).font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text2) }
                }
                Spacer(minLength: 0)
                Button { model.dismissOutcome() } label: { Image(systemName: "xmark") }
                    .foregroundStyle(Ink.text3).accessibilityLabel(Text("monitor.dismiss"))
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Ink.chrome)
        }
    }

    private func text(_ outcome: MonitorModel.Outcome) -> (ok: Bool, title: String, note: String?) {
        switch outcome {
        case let .done(action):
            (true, String(format: String(localized: "monitor.done"), action.verb.label, action.target), nil)
        case .needsPassword: (false, String(localized: "monitor.needsPassword"), String(localized: "monitor.needsPasswordNote"))
        case .noSudo: (false, String(localized: "monitor.noSudo"), nil)
        case .notAllowed: (false, String(localized: "monitor.notAllowed"), String(localized: "monitor.notAllowedNote"))
        case let .refused(line): (false, String(localized: "monitor.refused"), line.isEmpty ? nil : line)
        case .failed: (false, String(localized: "monitor.actionFailed"), nil)
        }
    }
}
