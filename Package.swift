// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "IShell",
    platforms: [.iOS(.v17), .macOS(.v14)],
    targets: [
        .executableTarget(name: "IShell", path: "IShell")
    ]
)
