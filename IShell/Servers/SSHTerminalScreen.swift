import IShellSSH
import SwiftTerm
import SwiftUI
import UIKit

/// A shell on a server. Unlike the PC's terminals this one takes the keyboard
/// the normal way: it is a real login, and what the terminal answers to a
/// program's questions goes to the server.
struct SSHTerminalScreen: View {
    let session: ServerSession
    @Environment(\.dismiss) private var dismiss
    @State private var generation = 0
    @State private var reconnecting = false
    @State private var picking = false

    var body: some View {
        ZStack(alignment: .top) {
            Ink.well.ignoresSafeArea()
            SSHTerminalHost(session: session)
                .id(generation)
                .padding(.horizontal, 6)
                .padding(.top, 4)
            if session.shellEnded {
                VStack(spacing: 8) {
                    Text("servers.ended").font(Face.text(13, .medium, relativeTo: .footnote)).foregroundStyle(Ink.text)
                    Button {
                        reconnect()
                    } label: {
                        if reconnecting { ProgressView().tint(Ink.onAmber) } else { Text("servers.reconnect") }
                    }
                    .buttonStyle(AmberButton())
                    .frame(maxWidth: 220)
                }
                .padding(12)
                .background(Ink.raised, in: RoundedRectangle(cornerRadius: Radius.medium))
                .overlay(RoundedRectangle(cornerRadius: Radius.medium).stroke(Ink.line2, lineWidth: 1))
                .padding(.top, 10)
            }
        }
        .navigationTitle(session.server.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Ink.chrome, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .sheet(isPresented: $picking) { QuickCommandPicker(session: session) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { picking = true } label: { Image(systemName: "bolt") }
                    .accessibilityLabel("quick.title")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { session.disconnect(); dismiss() } label: { Image(systemName: "xmark.circle") }
                    .accessibilityLabel("servers.disconnect")
            }
        }
    }

    private func reconnect() {
        reconnecting = true
        Task {
            session.disconnect()
            await session.connect()
            reconnecting = false
            if session.state == .connected { generation += 1 }
        }
    }
}

private struct SSHTerminalHost: UIViewRepresentable {
    let session: ServerSession

    func makeCoordinator() -> Bridge { Bridge(session: session) }

    func makeUIView(context: Context) -> TerminalView {
        let view = TerminalView(frame: .zero)
        let bridge = context.coordinator
        view.terminalDelegate = bridge
        view.font = UIFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        view.nativeBackgroundColor = Palette.background
        view.nativeForegroundColor = Palette.foreground
        view.installColors(Palette.ansi)
        view.changeScrollback(10_000)
        view.allowMouseReporting = true
        view.bellStyle = .none
        view.accessibilityLabel = String(localized: "terminal.label")
        bridge.view = view
        let cols = max(view.getTerminal().cols, 80), rows = max(view.getTerminal().rows, 24)
        Task { @MainActor in
            guard !bridge.isGone else { return }
            bridge.shell = await bridge.session.openShell(cols: cols, rows: rows) { [weak view] data in
                view?.feed(byteArray: ArraySlice([UInt8](data)))
            }
            // The screen went away while the shell was opening.
            if bridge.isGone {
                bridge.closeShell()
                return
            }
            // The view may have been laid out while the shell was opening.
            if let size = bridge.size { bridge.session.resize(cols: size.cols, rows: size.rows) }
            _ = view.becomeFirstResponder()
        }
        return view
    }

    func updateUIView(_ view: TerminalView, context: Context) {}

    static func dismantleUIView(_ view: TerminalView, coordinator: Bridge) {
        // The screen is going away (or starting over): end its shell, keep the login.
        // When it starts over, the new screen may have opened its own already.
        MainActor.assumeIsolated {
            coordinator.isGone = true
            coordinator.closeShell()
        }
    }
}

/// Between the terminal and the server. Opening links and writing the
/// clipboard stay off: a program on a server must not do either by itself.
private final class Bridge: NSObject, TerminalViewDelegate {
    let session: ServerSession
    weak var view: TerminalView?
    var size: (cols: Int, rows: Int)?
    /// The shell this screen opened, and whether the screen is gone.
    var shell: ShellSession?
    var isGone = false

    @MainActor func closeShell() {
        if let shell { session.closeShell(shell) }
        shell = nil
    }

    init(session: ServerSession) { self.session = session }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        size = (newCols, newRows)
        let session = session
        MainActor.assumeIsolated { session.resize(cols: newCols, rows: newRows) }
    }
    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        let session = session, bytes = Data(data)
        MainActor.assumeIsolated { session.type(bytes) }
    }
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    func bell(source: TerminalView) {}
    func clipboardCopy(source: TerminalView, content: Data) {}
    func clipboardRead(source: TerminalView) -> Data? { nil }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
