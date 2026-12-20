import Crypto
import Foundation
import NIOCore
import NIOPosix
import NIOSSH

// Phase A experiment: what an SSH client on swift-nio-ssh can and cannot do.
// Usage:
//   SSHSpike <host> <port> <user> password <password> exec <command>
//   SSHSpike <host> <port> <user> ed25519 <raw-key-file> exec <command>
//   SSHSpike <host> <port> <user> p256 <raw-key-file> exec <command>
//   ... shell   (opens a pty, types a few lines, resizes, reads back)
//   ... pin <SHA256:fingerprint> may be added before "exec"/"shell" to pin the host key.
// A raw key file is the key's own bytes (32 for ed25519, 32 for P-256), made by `keygen`.

struct Failure: Error, CustomStringConvertible { let description: String }

func fingerprint(of key: NIOSSHPublicKey) -> String {
    let line = String(openSSHPublicKey: key)
    let parts = line.split(separator: " ")
    guard parts.count >= 2, let blob = Data(base64Encoded: String(parts[1])) else { return "?" }
    let digest = SHA256.hash(data: blob)
    return "SHA256:" + Data(digest).base64EncodedString().replacingOccurrences(of: "=", with: "")
}

final class Auth: NIOSSHClientUserAuthenticationDelegate {
    let user: String
    let offer: NIOSSHUserAuthenticationOffer.Offer
    var tried = false
    var refused = false
    init(user: String, offer: NIOSSHUserAuthenticationOffer.Offer) { self.user = user; self.offer = offer }
    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        FileHandle.standardError.write(Data("[delegate] auth asked, tried=\(tried)\n".utf8))
        // Offer once; a second ask means the server said no. Giving up ends the loop.
        if tried { refused = true; nextChallengePromise.fail(Failure(description: "the server refused the login")); return }
        tried = true
        nextChallengePromise.succeed(NIOSSHUserAuthenticationOffer(username: user, serviceName: "", offer: offer))
    }
}

final class HostKey: NIOSSHClientServerAuthenticationDelegate {
    let pin: String?
    var seen: String?
    var changed = false
    init(pin: String?) { self.pin = pin }
    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let shown = fingerprint(of: hostKey)
        seen = shown
        FileHandle.standardError.write(Data("[delegate] host key \(shown)\n".utf8))
        if let pin, pin != shown {
            changed = true
            validationCompletePromise.fail(Failure(description: "HOST KEY CHANGED: expected \(pin), got \(shown)"))
        } else {
            validationCompletePromise.succeed(())
        }
    }
}

/// Collects what a session channel sends, and runs one request on it.
final class SessionHandler: ChannelDuplexHandler {
    typealias InboundIn = SSHChannelData
    typealias OutboundIn = SSHChannelData
    var out = Data(), err = Data()
    var exit: Int?
    let done: EventLoopPromise<Void>
    let start: (Channel) -> Void
    init(done: EventLoopPromise<Void>, start: @escaping (Channel) -> Void) { self.done = done; self.start = start }
    func handlerAdded(context: ChannelHandlerContext) {
        context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { _ in }
    }
    func channelActive(context: ChannelHandlerContext) { start(context.channel) }
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let message = unwrapInboundIn(data)
        guard case .byteBuffer(var buffer) = message.data else { return }
        let bytes = Data(buffer.readBytes(length: buffer.readableBytes) ?? [])
        switch message.type {
        case .channel: out += bytes
        case .stdErr: err += bytes
        default: break
        }
    }
    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let status = event as? SSHChannelRequestEvent.ExitStatus { exit = status.exitStatus }
    }
    func channelInactive(context: ChannelHandlerContext) { done.succeed(()) }
    func errorCaught(context: ChannelHandlerContext, error: Error) { done.fail(error); context.close(promise: nil) }
}

/// Remembers why the connection failed (a refused key, a rejected login), so the caller can say so.
final class ParentErrors: ChannelInboundHandler {
    typealias InboundIn = Any
    private(set) var last: Error?
    func errorCaught(context: ChannelHandlerContext, error: Error) {
        last = error
        context.close(promise: nil)
    }
}

struct Connection {
    let group: MultiThreadedEventLoopGroup
    let channel: Channel
    let hostKey: HostKey
    let auth: Auth
    let errors: ParentErrors

    static func open(host: String, port: Int, user: String, offer: NIOSSHUserAuthenticationOffer.Offer, pin: String?) async throws -> Connection {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let hostKey = HostKey(pin: pin)
        let auth = Auth(user: user, offer: offer)
        let errors = ParentErrors()
        let bootstrap = ClientBootstrap(group: group)
            .channelInitializer { channel in
                channel.pipeline.addHandlers([
                    NIOSSHHandler(
                        role: .client(.init(userAuthDelegate: auth, serverAuthDelegate: hostKey)),
                        allocator: channel.allocator, inboundChildChannelInitializer: nil),
                    errors,
                ])
            }
            .connectTimeout(.seconds(10))
            .channelOption(ChannelOptions.socket(SocketOptionLevel(IPPROTO_TCP), TCP_NODELAY), value: 1)
        let channel = try await bootstrap.connect(host: host, port: port).get()
        return Connection(group: group, channel: channel, hostKey: hostKey, auth: auth, errors: errors)
    }

    /// A session channel running `request`; returns its handler once the channel is done.
    func session(_ request: @escaping (Channel) -> Void, before: ((Channel) -> Void)? = nil, wait: Bool = true) async throws -> (SessionHandler, Channel) {
        let handler = try await channel.pipeline.handler(type: NIOSSHHandler.self).get()
        let done = channel.eventLoop.makePromise(of: Void.self)
        let created = channel.eventLoop.makePromise(of: Channel.self)
        let session = SessionHandler(done: done, start: request)
        // If the connection ends first (login refused, host key refused), say so instead of waiting.
        let errors = self.errors
        let hostKey = self.hostKey
        let auth = self.auth
        channel.closeFuture.whenComplete { _ in
            let why = hostKey.changed ? "the server's host key is not the pinned one" :
                hostKey.seen == nil ? "no host key was offered we can use (algorithms do not match)" :
                auth.tried ? "the login was refused" :
                errors.last.map { "\($0)" } ?? "the connection closed before a session opened"
            created.fail(Failure(description: why))
            done.fail(Failure(description: why))
        }
        handler.createChannel(created) { child, kind in
            guard kind == .session else { return channel.eventLoop.makeFailedFuture(Failure(description: "not a session")) }
            return child.pipeline.addHandler(session)
        }
        let child = try await created.futureResult.get()
        if wait { try await done.futureResult.get() }
        return (session, child)
    }

    func close() async {
        try? await channel.close().get()
        try? await group.shutdownGracefully()
    }
}

func exec(_ command: String, on connection: Connection) async throws -> (out: String, err: String, status: Int?) {
    let (s, _) = try await connection.session { channel in
        channel.triggerUserOutboundEvent(SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true), promise: nil)
    }
    return (String(decoding: s.out, as: UTF8.self), String(decoding: s.err, as: UTF8.self), s.exit)
}

func shell(on connection: Connection) async throws -> String {
    let (s, child) = try await connection.session({ channel in
        let pty = SSHChannelRequestEvent.PseudoTerminalRequest(
            wantReply: true, term: "xterm-256color", terminalCharacterWidth: 80, terminalRowHeight: 24,
            terminalPixelWidth: 0, terminalPixelHeight: 0, terminalModes: SSHTerminalModes([:]))
        channel.triggerUserOutboundEvent(pty, promise: nil)
        channel.triggerUserOutboundEvent(SSHChannelRequestEvent.ShellRequest(wantReply: true), promise: nil)
    }, wait: false)
    func type(_ text: String) {
        var buffer = child.allocator.buffer(capacity: text.utf8.count)
        buffer.writeString(text)
        child.writeAndFlush(SSHChannelData(type: .channel, data: .byteBuffer(buffer)), promise: nil)
    }
    try await Task.sleep(for: .milliseconds(600))
    type("stty size\n")
    try await Task.sleep(for: .milliseconds(300))
    child.triggerUserOutboundEvent(
        SSHChannelRequestEvent.WindowChangeRequest(terminalCharacterWidth: 50, terminalRowHeight: 20, terminalPixelWidth: 0, terminalPixelHeight: 0),
        promise: nil)
    try await Task.sleep(for: .milliseconds(300))
    type("stty size; echo çé😀 عربي; exit\n")
    try await Task.sleep(for: .milliseconds(800))
    try? await child.close().get()
    return String(decoding: s.out, as: UTF8.self)
}

// MARK: Command line

func rawKey(_ path: String) throws -> Data {
    guard let data = FileManager.default.contents(atPath: path) else { throw Failure(description: "no key file \(path)") }
    return data
}

setvbuf(stdout, nil, _IOLBF, 0)
var args = Array(CommandLine.arguments.dropFirst())
if args.first == "keygen" {
    // keygen ed25519|p256 <prefix>: writes <prefix>.key (raw) and prints the OpenSSH public key line.
    let kind = args[1], prefix = args[2]
    switch kind {
    case "ed25519":
        let key = Curve25519.Signing.PrivateKey()
        try key.rawRepresentation.write(to: URL(fileURLWithPath: prefix + ".key"))
        print(String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: key).publicKey))
    case "p256":
        let key = P256.Signing.PrivateKey()
        try key.rawRepresentation.write(to: URL(fileURLWithPath: prefix + ".key"))
        print(String(openSSHPublicKey: NIOSSHPrivateKey(p256Key: key).publicKey))
    default: throw Failure(description: "kind?")
    }
    exit(0)
}

guard args.count >= 6 else { print("usage: see the top of main.swift"); exit(2) }
let host = args[0], port = Int(args[1])!, user = args[2], kind = args[3], secret = args[4]
args.removeFirst(5)
var pin: String?
if args.first == "pin" { pin = args[1]; args.removeFirst(2) }
let offer: NIOSSHUserAuthenticationOffer.Offer
switch kind {
case "password": offer = .password(.init(password: secret))
case "ed25519": offer = .privateKey(.init(privateKey: NIOSSHPrivateKey(ed25519Key: try .init(rawRepresentation: rawKey(secret)))))
case "p256": offer = .privateKey(.init(privateKey: NIOSSHPrivateKey(p256Key: try .init(rawRepresentation: rawKey(secret)))))
default: throw Failure(description: "kind \(kind)?")
}
var opened: Connection?
do {
    let connection = try await Connection.open(host: host, port: port, user: user, offer: offer, pin: pin)
    opened = connection
    switch args[0] {
    case "exec":
        let result = try await exec(args.dropFirst().joined(separator: " "), on: connection)
        print("status: \(result.status.map(String.init) ?? "nil")")
        print("stdout: \(result.out.debugDescription)")
        print("stderr: \(result.err.debugDescription)")
    case "shell":
        print("shell: \(try await shell(on: connection).debugDescription)")
    default: print("exec or shell?")
    }
    await connection.close()
} catch {
    var why = "\(error)"
    if let c = opened {
        if c.hostKey.changed { why = "HOST KEY CHANGED (pinned key refused)" }
        else if c.auth.refused { why = "LOGIN REFUSED" }
        else if c.hostKey.seen == nil { why = "NO COMMON ALGORITHM (server host key or cipher not supported): \(error)" }
    }
    print("FAILED: \(why)")
    exit(1)
}
