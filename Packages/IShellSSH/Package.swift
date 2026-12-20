// swift-tools-version:5.9
import PackageDescription

// The SSH client behind iShell's servers: connect, check the host key, log in,
// run commands, open a terminal. No screen and no Apple-only hardware, so
// `swift test` runs it on a Mac or on Linux, against a real sshd when one is
// named (see Tests/.../LiveTests.swift). Phase B of the servers plan; what the
// library can and cannot do is in docs/ssh-spike.md.
let package = Package(
    name: "IShellSSH",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "IShellSSH", targets: ["IShellSSH"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio-ssh.git", from: "0.8.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.65.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0"),
    ],
    targets: [
        .target(
            name: "IShellSSH",
            dependencies: [
                .product(name: "NIOSSH", package: "swift-nio-ssh"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "Crypto", package: "swift-crypto"),
            ]
        ),
        .testTarget(
            name: "IShellSSHTests",
            dependencies: ["IShellSSH"]
        ),
    ]
)
