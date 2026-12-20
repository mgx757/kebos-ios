// swift-tools-version:5.9
import PackageDescription

// A throwaway experiment for phase A of the servers plan: can an SSH client for
// the phone be built on Apple's swift-nio-ssh? It is not part of the app and
// not built by CI. See docs/ssh-spike.md for what it found.
let package = Package(
    name: "SSHSpike",
    platforms: [.macOS(.v14), .iOS(.v17)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio-ssh.git", from: "0.8.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.65.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0"),
    ],
    targets: [
        .executableTarget(
            name: "SSHSpike",
            dependencies: [
                .product(name: "NIOSSH", package: "swift-nio-ssh"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "Crypto", package: "swift-crypto"),
            ]
        ),
    ]
)
