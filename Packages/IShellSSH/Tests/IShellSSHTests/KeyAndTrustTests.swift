import Crypto
import Foundation
import NIOSSH
import XCTest
@testable import IShellSSH

/// Test keys are made by `ssh-keygen` when the tests run, never kept in the repository.
private func keygen(_ type: String, bits: Int? = nil, passphrase: String = "") throws -> (private: String, publicLine: String, fingerprint: String) {
    guard FileManager.default.isExecutableFile(atPath: "/usr/bin/ssh-keygen") else { throw XCTSkip("no ssh-keygen") }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let path = directory.appendingPathComponent("k").path
    func run(_ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }
    _ = try run(["-q", "-t", type] + (bits.map { ["-b", "\($0)"] } ?? []) + ["-N", passphrase, "-C", "t", "-f", path])
    let line = try String(contentsOfFile: path + ".pub", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    let fingerprint = try run(["-l", "-f", path + ".pub"]).split(separator: " ")[1]
    return (try String(contentsOfFile: path, encoding: .utf8), line, String(fingerprint))
}

final class KeyTests: XCTestCase {
    func testAnEd25519KeyFromSshKeygenGivesTheSamePublicKey() throws {
        let made = try keygen("ed25519")
        let key = try SSHKeys.parse(openSSH: made.private)
        XCTAssertEqual(SSHKeys.publicLine(key), made.publicLine.split(separator: " ").prefix(2).joined(separator: " "))
        XCTAssertEqual(Fingerprint.of(key.publicKey), made.fingerprint)
    }

    func testAnEcdsaP256KeyFromSshKeygenGivesTheSamePublicKey() throws {
        let made = try keygen("ecdsa", bits: 256)
        let key = try SSHKeys.parse(openSSH: made.private)
        XCTAssertEqual(Fingerprint.of(key.publicKey), made.fingerprint)
        XCTAssertEqual(Fingerprint.algorithm(of: key.publicKey), "ecdsa-sha2-nistp256")
    }

    func testAnImportedKeyKeepsItsSecretBytes() throws {
        let ed = try SSHKeys.importOpenSSH(try keygen("ed25519").private)
        XCTAssertEqual(ed.kind, .ed25519)
        XCTAssertEqual(ed.secret.count, 32)
        XCTAssertEqual(SSHKeys.publicLine(try SSHKeys.ed25519(seed: ed.secret)), ed.publicLine())
        let p256 = try SSHKeys.importOpenSSH(try keygen("ecdsa", bits: 256).private)
        XCTAssertEqual(p256.kind, .p256)
        XCTAssertEqual(p256.secret.count, 32)
        let again = try SSHCredential.p256(raw: p256.secret)
        XCTAssertEqual(again.publicLine(), p256.publicLine())
    }

    func testAKeyWithAPassphraseIsRefusedWithAReason() throws {
        let made = try keygen("ed25519", passphrase: "secret")
        XCTAssertThrowsError(try SSHKeys.parse(openSSH: made.private)) { XCTAssertEqual($0 as? KeyError, .encrypted) }
    }

    func testRsaAndP384AreNamedAsUnsupported() throws {
        let rsa = try keygen("rsa", bits: 2048)
        XCTAssertThrowsError(try SSHKeys.parse(openSSH: rsa.private)) { XCTAssertEqual($0 as? KeyError, .unsupported("ssh-rsa")) }
        let p384 = try keygen("ecdsa", bits: 384)
        XCTAssertThrowsError(try SSHKeys.parse(openSSH: p384.private)) { XCTAssertEqual($0 as? KeyError, .unsupported("ecdsa-sha2-nistp384")) }
    }

    func testTextThatIsNotAKeyIsRefused() {
        XCTAssertThrowsError(try SSHKeys.parse(openSSH: "hello")) { XCTAssertEqual($0 as? KeyError, .notAnOpenSSHKey) }
        XCTAssertThrowsError(try SSHKeys.parse(openSSH: "-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n-----END OPENSSH PRIVATE KEY-----")) {
            XCTAssertNotNil($0 as? KeyError)
        }
    }

    func testAGeneratedKeyComesBackFromItsSeed() throws {
        let made = SSHKeys.generateEd25519(comment: "phone")
        XCTAssertTrue(made.publicLine.hasPrefix("ssh-ed25519 "))
        XCTAssertTrue(made.publicLine.hasSuffix(" phone"))
        let again = try SSHKeys.ed25519(seed: made.seed)
        XCTAssertEqual(SSHKeys.publicLine(again, comment: "phone"), made.publicLine)
    }
}

final class TrustTests: XCTestCase {
    func testANewServerIsAskedAbout() {
        XCTAssertEqual(HostTrust(pinned: nil).verdict(for: "SHA256:a"), .firstUse)
    }

    func testTheSameKeyIsTrustedAndADifferentOneIsAHardStop() {
        let trust = HostTrust(pinned: "SHA256:a")
        XCTAssertEqual(trust.verdict(for: "SHA256:a"), .trusted)
        XCTAssertEqual(trust.verdict(for: "SHA256:b"), .changed(expected: "SHA256:a"))
    }

    func testTheFingerprintIsTheOnesSshKeygenPrints() {
        // The SHA-256 of "abc" is a well-known value, base64 without padding.
        XCTAssertEqual(Fingerprint.of(blob: Data("abc".utf8)), "SHA256:ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0")
    }
}

final class QuickCommandTests: XCTestCase {
    func testAPlainCommandIsValidAndTypedWithReturn() {
        let command = QuickCommand(name: "Disk", command: "  df -h \n")
        XCTAssertTrue(command.isValid)
        XCTAssertEqual(String(decoding: command.terminalBytes, as: UTF8.self), "df -h\r")
    }

    func testWithoutReturnTheCommandWaitsForThePerson() {
        let command = QuickCommand(name: "Edit", command: "vim ", pressReturn: false)
        XCTAssertEqual(String(decoding: command.terminalBytes, as: UTF8.self), "vim")
    }

    func testSeveralLinesAreTypedOneByOne() {
        let command = QuickCommand(name: "Two", command: "cd /var/log\r\nls\n\ntail syslog")
        XCTAssertEqual(String(decoding: command.terminalBytes, as: UTF8.self), "cd /var/log\rls\r\rtail syslog\r")
    }

    func testControlCharactersAreRefused() {
        XCTAssertFalse(QuickCommand(name: "x", command: "ls\u{1B}[2J").isValid)
        XCTAssertFalse(QuickCommand(name: "x", command: "ls\u{7F}").isValid)
        XCTAssertFalse(QuickCommand(name: "x", command: "a\u{0}b").isValid)
        XCTAssertTrue(QuickCommand(name: "x", command: "echo\ta").isValid)
    }

    func testAnEmptyNameOrCommandIsRefused() {
        XCTAssertFalse(QuickCommand(name: "  ", command: "ls").isValid)
        XCTAssertFalse(QuickCommand(name: "x", command: " \n ").isValid)
    }

    func testACommandForOneServerDoesNotShowOnAnother() {
        let one = UUID(), other = UUID()
        XCTAssertTrue(QuickCommand(name: "a", command: "ls", serverId: one).applies(to: one))
        XCTAssertFalse(QuickCommand(name: "a", command: "ls", serverId: one).applies(to: other))
        XCTAssertTrue(QuickCommand(name: "a", command: "ls").applies(to: other))
    }

    func testTheStartersAreAllValidAndReadOnly() {
        for starter in QuickCommand.starters {
            XCTAssertTrue(QuickCommand(name: starter.name, command: starter.command).isValid, starter.name)
            XCTAssertFalse(starter.command.contains(">"), starter.name)
            XCTAssertFalse(starter.command.contains("sudo"), starter.name)
        }
    }

    func testItSurvivesTheFile() throws {
        let command = QuickCommand(name: "a", command: "ls", serverId: UUID(), pressReturn: false)
        let back = try JSONDecoder().decode(QuickCommand.self, from: JSONEncoder().encode(command))
        XCTAssertEqual(back, command)
    }
}
