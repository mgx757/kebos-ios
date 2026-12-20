import SwiftUI

/// Which computer this phone is paired with, and how to forget it.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppLock.self) private var lock
    @State private var confirmForget = false
    @State private var lockFailed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if let pc = model.paired {
                        Card(title: "settings.computer") {
                            Line(first: true, label: "settings.name", value: pc.name)
                            Line(label: "settings.address", value: "\(pc.host):\(pc.port)", mono: true)
                            Line(label: "settings.fingerprint", value: fingerprint(pc.certSha256), mono: true)
                        }
                        Text("settings.fingerprintNote").font(Face.text(12, relativeTo: .caption))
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
                        Button("dashboard.forget") { confirmForget = true }
                            .buttonStyle(AmberButton(quiet: true))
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
