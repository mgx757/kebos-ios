# Servers over SSH: threat model

Status: design, written before any app code (Phase A). The phone is a full SSH client here; unlike the PC link it has no guest tiers, so the controls below are the only brakes.

## What is at stake
Private keys (and sometimes passwords) of the user's servers live on the phone. A server session can run anything the account can.

## Rules
1. **Keys.**
   - Preferred: a P-256 key made inside the Secure Enclave, `.biometryCurrentSet`; it never leaves the chip and every login asks Face ID. The public key is shown to install on the server.
   - Imported Ed25519 key: stored in the Keychain, this device only (`ThisDeviceOnly`), no iCloud, protected by biometrics.
   - Passwords: allowed, flagged "not recommended", Keychain only, never in logs or exports.
2. **Host keys.** First connection shows the SHA256 fingerprint for the user to confirm and stores it (trust on first use). A different key later is a hard stop with a clear warning; no "continue anyway" in one tap. Pinned per server, per algorithm.
3. **Per-server control level**, set on the phone, default 1:
   1. monitor only (read-only commands from a fixed list);
   2. services (start, stop, restart for systemd and Docker);
   3. full (sudo, files, firewall).
   Raising the level needs Face ID. Each action at level 2 or 3 needs a fresh Face ID, and a destructive one names the server and the action in the confirmation.
4. **Monitoring commands are fixed**, not built from user text, and never use `sudo`. Anything with variable input is quoted by a single function with tests.
5. **No sudo password stored** by default. If the user chooses to, it is a separate Keychain item with its own Face ID.
6. **Nothing secret in logs, history or exports.** Typed command history is off by default; the activity log keeps server, action and time, never arguments that may hold secrets. Diagnostics reports strip hosts to the user's chosen alias.
7. **Screen and clipboard.** The app switcher snapshot is blanked; pasteboard use is explicit; optional app lock.
8. **Lost phone.** Hardware keys die with the device; the doc tells the user to remove the public key from servers. An "authorized keys" note shows which key was installed where.
9. **Unreachable or hostile servers.** Connect timeout, a size cap on every command's output, an idle timeout, no agent forwarding, no port forwarding from the server side.
10. **Unsupported servers** (RSA-only, ChaCha-only) get a plain message, never a silent failure.
11. **Persistence.** iOS suspends the app, so long sessions run inside `tmux` on the server when present; the app says when it is not.

## Decided while building phase B
- **A terminal is the whole account.** The control levels govern what the app does by itself (services, Docker, files in later phases); they cannot limit what the person types in a shell. So a terminal needs the same Face ID as a login, and the server page says so.
- **Where secrets live.** The Secure Enclave key's blob and a simulator key sit in the Keychain without Face ID of their own (the blob works only inside this chip, a simulator key is a test aid); an imported key and a password sit behind `.biometryCurrentSet`, `ThisDeviceOnly`. The list of servers (`server-list.json`, complete file protection) holds names, addresses, the public key line and the pinned host key, nothing secret.
- **Host key change** has no one-tap way on. The server page shows both keys and a separate "forget the saved key" with a confirmation.
- **Not done yet:** control levels are stored (`level`, default 1) but nothing enforces them until phase D; keepalive and idle timeout; tmux.

## Tests to write with the code (names to keep stable)
`a_changed_host_key_is_a_hard_stop`, `a_refused_login_is_reported_not_retried`, `monitoring_commands_never_use_sudo`, `user_text_is_quoted_in_every_command`, `level_one_cannot_run_a_service_action`, `an_action_needs_a_fresh_face_id`, `secrets_never_reach_the_activity_log`.

## Not covered yet
App Store export-compliance answer for an SSH client; Citadel or SFTP review; what iOS does to a connection in the background.

## Phase D: what the app may change, and how

- **Two levels per server**: *watch* (default) and *services*. Raising the level asks for Face ID; lowering does not. The level is checked twice: by the screen and again inside `SSHClient.perform`, which runs nothing below the level the action needs.
- **Only three fixed verbs** (start, stop, restart) on a service or a container, each one command built by the library from a validated name. Names are checked before they get near a shell and are always single-quoted; a name that does not pass runs nothing.
- **Every action asks for Face ID** (device passcode as the fallback, so a phone with a broken Face ID is still usable) and, for stop and restart, a confirmation naming the target and the server.
- **sudo**: for any user but root the command is `sudo -n`, which fails instead of asking. The app never types, stores or asks for a sudo password. A server that wants one says so, and the screen explains the two ways out.
- **The activity log** (`activity-log.json`, complete file protection) keeps server, target, verb, time and whether it worked. Never output, never anything typed, so nothing in it can be a secret.
- **The terminal is still the whole account.** Levels only govern what the app does for the person; they are not a sandbox.

## Phase E: quick commands

- **Saved on this phone only** (`quick-commands.json`, complete file protection), as the person typed them. The editor says not to put a password or token in one, and we do not try to guess: a command is text the person chose to keep.
- **Typed into a terminal**: it is the same as typing, so it needs nothing extra (a terminal is already the whole account). A command with control characters (Escape, Backspace, NUL ...) cannot be saved, so a saved command cannot rewrite the screen or edit the line before it runs. Without "press Return" it is typed and waits.
- **Run and show the result**: asks for Face ID every time and shows the exact command first. It runs through the same login, with the output capped at 64 KB.
- **The activity list** keeps only the command's name, server, time and result: never its text or output.
- Deleting a server deletes the commands that were only for it.

## Phase F: the app's own basics

- **App lock** (off by default): when the app returns from the background it asks for Face ID (passcode as fallback), and while it is not in front a plain cover hides the screen, so the app switcher keeps no picture of a server. Turning it on first proves Face ID or the passcode works, so nobody locks themselves out. It guards the app, not the data: keys and passwords are already behind their own Face ID.
- **Activity tab**: the log of what this phone did (server, name, time, result), with a clear button. No commands, no output.
- **Connection test** (per server): reaches the server, checks its key against the saved one, logs in and times three trivial commands. A hard stop on a changed key still applies. The copyable report has the address and each step's result; no key, password or command output.

## Phone opens a terminal on the PC

This is the PC link, not SSH: the rules are in kebos-shell `docs/security/threat-model.md` §3d and `docs/protocol/v1.md`. On the phone: the "+" button needs the PC's `terminalCreate` tier (off by default, per phone). Each press is one signed `session.create` (Face ID with a Secure Enclave key); the phone chooses nothing — the PC opens its default shell as the user, never an administrator one and never an SSH one. The phone can close only the terminals it opened. Typing into the new terminal is a separate signed window (a second Face ID), as for any other terminal.
