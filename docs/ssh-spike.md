# SSH spike: results

Library: swift-nio-ssh 0.12.0 (Apple), Swift 6.0.3 on Linux, against OpenSSH 9.6 `sshd`
(three local daemons: normal, RSA host key only, ChaCha20 cipher only). Source: `Spikes/SSH`.

## What worked
| Case | Result |
|---|---|
| Password login, `exec` | exit status and stdout/stderr come back separately |
| Ed25519 and ECDSA P-256 key login | works |
| Host key pin (SHA256 of the key blob) matches / differs | runs / refused before login |
| Interactive shell with pty | prompt, `stty size` = 24 80, window-change to 50x20 applied, UTF-8 (`çé😀 عربي`) intact |
| 20 MB of output | 0.9 s |
| Server killed mid-command | clear error `tcpShutdown` |
| Nothing listening | `Connection refused` |
| Wrong password | refused (see the first finding) |

## What the library cannot do
- **No RSA** keys or RSA host keys. A server with only an RSA host key fails with a bare "End of file".
- **Ciphers: only `aes256-gcm@openssh.com` and `aes128-gcm@openssh.com`.** A server that offers only ChaCha20 fails the same way.
- Host key algorithms: ed25519 and ecdsa-sha2-nistp256/384/521 only.
- No SFTP, no OpenSSH private-key file parsing, no encrypted keys. Citadel (built on NIO SSH) covers some of this; not evaluated.

## Findings the app must handle
1. **A login the server refuses does not end by itself.** If the auth delegate just returns `nil` the connection hangs until the server's timeout. Fail the promise on the second ask (the spike does) and report "login refused".
2. **Errors arrive as "End of file".** The reason has to come from our own delegates: host key changed (our check), login refused (our flag), no host key seen = no common algorithm (say so, and name the server).
3. Close the parent channel from an error handler, or failures never reach the caller.
4. Keep the client alive on the event loop only while connected; the library needs no run loop of its own.

## Secure Enclave
swift-nio-ssh has `NIOSSHPrivateKey(secureEnclaveP256Key:)` on Apple platforms, so a hardware key that asks for Face ID is supported natively. Cannot be tested here; first real test is on an iPhone.

## Decision
swift-nio-ssh is enough for Phase B (connect, host key pinning, ed25519/P-256/Secure Enclave keys, terminal, running commands for monitoring). It is not enough for servers that only offer RSA or ChaCha20 (rare today; show a clear message). Files (SFTP) and importing existing OpenSSH keys need either Citadel or our own code: decide in the phase that needs them.

Not tested: keepalive timing, port forwarding, many channels at once, behaviour when iOS suspends the app, Citadel.
