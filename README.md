# i-shell

A SwiftUI app — currently a "Hello, World" starter.

Open `Package.swift` in Xcode 15+ and run.

## Protocol package

`Packages/IShellCore` is the protocol between OLUZA Shell and this app: frames,
messages, signed bytes and the pairing code. It passes the golden vectors of
`docs/protocol/vectors` in kebos-shell; the copies in
`Packages/IShellCore/Tests/IShellCoreTests/Vectors` must be updated whenever
those change.

```bash
swift test --package-path Packages/IShellCore
```
