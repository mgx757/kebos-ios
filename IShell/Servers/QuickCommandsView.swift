import IShellSSH
import SwiftUI

/// The saved commands of one server: run one and see what it printed, add, edit, delete.
struct QuickCommandsView: View {
    let session: ServerSession
    @Environment(QuickCommandStore.self) private var store
    @State private var editing: QuickCommand?
    @State private var adding = false
    @State private var running: QuickCommand?

    private var commands: [QuickCommand] { store.commands(for: session.server.id) }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if commands.isEmpty {
                    EmptyState(icon: "bolt", title: "quick.noneTitle", message: "quick.noneNote")
                    Button("quick.addStarters") { store.addStarters(for: nil) }.buttonStyle(AmberButton())
                } else {
                    Card(title: "quick.title", trailing: String(commands.count)) {
                        ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                            Menu {
                                Button { running = command } label: { Label("quick.run", systemImage: "play.fill") }
                                Button { editing = command } label: { Label("quick.edit", systemImage: "pencil") }
                                Button(role: .destructive) { store.remove(command.id) } label: {
                                    Label("quick.delete", systemImage: "trash")
                                }
                            } label: {
                                Row(first: index == 0) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(command.name).font(Face.text(15)).lineLimit(1)
                                        Text(command.text).font(Face.mono(11)).foregroundStyle(Ink.text3).lineLimit(1)
                                            .environment(\.layoutDirection, .leftToRight)
                                    }
                                } trailing: {
                                    if command.serverId == nil {
                                        Image(systemName: "square.stack.3d.up").font(.footnote).foregroundStyle(Ink.text3)
                                            .accessibilityLabel(Text("quick.allServers"))
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text("quick.tapNote").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                }
            }
            .padding(14)
        }
        .inkPage()
        .navigationTitle("quick.title")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Ink.chrome, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel("quick.add")
            }
        }
        .sheet(isPresented: $adding) { QuickCommandEditor(command: nil, serverId: session.server.id) }
        .sheet(item: $editing) { QuickCommandEditor(command: $0, serverId: session.server.id) }
        .sheet(item: $running) { QuickRunSheet(session: session, command: $0) }
    }
}

/// Adds or changes a command.
private struct QuickCommandEditor: View {
    let command: QuickCommand?
    let serverId: UUID
    @Environment(QuickCommandStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var text = ""
    @State private var onlyHere = false
    @State private var pressReturn = true

    private var draft: QuickCommand {
        QuickCommand(id: command?.id ?? UUID(), name: name, command: text,
                     serverId: onlyHere ? serverId : nil, pressReturn: pressReturn)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Card(title: "quick.command") {
                        TextField("quick.name", text: $name).font(Face.text(15)).padding(14)
                        Divider().overlay(Ink.line)
                        TextEditor(text: $text)
                            .font(Face.mono(13)).frame(minHeight: 110).padding(10)
                            .scrollContentBackground(.hidden)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    Card {
                        Toggle("quick.onlyHere", isOn: $onlyHere).tint(Ink.amber).padding(14)
                        Divider().overlay(Ink.line)
                        Toggle("quick.pressReturn", isOn: $pressReturn).tint(Ink.amber).padding(14)
                    }
                    Text("quick.secretsNote").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                }
                .padding(14)
            }
            .inkPage()
            .navigationTitle(command == nil ? LocalizedStringKey("quick.add") : LocalizedStringKey("quick.edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Ink.chrome, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("servers.cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("quick.save") { store.save(draft); dismiss() }.disabled(!draft.isValid)
                }
            }
            .onAppear {
                guard let command else { return }
                name = command.name
                text = command.command
                onlyHere = command.serverId != nil
                pressReturn = command.pressReturn
            }
        }
    }
}

/// Shows the command, runs it after Face ID and prints what came back.
private struct QuickRunSheet: View {
    let session: ServerSession
    let command: QuickCommand
    @Environment(ActivityLog.self) private var activity
    @Environment(\.dismiss) private var dismiss
    @State private var stage = Stage.ready
    private let authorizer: ActionAuthorizer = ProcessInfo.processInfo.arguments.contains("-demo")
        ? AlwaysAuthorizer() : FaceIDAuthorizer()

    private enum Stage: Equatable {
        case ready, running
        case done(status: Int?, output: String, errors: String, truncated: Bool)
        case failed
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Card(title: "quick.willRun") {
                        Text(command.text).font(Face.mono(13)).textSelection(.enabled)
                            .environment(\.layoutDirection, .leftToRight)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    }
                    switch stage {
                    case .ready:
                        Button { run() } label: { Label("quick.runFaceID", systemImage: "faceid") }.buttonStyle(AmberButton())
                        Text("quick.runNote").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                    case .running:
                        HStack(spacing: 10) { ProgressView().tint(Ink.amber); Text("quick.running") }.padding(14)
                    case let .done(status, output, errors, truncated):
                        Label(status == 0 ? String(localized: "quick.ok") : String(format: String(localized: "quick.exit"), status ?? -1),
                              systemImage: status == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(Face.text(14, .medium)).foregroundStyle(status == 0 ? Ink.go : Ink.stop)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                        if !output.isEmpty { result("quick.output", output) }
                        if !errors.isEmpty { result("quick.errors", errors) }
                        if output.isEmpty, errors.isEmpty {
                            Text("quick.noOutput").font(Face.text(13)).foregroundStyle(Ink.text3)
                        }
                        if truncated {
                            Text("quick.cut").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
                        }
                        Button { run() } label: { Label("quick.again", systemImage: "arrow.clockwise") }
                            .buttonStyle(AmberButton(quiet: true))
                    case .failed:
                        Label("quick.failed", systemImage: "exclamationmark.triangle.fill")
                            .font(Face.text(14)).foregroundStyle(Ink.stop)
                        Button { run() } label: { Label("quick.again", systemImage: "arrow.clockwise") }
                            .buttonStyle(AmberButton(quiet: true))
                    }
                }
                .padding(14)
            }
            .inkPage()
            .navigationTitle(command.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Ink.chrome, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("quick.close") { dismiss() } } }
        }
    }

    private func result(_ title: LocalizedStringKey, _ text: String) -> some View {
        Card(title: title) {
            Text(text).font(Face.mono(11)).textSelection(.enabled)
                .environment(\.layoutDirection, .leftToRight)
                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        }
    }

    private func run() {
        Task {
            guard await authorizer.authorize(reason: String(format: String(localized: "quick.faceIDReason"), command.name, session.server.name)) else { return }
            stage = .running
            do {
                if ProcessInfo.processInfo.arguments.contains("-demo") {
                    try? await Task.sleep(for: .milliseconds(400))
                    stage = .done(status: 0, output: "Filesystem      Size  Used Avail Use% Mounted on\n/dev/vda1        80G   31G   45G  41% /", errors: "", truncated: false)
                    return
                }
                let text = command.text
                let result = try await session.withClient { try await $0.run(text, maxBytes: 64 * 1024) }
                activity.recordRun(named: command.name, on: session.server, ok: result.status == 0)
                stage = .done(status: result.status, output: result.text.trimmingCharacters(in: .whitespacesAndNewlines),
                              errors: result.errorText.trimmingCharacters(in: .whitespacesAndNewlines), truncated: result.truncated)
            } catch {
                activity.recordRun(named: command.name, on: session.server, ok: false)
                stage = .failed
            }
        }
    }
}

/// From inside a terminal: pick a command and it is typed there.
struct QuickCommandPicker: View {
    let session: ServerSession
    @Environment(QuickCommandStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    let commands = store.commands(for: session.server.id)
                    if commands.isEmpty {
                        EmptyState(icon: "bolt", title: "quick.noneTitle", message: "quick.pickNone")
                    } else {
                        Card(title: "quick.title") {
                            ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                                Button {
                                    session.type(command.terminalBytes)
                                    dismiss()
                                } label: {
                                    Row(first: index == 0) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(command.name).font(Face.text(15)).lineLimit(1)
                                            Text(command.text).font(Face.mono(11)).foregroundStyle(Ink.text3).lineLimit(1)
                                                .environment(\.layoutDirection, .leftToRight)
                                        }
                                    } trailing: {
                                        Image(systemName: command.pressReturn ? "return" : "text.cursor")
                                            .font(.footnote).foregroundStyle(Ink.text3)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Text("quick.pickNote").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                    }
                }
                .padding(14)
            }
            .inkPage()
            .navigationTitle("quick.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Ink.chrome, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("quick.close") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
