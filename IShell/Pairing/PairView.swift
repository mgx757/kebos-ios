import IShellCore
import SwiftUI

/// The first screen: scan the code OLUZA Shell shows (Settings, Phone, Pair a phone).
struct PairView: View {
    @Environment(AppModel.self) private var model
    @State private var scanning = false
    @State private var pasted = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("pair.intro")
                }
                switch model.pairing {
                case .idle, .failed:
                    Section {
                        if ScannerView.usable {
                            Button("pair.scan", systemImage: "qrcode.viewfinder") { scanning = true }
                        }
                        TextField("pair.paste", text: $pasted, axis: .vertical)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .environment(\.layoutDirection, .leftToRight)
                        Button("pair.usePasted") { start(pasted) }
                            .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } footer: {
                        Text("pair.pasteNote")
                    }
                case .connecting:
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("pair.connecting")
                        }
                    }
                case let .waiting(code):
                    Section {
                        Text("pair.compare")
                        Text(code)
                            .font(.system(size: 44, weight: .bold, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .environment(\.layoutDirection, .leftToRight)
                            .accessibilityLabel(Text("pair.codeLabel"))
                            .accessibilityValue(Text(code.map(String.init).joined(separator: " ")))
                        Text("pair.allowOnPC")
                    }
                }
                if case let .failed(key) = model.pairing {
                    Section {
                        Label(LocalizedStringKey(key), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("pair.title")
            .sheet(isPresented: $scanning) {
                ScannerView { text in
                    scanning = false
                    start(text)
                }
                .ignoresSafeArea()
            }
        }
    }

    private func start(_ text: String) {
        Task { await model.pair(scanned: text.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
}
