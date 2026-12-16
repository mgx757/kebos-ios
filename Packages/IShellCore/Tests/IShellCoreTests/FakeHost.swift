import Foundation
@testable import IShellCore

/// One end of an in-memory connection.
final class PipeEnd: Transport, @unchecked Sendable {
    private let outgoing: AsyncStream<Data>.Continuation
    private var incoming: AsyncStream<Data>.Iterator

    init(outgoing: AsyncStream<Data>.Continuation, incoming: AsyncStream<Data>) {
        self.outgoing = outgoing
        self.incoming = incoming.makeAsyncIterator()
    }

    static func pair() -> (PipeEnd, PipeEnd) {
        let (aToB, aToBIn) = AsyncStream.makeStream(of: Data.self)
        let (bToA, bToAIn) = AsyncStream.makeStream(of: Data.self)
        return (PipeEnd(outgoing: aToBIn, incoming: bToA), PipeEnd(outgoing: bToAIn, incoming: aToB))
    }

    func send(_ data: Data) async throws { outgoing.yield(data) }

    func receive() async throws -> Data {
        guard let data = await incoming.next() else { throw ClientError.closed }
        return data
    }

    func close() { outgoing.finish() }
}

/// What the PC does, written from the specification and checked with the
/// same signature code the phone uses.
final class FakeHost: @unchecked Sendable {
    enum Mode {
        case normal
        case refusePairing
        case speakVersion(UInt64)
        case oversizeBeforeSignIn
    }

    let cert = Data(repeating: 0xcd, count: 32)
    let connection = Data(repeating: 0xa0, count: 16)
    let nonce = Data(repeating: 0x05, count: 32)
    let deviceId = "00112233445566778899aabbccddeeff"
    let token = "AbCdEfGhIjKlMnOp-_12"
    var mode = Mode.normal
    var knownKey: Data?
    private let end: PipeEnd
    private var buffer: FrameBuffer
    private(set) var sawSignIn = false

    init(end: PipeEnd, mode: Mode = .normal, knownKey: Data? = nil) {
        self.end = end
        self.mode = mode
        self.knownKey = knownKey
        buffer = FrameBuffer(limit: Limits.maxFrame)
    }

    func send(_ body: Body, id: UInt64 = 0) async throws {
        try await end.send(Wire.frame(Envelope(id: id, body: body)))
    }

    func read() async throws -> Envelope {
        while true {
            if let payload = try buffer.next() {
                guard case let .message(envelope) = Wire.parse(payload, strict: true) else {
                    throw ClientError.badMessage
                }
                return envelope
            }
            buffer.append(try await end.receive())
        }
    }

    func error(_ code: WireCode, _ message: String) async throws {
        try await send(.error(WireError(code: code, message: message)))
    }

    /// Runs one connection to its end.
    func run() async {
        do { try await serve() } catch { end.close() }
    }

    private func serve() async throws {
        guard case .hello = try await read().body else { return }
        if case let .speakVersion(version) = mode {
            try await send(.hello(Hello(app: "kebos-shell", appVersion: "1.9.0", protocol: [version])))
            return
        }
        try await send(.hello(Hello(app: "kebos-shell", appVersion: "1.9.0")))
        if case .oversizeBeforeSignIn = mode {
            // A frame of 5,000 bytes before the phone is signed in.
            var frame = Data([0x88, 0x13, 0, 0])
            frame.append(Data(repeating: 0x20, count: 5000))
            try await end.send(frame)
            return
        }
        try await send(.challenge(Challenge(nonce: nonce, connection: connection)))
        let message = try await read()
        switch message.body {
        case let .pair(pair):
            if case .refusePairing = mode {
                try await error(.permissionDenied, "The pairing was not allowed.")
                return
            }
            let signed = Transcript.pair(
                cert: cert, connection: connection, token: pair.token, publicKey: pair.publicKey)
            guard pair.token == token, let signed,
                  Signature.verify(publicKey: pair.publicKey, message: signed, signature: pair.signature)
            else {
                try await error(.permissionDenied, "The pairing was not allowed.")
                return
            }
            knownKey = pair.publicKey
            try await send(.pairPending(PairPending(code: "123456")))
            try await send(.paired(Paired(deviceId: deviceId)))
            end.close()
        case let .auth(auth):
            guard let key = knownKey, let device = Hex.decode(auth.deviceId),
                  Signature.verify(
                      publicKey: key,
                      message: Transcript.auth(cert: cert, connection: connection, nonce: nonce, device: device),
                      signature: auth.signature)
            else {
                try await error(.authFailed, "The sign-in was not accepted.")
                return
            }
            sawSignIn = true
            try await send(.ready(Ready(deviceId: auth.deviceId, tiers: [.read])))
            try await send(snapshot)
        default:
            try await error(.invalidInput, "Not expected.")
        }
    }

    var snapshot: Body {
        .snapshot(Snapshot(
            projects: [ProjectInfo(id: "web-api", name: "Web API", state: .ready)],
            sessions: [], ports: [PortInfo(port: 3000, pid: 42, process: "node.exe")],
            health: Health(appMemoryMb: 120, cpuPercent: 7, memoryUsedPercent: 61)))
    }
}
