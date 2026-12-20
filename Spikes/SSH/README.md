# SSH spike (Phase A)

A command-line client on swift-nio-ssh, used to test the library against a real `sshd`.
It is not part of the app and is not built by CI. Linux or macOS, Swift 6.

    swift build
    .build/debug/SSHSpike keygen ed25519|p256 <prefix>
    .build/debug/SSHSpike <host> <port> <user> password|ed25519|p256 <secret-or-keyfile> [pin SHA256:...] exec <cmd>|shell

Results and the decision: `docs/ssh-spike.md`. Threat model: `docs/ssh-threat-model.md`.
