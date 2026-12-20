import IShellCore
import SwiftUI

/// The first screen: scan the code OLUZA Shell shows (Settings, Phone, Pair a phone).
struct PairView: View {
    @Environment(AppModel.self) private var model
    @State private var scanning = false
    @State private var pasted = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Image(systemName: "iphone.and.arrow.forward")
                        .font(.system(size: 34, weight: .light)).foregroundStyle(Ink.amber)
                        .frame(width: 72, height: 72)
                        .background(Ink.amberWash, in: RoundedRectangle(cornerRadius: Radius.large))
                        .overlay(RoundedRectangle(cornerRadius: Radius.large).stroke(Ink.amberLine, lineWidth: 1))
                        .padding(.top, 18)
                    Text("pair.intro").font(Face.text(15)).foregroundStyle(Ink.text2)
                        .multilineTextAlignment(.center).padding(.horizontal, 6)

                    switch model.pairing {
                    case .idle, .failed:
                        VStack(spacing: 10) {
                            if ScannerView.usable {
                                Button { scanning = true } label: {
                                    Label("pair.scan", systemImage: "qrcode.viewfinder")
                                }
                                .buttonStyle(AmberButton())
                            }
                            Card {
                                VStack(alignment: .leading, spacing: 10) {
                                    TextField("pair.paste", text: $pasted, axis: .vertical)
                                        .font(Face.mono(13)).lineLimit(2...5)
                                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                                        .environment(\.layoutDirection, .leftToRight)
                                        .padding(10)
                                        .background(Ink.well, in: RoundedRectangle(cornerRadius: Radius.small))
                                        .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(Ink.line2, lineWidth: 1))
                                    Text("pair.pasteNote").font(Face.text(12, relativeTo: .caption))
                                        .foregroundStyle(Ink.text3)
                                }
                                .padding(14)
                            }
                            Button("pair.usePasted") { start(pasted) }
                                .buttonStyle(AmberButton(quiet: ScannerView.usable))
                                .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    case .connecting:
                        Card {
                            HStack(spacing: 12) {
                                ProgressView().tint(Ink.amber)
                                Text("pair.connecting")
                            }
                            .padding(14)
                        }
                    case let .waiting(code):
                        Card {
                            VStack(spacing: 12) {
                                Text("pair.compare").foregroundStyle(Ink.text2)
                                Text(code)
                                    .font(Face.mono(44, .bold)).kerning(4).foregroundStyle(Ink.amber)
                                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                                    .background(Ink.well, in: RoundedRectangle(cornerRadius: Radius.medium))
                                    .overlay(RoundedRectangle(cornerRadius: Radius.medium).stroke(Ink.amberLine, lineWidth: 1))
                                    .environment(\.layoutDirection, .leftToRight)
                                    .accessibilityLabel(Text("pair.codeLabel"))
                                    .accessibilityValue(Text(code.map(String.init).joined(separator: " ")))
                                Text("pair.allowOnPC").font(Face.text(13, relativeTo: .footnote))
                                    .foregroundStyle(Ink.text3)
                            }
                            .padding(14)
                        }
                    }
                    if case let .failed(key) = model.pairing {
                        HStack(spacing: 10) {
                            Dot(color: Ink.stop)
                            Text(LocalizedStringKey(key)).foregroundStyle(Ink.stop)
                            Spacer()
                        }
                        .font(Face.text(14, .medium))
                        .padding(.horizontal, 14).padding(.vertical, 11)
                        .background(Ink.stopWash, in: RoundedRectangle(cornerRadius: Radius.medium))
                    }
                }
                .padding(14)
            }
            .inkPage()
            .navigationTitle("pair.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Ink.chrome, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                // Adding a PC over the app: the way back.
                if model.addingPC {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("pair.cancel") {
                            model.dismissPairingError()
                            model.addingPC = false
                        }
                    }
                }
            }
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
