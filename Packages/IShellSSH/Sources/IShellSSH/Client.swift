import Foundation
import NIOCore
import NIOPosix
import NIOSSH

public struct CommandResult: Sendable, Equatable {
    public var status: Int?
    public var stdout: Data
    public var stderr: Data
    /// More output came than `maxBytes`; the rest was dropped.
    public var truncated: Bool
    public var text: String { String(decoding: stdout, as: UTF8.self) }
    public var errorText: String { String(decoding: stderr, as: UTF8.self) }
}

/// One connection to one server: host key checked, logged in, ready to run
/// commands or open terminals. Make it with `connect`.
public final class SSHClient: @unchecked Sendable {
    private let group: MultiThreadedEventLoopGroup
    private let channel: Channel
    private let state: State
    /// The server's key, as pinned (known once the login has gone through).
    public var fingerprint: String { state.hostKey.seen ?? "?" }
    public var algorithm: String { state.hostKey.algorithm ?? "?" }

    private init(group: MultiThreadedEventLoopGroup, channel: Channel, state: State) {
        self.group = group
        self.channel = channel
        self.state = state
    }

    public var isOpen: Bool { channel.isActive }

    /// Connects, checks the host key, logs in. Throws an `SSHFailure`. `timeout` is for the
    /// network to answer; then the server has `handshake` seconds to show its key and `login`
    /// seconds to accept ours. The time a person takes to look at a new key doesn't count.
    public static func connect(
        host: String, port: Int = 22, user: String, credential: SSHCredential,
        trust: HostTrust, approval: HostKeyApproval, timeout: TimeInterval = 10,
        handshake: Int = 15, login: Int = 30
    ) async throws -> SSHClient {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let state = State(host: host, port: port, trust: trust, approval: approval, credential: credential, user: user)
        let bootstrap = ClientBootstrap(group: group)
            .channelInitializer { channel in
                channel.pipeline.addHandlers([
                    NIOSSHHandler(
                        role: .client(.init(userAuthDelegate: state.auth, serverAuthDelegate: state.hostKey)),
                        allocator: channel.allocator, inboundChildChannelInitializer: nil),
                    state.errors,
                ])
            }
            .connectTimeout(.seconds(Int64(timeout)))
            .channelOption(ChannelOptions.socket(SocketOptionLevel(IPPROTO_TCP), TCP_NODELAY), value: 1)
            // A server that is gone without a word is noticed in about a minute.
            .channelOption(ChannelOptions.socket(SocketOptionLevel(SOL_SOCKET), SO_KEEPALIVE), value: 1)
            .channelOption(ChannelOptions.socket(SocketOptionLevel(IPPROTO_TCP), Self.keepAliveIdle), value: 30)
            .channelOption(ChannelOptions.socket(SocketOptionLevel(IPPROTO_TCP), TCP_KEEPINTVL), value: 10)
            .channelOption(ChannelOptions.socket(SocketOptionLevel(IPPROTO_TCP), TCP_KEEPCNT), value: 3)
        let channel: Channel
        do {
            channel = try await bootstrap.connect(host: host, port: port).get()
        } catch {
            try? await group.shutdownGracefully()
            throw SSHFailure.unreachable(Self.describe(error))
        }
        let client = SSHClient(group: group, channel: channel, state: state)
        let limit = state.limit(channel, handshake: handshake, login: login)
        defer { limit.cancel() }
        do {
            // A channel opens only once the login has gone through, so opening
            // and closing one is how we learn that it did.
            let handler = try await channel.pipeline.handler(type: NIOSSHHandler.self).get()
            let probe = channel.eventLoop.makePromise(of: Channel.self)
            state.watch(channel) { probe.fail($0) }
            channel.eventLoop.execute {
                handler.createChannel(probe) { child, _ in child.eventLoop.makeSucceededVoidFuture() }
            }
            let child = try await probe.futureResult.get()
            try? await child.close().get()
        } catch {
            let failure = state.explain(error)
            await client.close()
            throw failure
        }
        return client
    }

    #if canImport(Darwin)
    private static let keepAliveIdle = TCP_KEEPALIVE
    #else
    private static let keepAliveIdle = TCP_KEEPIDLE
    #endif

    /// Runs one command. Output beyond `maxBytes` (each of stdout and stderr) is dropped.
    /// After `timeout` seconds, if given, it stops waiting and throws; the command itself may go on.
    public func run(_ command: String, maxBytes: Int = 1 << 20, timeout: Int? = nil) async throws -> CommandResult {
        let done = channel.eventLoop.makePromise(of: Void.self)
        let handler = SessionHandler(limit: maxBytes, done: done) { channel in
            channel.triggerUserOutboundEvent(SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true), promise: nil)
        }
        let started = channel.eventLoop.makePromise(of: Channel.self)
        let limit = timeout.map { seconds in
            channel.eventLoop.scheduleTask(in: .seconds(Int64(seconds))) {
                started.fail(SSHFailure.closed("timed out"))
                done.fail(SSHFailure.closed("timed out"))
            }
        }
        defer { limit?.cancel() }
        let child: Channel
        do {
            child = try await open(handler, created: started)
        } catch {
            done.fail(error)
            throw error
        }
        defer { child.close(promise: nil) }
        do { try await done.futureResult.get() } catch { throw state.explain(error) }
        return CommandResult(status: handler.exitStatus, stdout: handler.stdout, stderr: handler.stderr, truncated: handler.truncated)
    }

    /// A terminal: a pty with a login shell.
    public func openShell(cols: Int, rows: Int, term: String = "xterm-256color") async throws -> ShellSession {
        let (stream, continuation) = AsyncStream<Data>.makeStream(bufferingPolicy: .unbounded)
        let done = channel.eventLoop.makePromise(of: Void.self)
        let handler = SessionHandler(limit: .max, done: done, live: continuation) { channel in
            let pty = SSHChannelRequestEvent.PseudoTerminalRequest(
                wantReply: true, term: term, terminalCharacterWidth: cols, terminalRowHeight: rows,
                terminalPixelWidth: 0, terminalPixelHeight: 0, terminalModes: SSHTerminalModes([:]))
            channel.triggerUserOutboundEvent(pty, promise: nil)
            channel.triggerUserOutboundEvent(SSHChannelRequestEvent.ShellRequest(wantReply: true), promise: nil)
        }
        let child = try await open(handler)
        return ShellSession(channel: child, output: stream, ended: done.futureResult)
    }

    public func close() async {
        try? await channel.close().get()
        try? await group.shutdownGracefully()
    }

    private func open(_ handler: SessionHandler, created: EventLoopPromise<Channel>? = nil) async throws -> Channel {
        let created = created ?? channel.eventLoop.makePromise(of: Channel.self)
        let ssh: NIOSSHHandler
        do {
            ssh = try await channel.pipeline.handler(type: NIOSSHHandler.self).get()
        } catch {
            created.fail(error)
            throw state.explain(error)
        }
        state.watch(channel) { created.fail($0) }
        // NIOSSH wants this called on the connection's own event loop.
        channel.eventLoop.execute {
            ssh.createChannel(created) { child, kind in
                guard kind == .session else { return child.eventLoop.makeFailedFuture(SSHFailure.closed("not a session")) }
                return child.pipeline.addHandler(handler)
            }
        }
        do { return try await created.futureResult.get() } catch { throw state.explain(error) }
    }

    static func describe(_ error: Error) -> String {
        let text = "\(error)"
        if text.contains("Connection refused") { return "connection refused" }
        if text.contains("timeout") || text.contains("Timeout") { return "timed out" }
        return text
    }
}

/// A shell on the server. Read `output`, send with `write`, tell the server the size with `resize`.
public final class ShellSession: @unchecked Sendable {
    public let output: AsyncStream<Data>
    private let channel: Channel
    private let ended: EventLoopFuture<Void>

    init(channel: Channel, output: AsyncStream<Data>, ended: EventLoopFuture<Void>) {
        self.channel = channel
        self.output = output
        self.ended = ended
    }

    public func write(_ data: Data) {
        var buffer = channel.allocator.buffer(capacity: data.count)
        buffer.writeBytes(data)
        channel.writeAndFlush(SSHChannelData(type: .channel, data: .byteBuffer(buffer)), promise: nil)
    }

    public func resize(cols: Int, rows: Int) {
        channel.triggerUserOutboundEvent(
            SSHChannelRequestEvent.WindowChangeRequest(
                terminalCharacterWidth: cols, terminalRowHeight: rows, terminalPixelWidth: 0, terminalPixelHeight: 0),
            promise: nil)
    }

    public func close() { channel.close(promise: nil) }
}

// MARK: Plumbing

/// What the delegates saw, so a failure can be explained afterwards.
final class State: @unchecked Sendable {
    let hostKey: HostKeyCheck
    let auth: Auth
    let errors = ParentErrors()
    private let lock = NSLock()
    private var timedOut = false

    init(host: String, port: Int, trust: HostTrust, approval: HostKeyApproval, credential: SSHCredential, user: String) {
        hostKey = HostKeyCheck(host: host, port: port, trust: trust, approval: approval)
        auth = Auth(user: user, offer: credential.offer)
    }

    /// Fails `fail` when the connection closes before whoever waits was answered.
    func watch(_ channel: Channel, _ fail: @escaping @Sendable (Error) -> Void) {
        channel.closeFuture.whenComplete { _ in fail(SSHFailure.closed(nil)) }
    }

    /// Closes the connection when the server doesn't show its key, or answer the login, in time.
    /// Counted in ticks of the connection's own loop: signing with Face ID holds the loop, so the
    /// time it takes isn't counted against the server.
    func limit(_ channel: Channel, handshake: Int, login: Int) -> RepeatedTask {
        var waited = 0, sawKey = false
        return channel.eventLoop.scheduleRepeatedTask(initialDelay: .seconds(1), delay: .seconds(1)) { [self] task in
            if hostKey.isAsking { return }
            if !sawKey, hostKey.seen != nil {
                sawKey = true
                waited = 0
            }
            waited += 1
            guard waited > (sawKey ? login : handshake) else { return }
            task.cancel()
            lock.withLock { timedOut = true }
            channel.close(promise: nil)
        }
    }

    func explain(_ error: Error) -> SSHFailure {
        if let failure = error as? SSHFailure, failure != .closed(nil) { return failure }
        if lock.withLock({ timedOut }) { return .unreachable("timed out") }
        if let changed = hostKey.changedFrom { return .hostKeyChanged(expected: changed, got: hostKey.seen ?? "?") }
        if hostKey.rejected { return .hostKeyRejected }
        if auth.refused { return .loginRefused }
        if let signing = auth.signingError { return .keyUnavailable(signing) }
        if hostKey.seen == nil { return .noCommonAlgorithm }
        if let last = errors.last { return .closed("\(last)") }
        return .closed(nil)
    }
}

final class HostKeyCheck: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let host: String, port: Int, trust: HostTrust, approval: HostKeyApproval
    private let lock = NSLock()
    private var _seen: String?, _algorithm: String?, _changedFrom: String?, _rejected = false, _asking = false

    init(host: String, port: Int, trust: HostTrust, approval: HostKeyApproval) {
        self.host = host; self.port = port; self.trust = trust; self.approval = approval
    }

    var seen: String? { lock.withLock { _seen } }
    var algorithm: String? { lock.withLock { _algorithm } }
    var changedFrom: String? { lock.withLock { _changedFrom } }
    var rejected: Bool { lock.withLock { _rejected } }
    /// A person is looking at the server's key.
    var isAsking: Bool { lock.withLock { _asking } }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let fingerprint = Fingerprint.of(hostKey), algorithm = Fingerprint.algorithm(of: hostKey)
        lock.withLock { _seen = fingerprint; _algorithm = algorithm }
        switch trust.verdict(for: fingerprint) {
        case .trusted:
            validationCompletePromise.succeed(())
        case let .changed(expected):
            lock.withLock { _changedFrom = expected }
            validationCompletePromise.fail(SSHFailure.hostKeyChanged(expected: expected, got: fingerprint))
        case .firstUse:
            let (host, port, approval) = (host, port, approval)
            lock.withLock { _asking = true }
            Task {
                let accepted = await approval.approve(host: host, port: port, algorithm: algorithm, fingerprint: fingerprint)
                self.lock.withLock { self._asking = false }
                if accepted {
                    validationCompletePromise.succeed(())
                } else {
                    self.lock.withLock { self._rejected = true }
                    validationCompletePromise.fail(SSHFailure.hostKeyRejected)
                }
            }
        }
    }
}

final class Auth: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    let user: String
    let offer: NIOSSHUserAuthenticationOffer.Offer
    private let lock = NSLock()
    private var tried = false, _refused = false

    init(user: String, offer: NIOSSHUserAuthenticationOffer.Offer) { self.user = user; self.offer = offer }
    var refused: Bool { lock.withLock { _refused } }
    var signingError: String? { nil }

    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        let again = lock.withLock { () -> Bool in defer { tried = true }; return tried }
        if again {
            // A second ask means the server said no. Succeeding with nil would
            // leave the connection hanging until the server's own timeout.
            lock.withLock { _refused = true }
            nextChallengePromise.fail(SSHFailure.loginRefused)
            return
        }
        nextChallengePromise.succeed(NIOSSHUserAuthenticationOffer(username: user, serviceName: "", offer: offer))
    }
}

final class ParentErrors: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = Any
    private let lock = NSLock()
    private var _last: Error?
    var last: Error? { lock.withLock { _last } }
    func errorCaught(context: ChannelHandlerContext, error: Error) {
        lock.withLock { _last = error }
        context.close(promise: nil)
    }
}

/// Collects one session channel's output (or streams it, for a terminal).
final class SessionHandler: ChannelDuplexHandler, @unchecked Sendable {
    typealias InboundIn = SSHChannelData
    typealias OutboundIn = SSHChannelData
    private let limit: Int
    private let done: EventLoopPromise<Void>
    private let live: AsyncStream<Data>.Continuation?
    private let start: (Channel) -> Void
    private let lock = NSLock()
    private var out = Data(), err = Data(), exit: Int?, cut = false

    init(limit: Int, done: EventLoopPromise<Void>, live: AsyncStream<Data>.Continuation? = nil, start: @escaping (Channel) -> Void) {
        self.limit = limit; self.done = done; self.live = live; self.start = start
    }

    var stdout: Data { lock.withLock { out } }
    var stderr: Data { lock.withLock { err } }
    var exitStatus: Int? { lock.withLock { exit } }
    var truncated: Bool { lock.withLock { cut } }

    func handlerAdded(context: ChannelHandlerContext) {
        context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { _ in }
    }

    func channelActive(context: ChannelHandlerContext) { start(context.channel) }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let message = unwrapInboundIn(data)
        guard case .byteBuffer(var buffer) = message.data else { return }
        let bytes = Data(buffer.readBytes(length: buffer.readableBytes) ?? [])
        if let live { live.yield(bytes); return }
        lock.withLock {
            func add(_ target: inout Data) {
                let room = max(0, limit - target.count)
                target += bytes.prefix(room)
                if bytes.count > room { cut = true }
            }
            switch message.type {
            case .channel: add(&out)
            case .stdErr: add(&err)
            default: break
            }
        }
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let status = event as? SSHChannelRequestEvent.ExitStatus { lock.withLock { exit = status.exitStatus } }
    }

    func channelInactive(context: ChannelHandlerContext) {
        live?.finish()
        done.succeed(())
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        live?.finish()
        done.fail(error)
        context.close(promise: nil)
    }
}
