import SwiftUI

/// What this phone did on servers, newest first. Names and results only.
struct ActivityView: View {
    @Environment(ActivityLog.self) private var log
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if log.entries.isEmpty {
                        EmptyState(icon: "clock.arrow.circlepath", title: "activity.noneTitle", message: "activity.noneNote")
                    } else {
                        Card(title: "activity.title", trailing: String(log.entries.count)) {
                            ForEach(Array(log.entries.prefix(100).enumerated()), id: \.element.id) { index, entry in
                                Row(first: index == 0) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.target).font(Face.mono(13)).lineLimit(1)
                                            .environment(\.layoutDirection, .leftToRight)
                                        Text("\(entry.serverName) · \(entry.date.formatted(date: .abbreviated, time: .shortened))")
                                            .font(Face.text(11)).foregroundStyle(Ink.text3).lineLimit(1)
                                    }
                                } trailing: {
                                    Label(ActivityEntry.verbLabel(entry.verb), systemImage: entry.ok ? "checkmark" : "xmark")
                                        .font(Face.text(12)).foregroundStyle(entry.ok ? Ink.go : Ink.stop)
                                }
                            }
                        }
                        Text("activity.note").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                        Button("activity.clear", role: .destructive) { confirmClear = true }
                            .buttonStyle(AmberButton(quiet: true))
                    }
                }
                .padding(14)
            }
            .inkPage()
            .navigationTitle("tab.activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Ink.chrome, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .confirmationDialog("activity.clearConfirm", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("activity.clear", role: .destructive) { log.clear() }
            }
        }
    }
}
