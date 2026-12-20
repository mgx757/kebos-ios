import IShellCore
import SwiftTerm
import SwiftUI
import UIKit

/// One session of the PC, shown live. Read-only until a signed write window
/// is open (see the typing button and `AppModel.startTyping`).
struct TerminalScreen: View {
    let session: SessionInfo
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClose = false

    var body: some View {
        ZStack(alignment: .top) {
            Ink.well.ignoresSafeArea()
            TerminalHost(sessionId: session.id, model: model, typing: typingOpen)
                .padding(.horizontal, 10)
                .padding(.top, 6)
            if let note = notice {
                Text(note)
                    .font(Face.text(13, .medium, relativeTo: .footnote))
                    .foregroundStyle(Ink.text)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Ink.raised, in: Capsule())
                    .overlay(Capsule().stroke(Ink.line2, lineWidth: 1))
                    .padding(.top, 10)
            }
        }
        .navigationTitle(session.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Ink.chrome, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { typingButton }
            ToolbarItem(placement: .topBarTrailing) { closeButton }
        }
        .confirmationDialog("terminals.closeConfirm", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("terminals.close", role: .destructive) {
                model.closeCreated(session.id)
                dismiss()
            }
            Button("terminals.cancel", role: .cancel) {}
        }
    }

    /// Only for a terminal this phone opened: the PC refuses to close any other.
    @ViewBuilder private var closeButton: some View {
        if model.createdHere.contains(session.id), model.link == .online {
            Button { confirmClose = true } label: { Image(systemName: "xmark.circle") }
                .accessibilityLabel("terminals.close")
        }
    }

    private var typingOpen: Bool { model.typing.isOpen(session.id) }

    /// Typing needs a fresh Face ID for each session and lasts five minutes.
    @ViewBuilder private var typingButton: some View {
        if model.canTypeTerminals, model.link == .online,
           model.watch.status(of: session.id) == .watching || model.isDemo {
            switch model.typing.state(of: session.id) {
            case .opening:
                ProgressView()
            case .open:
                Button { model.stopTyping(session.id) } label: {
                    Image(systemName: "keyboard.fill").foregroundStyle(Ink.amber)
                }
                .accessibilityLabel("terminal.stopTyping")
            default:
                Button { model.startTyping(session.id) } label: { Image(systemName: "keyboard") }
                    .accessibilityLabel("terminal.type")
            }
        }
    }

    private var notice: LocalizedStringKey? {
        if model.link != .online { return "terminal.offline" }
        if case let .refused(code) = model.typing.state(of: session.id) {
            return code == .permissionDenied ? "terminal.typeDenied" : "terminal.typeFailed"
        }
        switch model.watch.status(of: session.id) {
        case .ended: return "terminal.ended"
        case .refused(.permissionDenied): return "terminal.denied"
        case .refused(.notFound): return "terminal.gone"
        case .refused: return "terminal.refused"
        case .watching, .none: return nil
        }
    }
}

/// A terminal that only shows. It never takes the keyboard and nothing it
/// wants to send leaves it (`Quiet.send` does nothing), so a program on the PC
/// can't make the phone answer a query, write the clipboard or open a link.
/// Typing goes through `KeyCatcher`, which sends only what the user pressed.
final class ReadOnlyTerminalView: TerminalView {
    override var canBecomeFirstResponder: Bool { false }
}

private struct TerminalHost: UIViewRepresentable {
    let sessionId: String
    let model: AppModel
    /// A write window is open: the keyboard may come up and keys go to the PC.
    let typing: Bool

    func makeCoordinator() -> Quiet { Quiet(model: model, session: sessionId) }

    func makeUIView(context: Context) -> ReadOnlyTerminalView {
        let view = ReadOnlyTerminalView(frame: .zero)
        view.terminalDelegate = context.coordinator
        view.font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        view.nativeBackgroundColor = Palette.background
        view.nativeForegroundColor = Palette.foreground
        view.installColors(Palette.ansi)
        view.changeScrollback(5000)
        view.allowMouseReporting = false
        view.bellStyle = .none
        view.accessibilityLabel = String(localized: "terminal.label")
        let catcher = KeyCatcher(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        let model = model
        let id = sessionId
        catcher.onBytes = { bytes in
            // UIKit calls this on the main thread, in the order keys were pressed.
            MainActor.assumeIsolated { model.type(bytes, into: id) }
        }
        view.addSubview(catcher)
        context.coordinator.catcher = catcher
        // Output arrives on the main actor; the view draws on it.
        model.openTerminal(id) { [weak view] data in
            view?.feed(byteArray: ArraySlice([UInt8](data)))
        }
        return view
    }

    func updateUIView(_ view: ReadOnlyTerminalView, context: Context) {
        guard let catcher = context.coordinator.catcher else { return }
        if typing, !catcher.isFirstResponder {
            // The keyboard shrinks the view, which sends the new size to the PC.
            catcher.becomeFirstResponder()
        } else if !typing, catcher.isFirstResponder {
            catcher.resignFirstResponder()
        }
    }

    static func dismantleUIView(_ view: ReadOnlyTerminalView, coordinator: Quiet) {
        coordinator.model.closeTerminal(coordinator.session)
    }
}

/// The delegate that does nothing, on purpose.
private final class Quiet: NSObject, TerminalViewDelegate {
    let model: AppModel
    let session: String
    var catcher: KeyCatcher?

    init(model: AppModel, session: String) {
        self.model = model
        self.session = session
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        let (model, session) = (model, session)
        MainActor.assumeIsolated { model.terminalSized(session, cols: newCols, rows: newRows) }
    }
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func send(source: TerminalView, data: ArraySlice<UInt8>) {}
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    func bell(source: TerminalView) {}
    func clipboardCopy(source: TerminalView, content: Data) {}
    func clipboardRead(source: TerminalView) -> Data? { nil }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

/// The desktop's "ink" terminal scheme (src/theme.ts).
enum Palette {
    static let background = UIColor(red: 0x07 / 255, green: 0x08 / 255, blue: 0x0B / 255, alpha: 1)
    static let foreground = UIColor(red: 0xE9 / 255, green: 0xE4 / 255, blue: 0xDA / 255, alpha: 1)

    private static let hexes: [UInt32] = [
        0x1B1F28, 0xFF7A68, 0x93D79A, 0xFFC657, 0x86ACFF, 0xD6A2FF, 0x74D4CF, 0xE9E4DA,
        0x77726A, 0xFFA193, 0xB5E8B9, 0xFFDB8F, 0xAFC8FF, 0xE6C4FF, 0xA0E8E4, 0xFFFFFF,
    ]

    static var ansi: [SwiftTerm.Color] { hexes.map(color) }

    /// SwiftTerm colours are 16 bits per channel.
    private static func color(_ hex: UInt32) -> SwiftTerm.Color {
        let red = UInt16((hex >> 16) & 0xFF) * 257
        let green = UInt16((hex >> 8) & 0xFF) * 257
        let blue = UInt16(hex & 0xFF) * 257
        return SwiftTerm.Color(red: red, green: green, blue: blue)
    }
}
