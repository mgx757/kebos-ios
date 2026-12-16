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

    private(set) var paired: PairedPC?
    private(set) var link = Link.offline
    private(set) var tiers: [Tier] = []
    private(set) var dashboard = Dashboard()
    private(set) var pairing = Pairing.idle

    private var loop: Task<Void, Never>?

    init() {
        paired = PairedStore.load()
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
                    try PairedStore.save(record)
                    paired = record
                    pairing = .idle
                    start()
                    return
                } catch let error as ClientError {
                    transport.close()
                    // The PC answered: another address won't change that.
                    if case .refused = error { throw error }
                    lastError = error
                } catch {
                    transport.close()
                    lastError = error
                }
            }
            throw lastError
        } catch let error as ClientError {
            if case .refused = error { pairing = .failed(key: "pair.error.denied") } else { pairing = .failed(key: "pair.error.network") }
        } catch {
            pairing = .failed(key: "pair.error.network")
        }
    }

    func dismissPairingError() {
        if case .failed = pairing { pairing = .idle }
    }

    /// Forgets this PC. The PC keeps listing the phone until it is removed there.
    func forget() {
        stop()
        PairedStore.forget()
        paired = nil
        dashboard = Dashboard()
        link = .offline
    }

    // MARK: The connection

    func start() {
        guard loop == nil, let paired, link != .removed else { return }
        loop = Task { [weak self] in
            var attempt = 0
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    try await self.session(with: paired)
                    attempt = 0
                } catch ClientError.refused(.authFailed, _) {
                    self.link = .removed
                    self.loop = nil
                    return
                } catch {
                    if Task.isCancelled { return }
                    self.link = .offline
                }
                try? await Task.sleep(for: .seconds(Backoff.delay(attempt: attempt)))
                attempt += 1
            }
        }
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
                dashboard = Dashboard()
                link = .online
                online = true
                let keepAlive = Task {
                    // The PC ends a connection that stays silent for 5 minutes.
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(60))
                        _ = try? await client.send(.ping)
                    }
                }
                defer { keepAlive.cancel() }
                while true {
                    dashboard.apply(try await client.receive().body)
                }
            } catch {
                transport.close()
                // A refusal or a connection that was up is not fixed by another address.
                if online { throw error }
                if case ClientError.refused = error { throw error }
                lastError = error
            }
        }
        throw lastError
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"
    }
}
