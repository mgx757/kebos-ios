import IShellCore
import SwiftTerm
import SwiftUI
import UIKit

/// One session of the PC, shown live and read-only.
struct TerminalScreen: View {
    let session: SessionInfo
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack(alignment: .top) {
            Ink.well.ignoresSafeArea()
            TerminalHost(sessionId: session.id, model: model)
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
    }

    private var notice: LocalizedStringKey? {
        if model.link != .online { return "terminal.offline" }
        switch model.watch.status(of: session.id) {
        case .ended: return "terminal.ended"
        case .refused(.permissionDenied): return "terminal.denied"
        case .refused(.notFound): return "terminal.gone"
        case .refused: return "terminal.refused"
        case .watching, .none: return nil
        }
    }
}

/// A terminal that only shows. Nothing the terminal wants to send to the PC
/// leaves this class, so a program on the PC can't make the phone answer a
/// query, write the clipboard or open a link.
final class ReadOnlyTerminalView: TerminalView {
    override var canBecomeFirstResponder: Bool { false }
}

private struct TerminalHost: UIViewRepresentable {
    let sessionId: String
    let model: AppModel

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
        let id = sessionId
        // Output arrives on the main actor; the view draws on it.
        model.openTerminal(id) { [weak view] data in
            view?.feed(byteArray: ArraySlice([UInt8](data)))
        }
        return view
    }

    func updateUIView(_ view: ReadOnlyTerminalView, context: Context) {}

    static func dismantleUIView(_ view: ReadOnlyTerminalView, coordinator: Quiet) {
        coordinator.model.closeTerminal(coordinator.session)
    }
}

/// The delegate that does nothing, on purpose.
private final class Quiet: NSObject, TerminalViewDelegate {
    let model: AppModel
    let session: String

    init(model: AppModel, session: String) {
        self.model = model
        self.session = session
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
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
private enum Palette {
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
