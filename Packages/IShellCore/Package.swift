// swift-tools-version:5.9
import PackageDescription

// The protocol between OLUZA Shell (the PC) and iShell, version 1. It knows
// nothing of the screen or of Apple's secure hardware, so `swift test` runs it
// on a Mac or on Linux. The specification and the golden vectors live in
// kebos-shell, docs/protocol; the vectors are copied to Tests/.../Vectors.
let package = Package(
    name: "IShellCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "IShellCore", targets: ["IShellCore"]),
    ],
    dependencies: [
        // CryptoKit does not exist on Linux; the same API comes from here.
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0"),
    ],
    targets: [
        .target(
            name: "IShellCore",
            dependencies: [
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
            ]
        ),
        .testTarget(
            name: "IShellCoreTests",
            dependencies: ["IShellCore"],
            resources: [.copy("Vectors")]
        ),
    ]
)
