import SwiftUI

/// Which computer this phone is paired with, and how to forget it.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppLock.self) private var lock
    @State private var confirmForget = false
    @State private var forgetTarget: PairedPC?
    @State private var lockFailed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if !model.book.isEmpty {
                        Card(title: "settings.computers", trailing: String(model.book.records.count)) {
                            ForEach(Array(model.book.records.enumerated()), id: \.element.pcID) { index, pc in
                                Button { model.switchTo(pc.pcID) } label: {
                                    Row(first: index == 0) {
                                        Image(systemName: pc.pcID == model.paired?.pcID ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(pc.pcID == model.paired?.pcID ? Ink.amber : Ink.text4)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(pc.name).foregroundStyle(Ink.text).lineLimit(1)
                                            Text(verbatim: "\(pc.host):\(pc.port)").font(Face.mono(11)).foregroundStyle(Ink.text3)
                                                .environment(\.layoutDirection, .leftToRight)
                                        }
                                    } trailing: {
                                        if pc.pcID == model.paired?.pcID { StatusPill(link: model.link) }
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(pc.pcID == model.paired?.pcID ? .isSelected : [])
                                .contextMenu {
                                    Button("settings.forgetThis", role: .destructive) { forgetTarget = pc }
                                }
                            }
                            Button { model.addingPC = true } label: {
                                Label("settings.addComputer", systemImage: "plus")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain).foregroundStyle(Ink.amber).padding(14)
                        }
                    } else {
                        Card(title: "settings.computers") {
                            Button { model.addingPC = true } label: {
                                Label("settings.addComputer", systemImage: "plus")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain).foregroundStyle(Ink.amber).padding(14)
                        }
                    }
                    if let pc = model.paired {
                        Card(title: "settings.computer") {
                            Line(first: true, label: "settings.name", value: pc.name)
                            Line(label: "settings.address", value: "\(pc.host):\(pc.port)", mono: true)
                            Line(label: "settings.fingerprint", value: fingerprint(pc.certSha256), mono: true)
                            if model.link == .online {
                                Line(label: "settings.agents", value: model.mayAnswerAgents
                                    ? String(localized: "settings.agentsOn") : String(localized: "settings.agentsOff"))
                            }
                        }
                        Text("settings.fingerprintNote").font(Face.text(12, relativeTo: .caption))
                            .foregroundStyle(Ink.text3).padding(.horizontal, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if model.link == .online, !model.mayAnswerAgents {
                        Text("settings.agentsNote").font(Face.text(12, relativeTo: .caption))
                            .foregroundStyle(Ink.text3).padding(.horizontal, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Card(title: "settings.security") {
                        Toggle("applock.setting", isOn: Binding(
                            get: { lock.isEnabled },
                            set: { on in Task { lockFailed = !(await lock.setEnabled(on)) } }
                        ))
                        .tint(Ink.amber).padding(14)
                    }
                    Text(lockFailed ? LocalizedStringKey("applock.enableFailed") : LocalizedStringKey("applock.settingNote")).font(Face.text(12, relativeTo: .caption))
                        .foregroundStyle(lockFailed ? Ink.stop : Ink.text3).padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Card(title: "settings.about") {
                        Line(first: true, label: "settings.version", value: version, mono: true)
                    }
                    VStack(spacing: 8) {
                        if model.paired != nil {
                            Button("dashboard.forget") { confirmForget = true }
                                .buttonStyle(AmberButton(quiet: true))
                        }
                        Text("dashboard.forgetNote").font(Face.text(12, relativeTo: .caption))
                            .foregroundStyle(Ink.text3).multilineTextAlignment(.center)
                    }
                    .padding(.top, 6)
                }
                .padding(14)
            }
            .inkPage()
            .navigationTitle("tab.settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Ink.chrome, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .confirmationDialog("dashboard.forgetConfirm", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("dashboard.forget", role: .destructive) { model.forget() }
            }
            .confirmationDialog(
                "dashboard.forgetConfirm",
                isPresented: Binding(get: { forgetTarget != nil }, set: { if !$0 { forgetTarget = nil } }),
                titleVisibility: .visible, presenting: forgetTarget
            ) { pc in
                Button("dashboard.forget", role: .destructive) { model.forget(pc.pcID) }
            } message: { pc in
                Text(verbatim: pc.name)
            }
        }
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"
    }

    /// The first 8 bytes in pairs, to compare with the PC at a glance.
    private func fingerprint(_ digest: Data) -> String {
        let bytes = digest.prefix(8).map { String(format: "%02X", $0) }
        return stride(from: 0, to: bytes.count, by: 2).map { bytes[$0 ..< min($0 + 2, bytes.count)].joined() }.joined(separator: " ")
    }
}

private struct Line: View {
    var first = false
    let label: LocalizedStringKey
    let value: String
    var mono = false
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        Row(first: first) {
            Text(label).foregroundStyle(Ink.text2)
        } trailing: {
            Text(value).font(mono ? Face.mono(13) : Face.text(15)).lineLimit(1).minimumScaleFactor(0.7)
                .environment(\.layoutDirection, mono ? .leftToRight : direction)
        }
    }
}
