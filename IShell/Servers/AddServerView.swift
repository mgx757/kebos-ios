import SwiftUI
import UIKit

/// Adds a server: where it is, who to log in as, and how (a new key, a key from a file, or a password).
struct AddServerView: View {
    @Environment(ServerStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private enum Method: String, CaseIterable { case newKey, importKey, password }

    @State private var name = ""
    @State private var host = ""
    @State private var port = "22"
    @State private var user = ""
    @State private var method = Method.newKey
    @State private var keyText = ""
    @State private var password = ""
    @State private var error: LocalizedStringKey?
    @State private var saving = false
    /// After saving with a new key: the line to put on the server.
    @State private var created: Server?

    var body: some View {
        NavigationStack {
            Group {
                if let created {
                    KeyReady(server: created) { dismiss() }
                } else {
                    form
                }
            }
            .inkPage()
            .navigationTitle(created == nil ? LocalizedStringKey("servers.add") : LocalizedStringKey("servers.keyReady"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Ink.chrome, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                if created == nil {
                    ToolbarItem(placement: .topBarLeading) { Button("servers.cancel") { dismiss() } }
                }
            }
        }
    }

    private var form: some View {
        ScrollView {
            VStack(spacing: 14) {
                Card(title: "servers.where") {
                    field("servers.name", $name, first: true)
                    field("servers.host", $host, mono: true)
                    field("servers.port", $port, mono: true, keyboard: .numberPad)
                    field("servers.user", $user, mono: true)
                }
                Card(title: "servers.how") {
                    Picker("servers.how", selection: $method) {
                        Text("servers.method.newKey").tag(Method.newKey)
                        Text("servers.method.import").tag(Method.importKey)
                        Text("servers.method.password").tag(Method.password)
                    }
                    .pickerStyle(.segmented)
                    .padding(14)
                    switch method {
                    case .newKey:
                        note("servers.method.newKeyNote")
                    case .importKey:
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("servers.keyPaste", text: $keyText, axis: .vertical)
                                .font(Face.mono(12)).lineLimit(4...8)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .environment(\.layoutDirection, .leftToRight)
                                .padding(10)
                                .background(Ink.well, in: RoundedRectangle(cornerRadius: Radius.small))
                                .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(Ink.line2, lineWidth: 1))
                            Button("servers.pasteClipboard") { keyText = UIPasteboard.general.string ?? keyText }
                                .font(Face.text(13, .medium))
                        }
                        .padding(.horizontal, 14).padding(.bottom, 4)
                        note("servers.method.importNote")
                    case .password:
                        SecureField("servers.passwordField", text: $password)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .padding(10)
                            .background(Ink.well, in: RoundedRectangle(cornerRadius: Radius.small))
                            .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(Ink.line2, lineWidth: 1))
                            .padding(.horizontal, 14)
                        note("servers.method.passwordNote")
                    }
                }
                if let error {
                    Text(error).font(Face.text(13, relativeTo: .footnote)).foregroundStyle(Ink.stop)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                }
                Button(action: save) {
                    if saving { ProgressView().tint(Ink.onAmber) } else { Text("servers.save") }
                }
                .buttonStyle(AmberButton())
                .disabled(!valid || saving)
            }
            .padding(14)
        }
    }

    private func field(_ label: LocalizedStringKey, _ text: Binding<String>, first: Bool = false, mono: Bool = false,
                       keyboard: UIKeyboardType = .default) -> some View {
        Row(first: first) {
            Text(label).foregroundStyle(Ink.text2)
        } trailing: {
            TextField("", text: text)
                .multilineTextAlignment(.trailing)
                .font(mono ? Face.mono(14) : Face.text(15))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .keyboardType(keyboard)
                .environment(\.layoutDirection, .leftToRight)
        }
    }

    private func note(_ key: LocalizedStringKey) -> some View {
        Text(key).font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
    }

    private var portNumber: Int? {
        guard let value = Int(port), (1 ... 65535).contains(value) else { return nil }
        return value
    }

    private var valid: Bool {
        !host.trimmed.isEmpty && !user.trimmed.isEmpty && portNumber != nil
            && (method != .importKey || !keyText.trimmed.isEmpty)
            && (method != .password || !password.isEmpty)
    }

    private func save() {
        guard let portNumber else { return }
        saving = true
        error = nil
        var server = Server(
            name: name.trimmed.isEmpty ? host.trimmed : name.trimmed,
            host: host.trimmed, port: portNumber, user: user.trimmed, auth: .password)
        do {
            switch method {
            case .newKey:
                let made = try ServerKeys.make(for: server.id, comment: "iShell \(server.name)")
                server.auth = made.auth
                server.publicKey = made.publicKey
            case .importKey:
                let made = try ServerKeys.importKey(keyText.trimmed, for: server.id, comment: "iShell \(server.name)")
                server.auth = made.auth
                server.publicKey = made.publicKey
            case .password:
                try ServerKeys.savePassword(password, for: server.id)
                server.auth = .password
            }
        } catch let failure as ServerKeys.Failure {
            saving = false
            error = switch failure {
            case .encrypted: "servers.error.encrypted"
            case .unsupported: "servers.error.unsupported"
            case .notAKey: "servers.error.notAKey"
            }
            return
        } catch {
            saving = false
            self.error = "servers.error.keychain"
            return
        }
        store.add(server)
        saving = false
        if method == .newKey { created = server } else { dismiss() }
    }
}

/// After a new key: the line to add to the server's `authorized_keys`.
private struct KeyReady: View {
    let server: Server
    let done: () -> Void
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text("servers.keyReadyNote").font(Face.text(15)).foregroundStyle(Ink.text2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let line = server.publicKey {
                    Card(title: "servers.publicKey") {
                        Text(line).font(Face.mono(12)).textSelection(.enabled)
                            .environment(\.layoutDirection, .leftToRight)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    }
                    Button {
                        UIPasteboard.general.string = line
                        copied = true
                    } label: {
                        Label(copied ? LocalizedStringKey("servers.copied") : LocalizedStringKey("servers.copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(AmberButton())
                    ShareLink(item: line) { Label("servers.share", systemImage: "square.and.arrow.up") }
                        .buttonStyle(AmberButton(quiet: true))
                }
                Text("servers.keyHow").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("servers.done", action: done).buttonStyle(AmberButton(quiet: true))
            }
            .padding(14)
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
