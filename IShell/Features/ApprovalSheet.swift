import IShellCore
import SwiftUI
import UIKit

/// An agent's request, in full, with Allow once and Deny. Nothing is cut or formatted: what is
/// here is what the key signs.
struct ApprovalSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(AppLock.self) private var lock
    @Environment(\.scenePhase) private var phase
    /// Kept so the sheet doesn't go blank while it closes.
    @State private var last: ApprovalDesk.Request?
    /// The request that has been on the screen long enough to be allowed.
    @State private var settled: String?

    private struct Sight: Equatable {
        let id: String?
        let active: Bool
    }

    var body: some View {
        NavigationStack {
            Group {
                if let request = model.approvalToShow ?? last { page(request) } else { Ink.page.ignoresSafeArea() }
            }
            .inkPage()
            .navigationTitle("approval.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Ink.chrome, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("approval.later") {
                        if let id = model.approvalToShow?.approval.approvalId { model.putApprovalAside(id) }
                    }
                }
            }
        }
        .tint(Ink.amber)
        .overlay { if lock.covers(phase: phase) { LockCover(lock: lock) } }
        .interactiveDismissDisabled()
        .sensoryFeedback(.warning, trigger: model.approvalToShow?.approval.approvalId, condition: { _, new in new != nil })
        .onChange(of: model.approvalToShow, initial: true) { _, request in if let request { last = request } }
        .task(id: Sight(id: model.approvalToShow?.approval.approvalId, active: phase == .active)) {
            settled = nil
            guard phase == .active, let id = model.approvalToShow?.approval.approvalId else {
                model.approvalCovered()
                return
            }
            model.approvalVisible(id)
            try? await Task.sleep(for: .seconds(ApprovalDesk.settle + 0.05))
            if !Task.isCancelled { settled = id }
        }
        .onDisappear { model.approvalCovered() }
    }

    private func page(_ request: ApprovalDesk.Request) -> some View {
        let approval = request.approval
        return ScrollView {
            VStack(spacing: 14) {
                // Only a refusal is about this request; how an earlier one ended would mislead here.
                if let notice = model.approvals.notice, case .refused = notice.outcome { ApprovalNotice(notice: notice) }
                Card {
                    field("approval.action", first: true) {
                        Text(tool(approval.tool)).font(Face.text(15, .medium))
                        PlainText(text: approval.tool, size: 12, color: Ink.text3)
                    }
                    field("approval.agent") {
                        if let tab = approval.tab { Text(verbatim: tab) } else { Text("approval.outside").foregroundStyle(Ink.text3) }
                    }
                    field("approval.target") { Text(verbatim: approval.target) }
                    field("approval.folder") {
                        if let folder = approval.folder {
                            PlainText(text: folder, size: 13)
                        } else {
                            Text("approval.noFolder").foregroundStyle(Ink.text3)
                        }
                    }
                }
                Card(title: approval.tool == "run_command" ? "approval.command" : "approval.detail") {
                    PlainText(text: approval.detail, size: 14)
                        .padding(12)
                        .background(Ink.well, in: RoundedRectangle(cornerRadius: Radius.small))
                        .padding(.horizontal, 12)
                    // Says how much there is, so that lines further down are not missed.
                    Text(String(format: String(localized: "approval.size"), lines(approval.detail), approval.detail.unicodeScalars.count))
                        .font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                }
                Text("approval.note").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
            }
            .padding(14)
        }
        .scrollIndicatorsFlash(trigger: approval.approvalId)
        .safeAreaInset(edge: .bottom, spacing: 0) { buttons(request) }
    }

    private func buttons(_ request: ApprovalDesk.Request) -> some View {
        let approval = request.approval
        let open = model.approvalToShow?.approval == approval && request.phase == .waiting && model.link == .online
        return VStack(spacing: 10) {
            if case .answering = request.phase {
                HStack(spacing: 10) { ProgressView().tint(Ink.amber); Text("approval.working") }
                    .font(Face.text(13, relativeTo: .footnote)).foregroundStyle(Ink.text2)
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let left = request.secondsLeft(at: context.date)
                    HStack(spacing: 6) {
                        Image(systemName: "timer")
                        Text("approval.secondsLeft")
                        Text(String(left)).font(Face.mono(14, .semibold)).monospacedDigit()
                    }
                    .font(Face.text(13, relativeTo: .footnote))
                    .foregroundStyle(left <= 10 ? Ink.stop : Ink.text2)
                    .accessibilityElement(children: .combine)
                }
            }
            HStack(spacing: 10) {
                Button { model.answer(approval, allow: false) } label: { Label("approval.deny", systemImage: "xmark") }
                    .buttonStyle(AmberButton(quiet: true)).disabled(!open)
                Button { model.answer(approval, allow: true) } label: { Label("approval.allow", systemImage: "faceid") }
                    .buttonStyle(AmberButton()).disabled(!open || settled != approval.approvalId)
            }
        }
        .padding(14)
        .background(Ink.chrome.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
    }

    private func field<Content: View>(
        _ label: LocalizedStringKey, first: Bool = false, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !first { Rectangle().fill(Ink.line).frame(height: 1) }
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text3)
                content().fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
    }

    private func lines(_ text: String) -> Int { text.unicodeScalars.filter { $0 == "\n" }.count + 1 }

    /// A name for the actions known here. The PC's own name is always shown under it.
    private func tool(_ name: String) -> LocalizedStringKey {
        switch name {
        case "run_command": "approval.tool.runCommand"
        case "start_project": "approval.tool.startProject"
        case "stop_project": "approval.tool.stopProject"
        case "free_port": "approval.tool.freePort"
        case "create_checkpoint": "approval.tool.createCheckpoint"
        default: "approval.tool.other"
        }
    }
}

/// How the last request ended. Goes away by itself.
struct ApprovalNotice: View {
    let notice: ApprovalDesk.Notice
    @Environment(AppModel.self) private var model

    var body: some View {
        let (icon, tone, text) = look
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(Face.text(14, .medium))
        .foregroundStyle(tone)
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(Ink.raised, in: RoundedRectangle(cornerRadius: Radius.medium))
        .overlay(RoundedRectangle(cornerRadius: Radius.medium).stroke(tone.opacity(0.4), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .onTapGesture { model.dismissApprovalNotice(notice.id) }
        .task(id: notice.id) {
            try? await Task.sleep(for: .seconds(7))
            if !Task.isCancelled { model.dismissApprovalNotice(notice.id) }
        }
    }

    private var look: (String, Color, LocalizedStringKey) {
        switch notice.outcome {
        case .allowed: ("checkmark.circle.fill", Ink.go, "approval.done.allowed")
        case .denied: ("xmark.circle.fill", Ink.text2, "approval.done.denied")
        case .tooLate: ("clock.badge.exclamationmark", Ink.amber, "approval.done.tooLate")
        case .closedElsewhere: ("info.circle", Ink.text2, "approval.done.closed")
        case .expired: ("clock.badge.xmark", Ink.amber, "approval.done.expired")
        case .unconfirmed: ("questionmark.circle.fill", Ink.stop, "approval.done.unconfirmed")
        case .refused(.authFailed): ("xmark.octagon.fill", Ink.stop, "approval.done.authFailed")
        case .refused(.permissionDenied): ("lock.fill", Ink.stop, "approval.done.notAllowed")
        case .refused: ("xmark.octagon.fill", Ink.stop, "approval.done.refused")
        }
    }
}

/// Text exactly as it is: every line left to right whatever its first letter (SwiftUI's `Text`
/// takes the direction from the text), wrapped anywhere so that no space hides at the end of a
/// line, and with no links.
private struct PlainText: UIViewRepresentable {
    let text: String
    let size: CGFloat
    var color: Color = Ink.text

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isScrollEnabled = false
        view.dataDetectorTypes = []
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = .leftToRight
        style.alignment = .left
        style.lineBreakMode = .byCharWrapping
        let scaled = UIFontMetrics(forTextStyle: .body).scaledValue(for: size)
        view.attributedText = NSAttributedString(string: text, attributes: [
            .font: UIFont.monospacedSystemFont(ofSize: scaled, weight: .regular),
            .foregroundColor: UIColor(color),
            .paragraphStyle: style,
        ])
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: fitted.height.rounded(.up))
    }
}
