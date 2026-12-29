import Foundation
import IShellCore
import Observation
import UIKit

/// What the screens read and the buttons call. The protocol itself is in
/// IShellCore; this joins it to the network, the key and the Keychain.
@MainActor
@Observable
final class AppModel {
    enum Link: Equatable {
        case connecting
        case online
        /// Waiting to try again.
        case offline
        /// Face ID was cancelled or failed at sign-in. Nothing is tried again until the user
        /// asks for it or comes back to the app, or Face ID would appear every few seconds.
        case notSignedIn
        /// The PC doesn't know this phone any more: it was removed there.
        case removed
    }

    enum Pairing: Equatable {
        case idle
        case connecting
        /// The PC shows the same code and waits for the user to press Allow.
        case waiting(code: String)
        case failed(key: String)
    }

    /// Every PC this phone is paired with; `paired` is the one in use.
    private(set) var book = PairedBook<PairedPC>()
    var paired: PairedPC? { book.selected }
    /// The pairing screen over the app, to add another PC.
    var addingPC = false
    private(set) var link = Link.offline
    private(set) var tiers: [Tier] = []
    private(set) var dashboard = Dashboard()
    private(set) var pairing = Pairing.idle
    /// The PC's sessions this phone is watching (needs the `terminal` tier).
    private(set) var watch = TerminalWatch()
    /// The write windows the PC opened (needs the `terminalWrite` tier).
    private(set) var typing = TypingWindows()

    /// A terminal the phone asked the PC to open.
    enum Creation: Equatable {
        case idle
        case creating
        case failed(WireCode?)
    }

    private(set) var creation = Creation.idle
    /// The terminals this phone opened on the PC (the PC lets it close only those).
    private(set) var createdHere: Set<String> = []
    /// The newest one, until the screen has opened it.
    private(set) var justCreated: String?
    @ObservationIgnored private var pendingCreate: UInt64?

    /// The agent's request that waits for an answer (needs the PC's `approvals` tier).
    private(set) var approvals = ApprovalDesk()
    /// The request the person put aside with Later. It stays open, and on the overview.
    private(set) var approvalAside: String?
    /// Whether the PC lets this phone answer agents, as far as it has said.
    private(set) var mayAnswerAgents = false
    @ObservationIgnored private var approvalClock: Task<Void, Never>?

    /// Start, stop and restart: where each project's action stands.
    private(set) var control = ProjectControl()

    /// A project's run logs, and the log texts being read.
    enum LogList: Equatable {
        case loading
        case ready([LogInfo])
        case failed(WireCode?)
    }

    struct LogView: Equatable {
        var pieces: LogPieces
        var loading = true
        var failed: WireCode?
        /// The PC has nothing more to read after the last piece (the end of the file).
        var atEnd = false
    }

    private(set) var logLists: [String: LogList] = [:]
    private(set) var logViews: [String: LogView] = [:]
    /// What a request id was for: the list of a project, or one log.
    @ObservationIgnored private var logRequests: [UInt64: LogRequest] = [:]

    private enum LogRequest {
        case list(project: String)
        case piece(logId: String)
    }

    @ObservationIgnored private var client: Client?
    @ObservationIgnored private var sinks: [String: @MainActor (Data) -> Void] = [:]
    @ObservationIgnored private var ackTask: Task<Void, Never>?
    @ObservationIgnored private var outbox: [String: InputBuffer] = [:]
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var sizeTask: Task<Void, Never>?
    @ObservationIgnored private var sizes: [String: (cols: Int, rows: Int)] = [:]

    private var loop: Task<Void, Never>?
    /// When the connection in use came up; nil until it has.
    @ObservationIgnored private var onlineSince: ContinuousClock.Instant?

    /// `-demo` shows made-up data with no PC (screenshots, App Review);
    /// `-demo-pair` shows the pairing screen. Neither touches the Keychain.
    let isDemo: Bool

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        isDemo = arguments.contains("-demo") || arguments.contains("-demo-pair")
        if isDemo {
            if arguments.contains("-demo") {
                book.add(PairedPC(
                    deviceId: String(repeating: "cd", count: 16), name: "LAPTOP", host: "laptop.local",
                    addresses: [], port: 47821, certSha256: Data(repeating: 1, count: 32), keyKind: .software, keyBlob: Data()))
                book.add(PairedPC(
                    deviceId: String(repeating: "ab", count: 16), name: "WORKSTATION", host: "workstation.local",
                    addresses: [], port: 47821, certSha256: Data(count: 32), keyKind: .software, keyBlob: Data()))
                link = .online
                tiers = [.read, .actions, .terminal, .terminalWrite, .terminalCreate]
                dashboard = Demo.dashboard()
                mayAnswerAgents = true
                // `-demo-approval` (screenshots): an agent asks.
                if arguments.contains("-demo-approval") {
                    _ = approvals.apply(Envelope(id: 0, body: .approval(Demo.approval)), at: .now)
                }
            }
        } else {
            book = PairedStore.load()
        }
    }

    // MARK: Pairing

    private var canPair: Bool {
        switch pairing {
        case .idle, .failed: return true
        case .connecting, .waiting: return false
        }
    }

    /// Pairs with the PC whose code was scanned or pasted.
    func pair(scanned text: String) async {
        guard canPair else { return }
        let invite: PairingInvite
        do {
            invite = try PairingInvite(scanned: text)
        } catch let failure as PairingInvite.Failure {
            pairing = .failed(key: failure == .unsupportedVersion ? "pair.error.version" : "pair.error.code")
            return
        } catch {
            pairing = .failed(key: "pair.error.code")
            return
        }
        pairing = .connecting
        do {
            let made = try DeviceKeys.create()
            var lastError: Error = ClientError.closed
            for target in Targets.of(host: invite.host, addresses: invite.addresses) {
                guard let transport = PinnedTLSTransport(host: target, port: invite.port, pin: invite.certSha256) else { continue }
                do {
                    try await transport.start()
                    let client = Client(transport: transport, appVersion: Self.version)
                    let id = try await client.pair(
                        invite: invite, deviceName: UIDevice.current.name, key: made.key,
                        onCode: { code in Task { @MainActor in self.pairing = .waiting(code: code) } })
                    await client.close()
                    let record = PairedPC(
                        deviceId: id, name: invite.host, host: invite.host, addresses: invite.addresses,
                        port: invite.port, certSha256: invite.certSha256, keyKind: made.kind, keyBlob: made.blob)
                    var next = book
                    next.add(record)
                    try PairedStore.save(next)
                    // Another PC was added while one was in use: that connection is done.
                    let old = loop
                    stop()
                    await old?.value
                    resetForOtherPC()
                    book = next
                    addingPC = false
                    pairing = .idle
                    start()
                    return
                } catch let error as ClientError {
                    transport.close()
                    // The PC answered: another address won't change that.
                    if case .refused = error { throw error }
                    // Nor will it change a cancelled Face ID.
                    if error == .signingFailed { throw error }
                    lastError = error
                } catch {
                    transport.close()
                    lastError = error
                }
            }
            throw lastError
        } catch let error as ClientError {
            switch error {
            case .refused: pairing = .failed(key: "pair.error.denied")
            case .signingFailed: pairing = .failed(key: "pair.error.faceID")
            default: pairing = .failed(key: "pair.error.network")
            }
        } catch {
            pairing = .failed(key: "pair.error.network")
        }
    }

    func dismissPairingError() {
        if case .failed = pairing { pairing = .idle }
    }

    /// Forgets the PC in use. The PC keeps listing the phone until it is removed there.
    func forget() {
        if let paired { forget(paired.pcID) }
    }

    /// Forgets one PC. When it was the one in use, the next one takes over.
    func forget(_ id: String) {
        let wasInUse = paired?.pcID == id
        var next = book
        next.remove(id)
        if !isDemo { try? PairedStore.save(next) }
        guard wasInUse else { book = next; return }
        let old = loop
        stop()
        Task { [weak self] in
            await old?.value
            guard let self else { return }
            self.resetForOtherPC()
            self.book = next
            if self.paired != nil { self.start() }
        }
    }

    /// Switches to another paired PC: the connection to this one ends and the other starts.
    func switchTo(_ id: String) {
        guard id != paired?.pcID else { return }
        var next = book
        guard next.select(id) else { return }
        if !isDemo { try? PairedStore.save(next) }
        let old = loop
        stop()
        Task { [weak self] in
            await old?.value
            guard let self else { return }
            self.resetForOtherPC()
            self.book = next
            if self.isDemo {
                self.tiers = [.read, .actions, .terminal, .terminalWrite, .terminalCreate]
                self.dashboard = Demo.dashboard()
                self.link = .online
            } else {
                self.start()
            }
        }
    }

    /// What belongs to one PC's connection: nothing of it may show for the next.
    private func resetForOtherPC() {
        dashboard = Dashboard()
        tiers = []
        link = .offline
        watch = TerminalWatch()
        typing.closeAll()
        outbox = [:]
        sinks = [:]
        createdHere = []
        justCreated = nil
        pendingCreate = nil
        creation = .idle
        control = ProjectControl()
        approvals = ApprovalDesk()
        approvalAside = nil
        mayAnswerAgents = false
        approvalClock?.cancel()
        logLists = [:]
        logViews = [:]
        logRequests = [:]
    }

    // MARK: Terminals

    var canWatchTerminals: Bool { tiers.contains(.terminal) }

    /// Starts showing a session. `sink` gets the bytes, in order.
    func openTerminal(_ session: String, sink: @escaping @MainActor (Data) -> Void) {
        if isDemo {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                sink(Data(Demo.terminal.utf8))
            }
            return
        }
        sinks[session] = sink
        let attach = watch.open(session)
        Task { await send([attach]) }
    }

    func closeTerminal(_ session: String) {
        sinks[session] = nil
        typing.close(session)
        outbox[session] = nil
        guard let detach = watch.close(session) else { return }
        Task { _ = try? await client?.send(detach) }
    }

    // MARK: New terminals on the PC

    var canCreateTerminals: Bool { tiers.contains(.terminalCreate) && canWatchTerminals }

    /// Asks the PC to open one ordinary terminal. The key signs it, which for a
    /// Secure Enclave key asks for Face ID. The phone chooses nothing else:
    /// the PC picks its default shell and folder, and never an administrator one.
    func newTerminal() {
        guard canCreateTerminals, link == .online, creation != .creating else { return }
        creation = .creating
        if isDemo { creation = .idle; return }
        Task { [weak self] in
            guard let self, let client = self.client, let paired = self.paired else { return }
            do {
                let key = try DeviceKeys.load(kind: paired.keyKind, blob: paired.keyBlob)
                self.pendingCreate = try await client.createSession(key: key)
            } catch {
                // Face ID was cancelled, or the connection went.
                self.creation = .idle
                return
            }
            // An answer that never comes is not waited for forever.
            try? await Task.sleep(for: .seconds(15))
            if self.creation == .creating, self.pendingCreate != nil {
                self.pendingCreate = nil
                self.creation = .failed(nil)
            }
        }
    }

    func dismissCreation() { creation = .idle }

    func openedCreated() { justCreated = nil }

    /// Closes a terminal this phone opened. The PC answers with a detach.
    func closeCreated(_ session: String) {
        guard createdHere.contains(session), !isDemo, let client else { return }
        createdHere.remove(session)
        closeTerminal(session)
        Task { _ = try? await client.send(.sessionClose(SessionClose(sessionId: session))) }
    }

    // MARK: Agents

    /// The request to show over the app now.
    var approvalToShow: ApprovalDesk.Request? {
        guard let request = approvals.request, request.approval.approvalId != approvalAside else { return nil }
        return request
    }

    func approvalVisible(_ id: String) { approvals.visible(id, at: .now) }
    func approvalCovered() { approvals.covered() }
    func putApprovalAside(_ id: String) { approvalAside = id }
    func reopenApproval() { approvalAside = nil }
    func dismissApprovalNotice(_ id: Int) { approvals.dismissNotice(id) }

    /// Allows the request once, or denies it. `approval` is what the screen showed when
    /// the button was pressed, and that is what the key signs (Face ID, for a Secure
    /// Enclave key).
    func answer(_ approval: Approval, allow: Bool) {
        guard link == .online, approvals.begin(approval, allow: allow, at: .now) else { return }
        if isDemo {
            approvals.sent(id: 1, approval, allow: allow)
            _ = approvals.apply(
                Envelope(id: 1, body: .approvalClosed(ApprovalClosed(approvalId: approval.approvalId))), at: .now)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            guard let client = self.client, let paired = self.paired else {
                self.approvals.abandon(approval)
                return
            }
            let id: UInt64
            do {
                let key = try DeviceKeys.load(kind: paired.keyKind, blob: paired.keyBlob)
                id = try await client.answer(approval, allow: allow, key: key)
            } catch {
                // Face ID was cancelled, or the connection went.
                self.approvals.abandon(approval)
                return
            }
            self.approvals.sent(id: id, approval, allow: allow)
            // An answer that never comes is not waited for forever.
            try? await Task.sleep(for: .seconds(15))
            self.approvals.unanswered(id: id)
        }
    }

    /// Closes the request when its time is up, without waiting for the PC to say so.
    private func startApprovalClock(_ approval: Approval) {
        approvalClock?.cancel()
        approvalClock = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Double(approval.seconds) + 0.05))
            guard !Task.isCancelled else { return }
            self?.approvals.tick(at: .now)
        }
    }

    // MARK: Projects

    var canControlProjects: Bool { tiers.contains(.actions) }

    /// Starts, stops or restarts a project. The key signs it, which for a Secure Enclave
    /// key asks for Face ID. The PC answers with the project's new state.
    func perform(_ kind: Client.ProjectActionKind, on project: String) {
        guard canControlProjects, link == .online, !control.isBusy(project) else { return }
        control.begin(project)
        if isDemo {
            control.sent(id: 1, project: project)
            let state: ProjectState = kind == .stop ? .stopped : .starting
            _ = control.answered(Envelope(id: 1, body: .event(EventBody(event: .projectState(projectId: project, state: state)))))
            _ = dashboard.apply(.event(EventBody(event: .projectState(projectId: project, state: state))))
            return
        }
        Task { [weak self] in
            guard let self, let client = self.client, let paired = self.paired else { return }
            do {
                let key = try DeviceKeys.load(kind: paired.keyKind, blob: paired.keyBlob)
                let id = try await client.projectAction(kind, project: project, key: key)
                self.control.sent(id: id, project: project)
            } catch {
                // Face ID was cancelled, or the connection went.
                self.control.abandon(project)
                return
            }
            // An answer that never comes is not waited for forever.
            try? await Task.sleep(for: .seconds(20))
            self.control.timedOut(project)
        }
    }

    func dismissOutcome(_ project: String) { control.dismiss(project) }

    /// Asks which runs of a project have a log (no Face ID: the list holds no output).
    func loadLogs(of project: String) {
        guard canControlProjects, link == .online else { return }
        logLists[project] = .loading
        if isDemo {
            logLists[project] = .ready(Demo.logs)
            return
        }
        Task { [weak self] in
            guard let self, let client = self.client else { return }
            do {
                let id = try await client.listLogs(project: project)
                self.logRequests[id] = .list(project: project)
            } catch {
                self.logLists[project] = .failed(nil)
            }
        }
    }

    /// Reads a piece of a log: the end of it the first time, then earlier or later pieces.
    /// Each piece is signed, so each asks for Face ID.
    func readLog(_ info: LogInfo, of project: String, piece: LogPieceKind = .tail) {
        guard canControlProjects, link == .online else { return }
        var view = logViews[info.id] ?? LogView(pieces: LogPieces(size: info.size))
        let request: (offset: UInt64, length: UInt32)?
        switch piece {
        case .tail: request = view.pieces.pieces.isEmpty ? view.pieces.firstRequest : nil
        case .earlier: request = view.pieces.earlierRequest
        case .later: request = view.pieces.laterRequest
        }
        guard let request, !(view.loading && !view.pieces.pieces.isEmpty) else { return }
        if info.size == 0 {
            view.loading = false
            view.atEnd = true
            logViews[info.id] = view
            return
        }
        view.loading = true
        view.failed = nil
        logViews[info.id] = view
        if isDemo {
            view.pieces.add(offset: request.offset, data: Data(Demo.logText.utf8))
            view.loading = false
            view.atEnd = true
            logViews[info.id] = view
            return
        }
        Task { [weak self] in
            guard let self, let client = self.client, let paired = self.paired else { return }
            do {
                let key = try DeviceKeys.load(kind: paired.keyKind, blob: paired.keyBlob)
                let id = try await client.readLog(
                    project: project, log: info.id, offset: request.offset, length: request.length, key: key)
                self.logRequests[id] = .piece(logId: info.id)
            } catch {
                // Face ID was cancelled, or the connection went.
                self.logViews[info.id]?.loading = false
            }
        }
    }

    enum LogPieceKind { case tail, earlier, later }

    /// Frees a log's text when its screen closes.
    func closeLog(_ id: String) { logViews[id] = nil }

    /// A log answer, or an error for a log request. Whether it was one.
    private func handleLogs(_ envelope: Envelope) -> Bool {
        switch envelope.body {
        case let .logs(list):
            guard case .list? = logRequests.removeValue(forKey: envelope.id) else { return false }
            logLists[list.projectId] = .ready(list.logs)
            return true
        case let .logChunk(chunk):
            guard case .piece? = logRequests.removeValue(forKey: envelope.id),
                  var view = logViews[chunk.logId] else { return false }
            view.pieces.add(offset: chunk.offset, data: chunk.data)
            view.loading = false
            view.atEnd = chunk.end
            logViews[chunk.logId] = view
            return true
        case let .error(error):
            switch logRequests.removeValue(forKey: envelope.id) {
            case let .list(project)?: logLists[project] = .failed(error.code)
            case let .piece(logId)?:
                logViews[logId]?.loading = false
                logViews[logId]?.failed = error.code
            case nil: return false
            }
            return true
        default:
            return false
        }
    }

    // MARK: Typing

    var canTypeTerminals: Bool { tiers.contains(.terminalWrite) }

    /// Asks the PC for a five-minute window to type into `session`. The key
    /// signs it, which for a Secure Enclave key asks for Face ID. Nothing is
    /// sent to the PC as typing until the PC says the window is open.
    func startTyping(_ session: String) {
        guard canTypeTerminals, link == .online, watch.status(of: session) == .watching || isDemo else { return }
        typing.begin(session)
        if isDemo {
            typing.granted(InputWindow(sessionId: session, seconds: 300))
            return
        }
        Task { [weak self] in
            guard let self, let client = self.client, let paired = self.paired else { return }
            do {
                let key = try DeviceKeys.load(kind: paired.keyKind, blob: paired.keyBlob)
                let id = try await client.openInput(session: session, key: key)
                self.typing.sent(open: session, id: id)
            } catch {
                // Face ID was cancelled, or the connection went.
                self.typing.close(session)
                return
            }
            // An answer that never comes is not waited for forever.
            try? await Task.sleep(for: .seconds(15))
            if case .opening? = self.typing.state(of: session) { self.typing.close(session) }
        }
    }

    /// Stops typing now. The PC ends its window when the session is attached
    /// again, so the phone does that rather than leave the window open.
    func stopTyping(_ session: String) {
        typing.close(session)
        outbox[session] = nil
        guard !isDemo, let attach = watch.reattach(session) else { return }
        Task { await send([attach]) }
    }

    /// Keys pressed for `session`. Dropped unless a window is open.
    func type(_ bytes: [UInt8], into session: String) {
        guard typing.isOpen(session), !isDemo else { return }
        outbox[session, default: InputBuffer()].append(Data(bytes))
        guard flushTask == nil else { return }
        // Keys that come close together go as one message: the PC takes 20 a second.
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard let self else { return }
            self.flushTask = nil
            await self.flush()
        }
    }

    private func flush() async {
        let pending = outbox
        outbox = [:]
        for (session, var buffer) in pending where typing.isOpen(session) {
            for piece in buffer.drain() {
                _ = try? await client?.send(.inputWrite(InputWrite(sessionId: session, data: piece)))
            }
        }
    }

    /// The terminal's size in characters changed. Sent to the PC only while a
    /// window is open, and then only once the size has settled; the PC's own
    /// terminal takes this size too, as a session has just one.
    func terminalSized(_ session: String, cols: Int, rows: Int) {
        sizes[session] = (cols, rows)
        guard typing.isOpen(session), !isDemo else { return }
        sendSize(session)
    }

    private func sendSize(_ session: String) {
        guard let size = sizes[session] else { return }
        sizeTask?.cancel()
        sizeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, self.typing.isOpen(session) else { return }
            let resize = Resize(
                sessionId: session, cols: UInt16(clamping: min(max(size.cols, 2), 1000)),
                rows: UInt16(clamping: min(max(size.rows, 1), 500)))
            _ = try? await self.client?.send(.resize(resize))
        }
    }

    private func windowOpened(_ window: InputWindow) {
        typing.granted(window)
        sendSize(window.sessionId)
        let session = window.sessionId
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Double(window.seconds) + 0.3))
            guard let self, !self.typing.isOpen(session) else { return }
            self.typing.close(session)
        }
    }

    /// Sends messages, remembering the id of each attach so an `error` can be matched to it.
    private func send(_ bodies: [Body]) async {
        guard let client else { return }
        for body in bodies {
            guard let id = try? await client.send(body) else { return }
            if case let .outputAttach(attach) = body { watch.sent(attach: attach.sessionId, id: id) }
        }
    }

    /// A few acknowledgements a second at most: the PC takes 20 messages a second.
    private func scheduleAck() {
        guard ackTask == nil else { return }
        ackTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self else { return }
            self.ackTask = nil
            await self.send(self.watch.acks())
        }
    }

    private func handle(_ envelope: Envelope) {
        // An answer to a project action also moves the project on the board.
        if control.answered(envelope) {
            dashboard.apply(envelope.body)
            return
        }
        if handleLogs(envelope) { return }
        if approvals.apply(envelope, at: .now) {
            if case let .approval(approval) = envelope.body {
                mayAnswerAgents = true
                approvalAside = nil
                startApprovalClock(approval)
            }
            return
        }
        switch envelope.body {
        case let .output(output):
            if let data = watch.receive(output) {
                sinks[output.sessionId]?(data)
                scheduleAck()
            }
        case let .detach(detach):
            watch.detached(detach.sessionId)
            typing.close(detach.sessionId)
        case let .inputWindow(window):
            windowOpened(window)
        case let .sessionCreated(created):
            guard envelope.id == pendingCreate else { return }
            pendingCreate = nil
            creation = .idle
            createdHere.insert(created.sessionId)
            justCreated = created.sessionId
        case let .error(error):
            if envelope.id != 0, envelope.id == pendingCreate {
                pendingCreate = nil
                creation = .failed(error.code)
                return
            }
            if typing.failed(id: envelope.id, code: error.code) { return }
            if watch.failed(id: envelope.id, code: error.code) { return }
            // Typing that the PC refuses means the window is gone, whichever message it was.
            if error.code == .permissionDenied { typing.closeAll() }
            dashboard.apply(envelope.body)
        default:
            dashboard.apply(envelope.body)
        }
    }

    // MARK: The connection

    func start() {
        // `.notSignedIn` ends in `stop()` or `retrySignIn()`: the Face ID sheet itself makes the
        // app inactive and active again, which calls this.
        guard !isDemo, loop == nil, let paired, link != .removed, link != .notSignedIn else { return }
        loop = Task { [weak self] in
            var attempt = 0
            while !Task.isCancelled {
                guard let self else { return }
                self.onlineSince = nil
                do {
                    try await self.session(with: paired)
                } catch ClientError.refused(.authFailed, _) {
                    self.link = .removed
                    self.loop = nil
                    return
                } catch ClientError.signingFailed {
                    if Task.isCancelled { return }
                    self.link = .notSignedIn
                    self.loop = nil
                    return
                } catch {
                    if Task.isCancelled { return }
                    self.link = .offline
                }
                // A connection that held starts the waits over. One that ends at once doesn't,
                // or each try would ask for Face ID a second after the last.
                if let since = self.onlineSince, since.duration(to: .now) > .seconds(30) { attempt = 0 }
                try? await Task.sleep(for: .seconds(Backoff.delay(attempt: attempt)))
                attempt += 1
            }
        }
    }

    /// The user asks to sign in again after Face ID was cancelled.
    func retrySignIn() {
        guard link == .notSignedIn else { return }
        link = .offline
        start()
    }

    func stop() {
        loop?.cancel()
        loop = nil
        if link != .removed { link = .offline }
    }

    private func session(with paired: PairedPC) async throws {
        link = .connecting
        let key = try DeviceKeys.load(kind: paired.keyKind, blob: paired.keyBlob)
        var lastError: Error = ClientError.closed
        for target in Targets.of(host: paired.host, addresses: paired.addresses) {
            guard let transport = PinnedTLSTransport(host: target, port: paired.port, pin: paired.certSha256) else { continue }
            var online = false
            do {
                try await transport.start()
                let client = Client(transport: transport, appVersion: Self.version)
                tiers = try await client.signIn(deviceId: paired.deviceId, certSha256: paired.certSha256, key: key)
                mayAnswerAgents = await client.mayAnswerAgents
                dashboard = Dashboard()
                // A write window belongs to one connection.
                typing.closeAll()
                outbox = [:]
                self.client = client
                link = .online
                online = true
                onlineSince = .now
                if tiers.contains(.terminal) { await send(watch.resume()) }
                let keepAlive = Task {
                    // The PC ends a connection that stays silent for 5 minutes.
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(60))
                        _ = try? await client.send(.ping)
                    }
                }
                defer {
                    keepAlive.cancel()
                    // Not when a newer connection took over while this one was ending.
                    if self.client === client {
                        self.control.connectionLost()
                        self.approvals.connectionLost()
                        self.approvalClock?.cancel()
                        self.logRequests = [:]
                        self.client = nil
                        self.typing.closeAll()
                        self.outbox = [:]
                    }
                }
                while true {
                    handle(try await client.receive())
                }
            } catch {
                transport.close()
                // A refusal or a connection that was up is not fixed by another address.
                if online { throw error }
                if case ClientError.refused = error { throw error }
                // Another address would only ask for Face ID again.
                if case ClientError.signingFailed = error { throw error }
                lastError = error
            }
        }
        throw lastError
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"
    }
}
