# iShell — instructions for AI agents and developers

Read this before you change anything in this repository.

## What this is

- SwiftUI app, iPhone only, iOS 17+. Bundle ID `com.mgx757.IShell`, team `BM492RWXB9`.
- `IShell/` — the app (screens, connection, pairing, security, resources).
- `Packages/IShellCore/` — local Swift package with the protocol logic. No UI, no Apple-only hardware APIs; it must keep building on Linux.
- `Packages/IShellSSH/` — local Swift package with the SSH client for servers (swift-nio-ssh). Same rule: no UI, builds on Linux; its live tests run against a throwaway sshd (`scripts/test-sshd.sh`).
- `project.yml` — **the source of truth for the Xcode project** (XcodeGen).
- `ci_scripts/ci_post_clone.sh` — Xcode Cloud runs it after cloning to regenerate the project.

## Setup after cloning or pulling

```bash
brew install xcodegen
xcodegen generate
open IShell.xcodeproj
```

Run `xcodegen generate` again after every pull.

## Package pins (Xcode Cloud)

Xcode Cloud will not resolve packages by itself. `ci_scripts/Package.resolved` holds the pins of every package the app uses, and `ci_post_clone.sh` copies it into the generated project. When a package is added, removed or changes version (in `project.yml` or `Packages/IShellCore/Package.swift`), update that file, or the cloud build fails with "an out-of-date resolved file was detected". `Packages/IShellCore/Package.resolved` and `Packages/IShellSSH/Package.resolved` are not tracked: `swift test` rewrites them with each library's pins alone.

## Rules for every change

1. **Never edit `IShell.xcodeproj` by hand or through Xcode's settings UI.** It is overwritten on the next generate. Targets, build settings, Info.plist keys, permissions, packages, team and version all go in `project.yml`.
2. **After adding, moving, renaming or deleting a file, or editing `project.yml`, run `xcodegen generate`** and commit the regenerated `IShell.xcodeproj` together with the change. Otherwise the build fails with `Build input files cannot be found`.
3. **Bump the version on every update you push.** Increase the patch number of `MARKETING_VERSION` in `project.yml` (1.1.6 -> 1.1.7 -> 1.1.8 ...), then run `xcodegen generate`. Read the current value first, and check other open branches so two branches do not take the same number. Do not manage the build number: CI sets it.
4. **User-facing strings are bilingual.** Add every key to both `IShell/Resources/en.lproj/Localizable.strings` and `IShell/Resources/ar.lproj/Localizable.strings`, and keep the UI working right-to-left.
5. **Keep iOS-only settings** (`supportedDestinations: [iOS]`, `TARGETED_DEVICE_FAMILY: "1"`) unless the owner asks otherwise.
6. **Keep the app icon** in `IShell/Assets.xcassets/AppIcon.appiconset`; App Store Connect needs it.
7. **Never commit secrets** (`.p8` keys, certificates, provisioning profiles, tokens).

## Verify before pushing

```bash
xcodegen generate
swift test --package-path Packages/IShellCore
python3 scripts/check-strings.py
xcodebuild build -project IShell.xcodeproj -scheme IShell -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
```

All four must pass. If you could not run one, say so.

Protocol changes: the vectors in `Packages/IShellCore/Tests/IShellCoreTests/Vectors` are copies from kebos-shell `docs/protocol/vectors` and must be updated with them. Do not edit them to make a test pass.

## Git

- Work on a new branch and open a pull request into `main`. Merge or push to `main` only when the person you work for asks.
- Never force-push shared branches.

## Release to TestFlight

- **Xcode Cloud** (workflow `Default`): builds automatically on changes to `main`; any other branch is started by hand with Start Build. It needs only the `Archive - iOS` action plus the `TestFlight Internal Testing` post-action. Do not add a macOS action.
- **GitHub Actions** (`.github/workflows/testflight.yml`): alternative path, run by hand or by a `testflight-*` tag. Needs the `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8` repository secrets.
- `.github/workflows/ci.yml` only tests and builds; it does not upload to TestFlight.
