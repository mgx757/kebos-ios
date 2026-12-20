import IShellSSH
import SwiftUI
import UIKit

/// "Why can't I connect?": goes through the steps one by one and says where it stops.
struct ConnectionCheckSheet: View {
    let session: ServerSession
    @Environment(\.dismiss) private var dismiss
    @State private var steps: [Step] = []
    @State private var running = false
    @State private var copied = false

    struct Step: Identifiable {
        enum Outcome { case ok, bad, note }
        let id = UUID()
        let title: String
        let detail: String
        let outcome: Outcome
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if steps.isEmpty, !running {
                        EmptyState(icon: "stethoscope", title: "check.title", message: "check.note")
                    }
                    if !steps.isEmpty {
                        Card(title: "check.results") {
                            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                                Row(first: index == 0) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(step.title).font(Face.text(15))
                                        if !step.detail.isEmpty {
                                            Text(step.detail).font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
                                                .environment(\.layoutDirection, .leftToRight)
                                        }
                                    }
                                } trailing: {
                                    switch step.outcome {
                                    case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(Ink.go)
                                    case .bad: Image(systemName: "xmark.octagon.fill").foregroundStyle(Ink.stop)
                                    case .note: Image(systemName: "info.circle").foregroundStyle(Ink.text3)
                                    }
                                }
                            }
                        }
                    }
                    if running {
                        HStack(spacing: 10) { ProgressView().tint(Ink.amber); Text("check.running") }.padding(14)
                    }
                    Button { Task { await run() } } label: {
                        Label(steps.isEmpty ? LocalizedStringKey("check.start") : LocalizedStringKey("check.again"), systemImage: "play.fill")
                    }
                    .buttonStyle(AmberButton()).disabled(running)
                    if !steps.isEmpty, !running {
                        Button {
                            UIPasteboard.general.string = report
                            copied = true
                        } label: {
                            Label(copied ? LocalizedStringKey("servers.copied") : LocalizedStringKey("check.copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(AmberButton(quiet: true))
                        Text("check.copyNote").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                    }
                }
                .padding(14)
            }
            .inkPage()
            .navigationTitle(session.server.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Ink.chrome, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("quick.close") { dismiss() } } }
        }
    }

    /// Plain text for a bug report: the steps and how they went. No key, no password, no output of any command.
    private var report: String {
        steps.map { "\($0.outcome == .ok ? "OK " : $0.outcome == .bad ? "BAD" : "-- ") \($0.title)\($0.detail.isEmpty ? "" : ": \($0.detail)")" }
            .joined(separator: "\n")
    }

    private func run() async {
        copied = false
        running = true
        steps = []
        defer { running = false }
        let server = session.server
        steps.append(Step(title: String(localized: "check.server"), detail: server.login, outcome: .note))

        // Starting over, so the result is about now and not about a connection that is already open.
        session.disconnect()
        let began = Date()
        await session.connect()
        let connectMs = Int(Date().timeIntervalSince(began) * 1000)

        switch session.state {
        case .connected:
            steps.append(Step(title: String(localized: "check.reached"), detail: "\(connectMs) ms", outcome: .ok))
            steps.append(Step(title: String(localized: "check.hostKey"), detail: server.pinnedKey == nil ? String(localized: "check.hostKeyNew") : String(localized: "check.hostKeyMatches"), outcome: .ok))
            steps.append(Step(title: String(localized: "check.login"), detail: server.auth.name, outcome: .ok))
            if let ms = await roundTrip() {
                steps.append(Step(title: String(localized: "check.roundTrip"), detail: "\(ms) ms", outcome: ms > 800 ? .note : .ok))
            } else {
                steps.append(Step(title: String(localized: "check.roundTrip"), detail: String(localized: "check.noAnswer"), outcome: .bad))
            }
        case .askingHostKey:
            steps.append(Step(title: String(localized: "check.reached"), detail: "\(connectMs) ms", outcome: .ok))
            steps.append(Step(title: String(localized: "check.hostKey"), detail: String(localized: "check.hostKeyAsk"), outcome: .note))
        case let .failed(problem):
            let reached: Bool = { if case .unreachable = problem { false } else { true } }()
            steps.append(Step(title: String(localized: "check.reached"), detail: reached ? "\(connectMs) ms" : "", outcome: reached ? .ok : .bad))
            steps.append(Step(title: String(localized: "check.stopped"), detail: problem.sentence, outcome: .bad))
        default:
            steps.append(Step(title: String(localized: "check.stopped"), detail: String(localized: "servers.error.closed"), outcome: .bad))
        }
    }

    /// The middle of three trivial commands: one round trip is noise.
    private func roundTrip() async -> Int? {
        var times: [Int] = []
        for _ in 0 ..< 3 {
            let began = Date()
            guard (try? await session.withClient { try await $0.run("true", maxBytes: 64) }) != nil else { return nil }
            times.append(Int(Date().timeIntervalSince(began) * 1000))
        }
        return times.sorted()[1]
    }
}
