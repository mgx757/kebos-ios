# Releasing iShell

What the repository already does, and what only the owner of the Apple account can do.

## In the repository

- Bundle id `com.mgx757.IShell`, team `BM492RWXB9`, iPhone only, iOS 17.
- App icon: 1024 px, no alpha channel.
- `IShell/PrivacyInfo.xcprivacy`: no tracking, no data collected, and one required-reason API (UserDefaults, reason CA92.1). Check it again whenever the app starts to use file dates, disk space, boot time or another required-reason API. The packages we link bring their own manifests where they need one; this was not checked for SwiftTerm.
- `.github/workflows/testflight.yml` builds, signs and uploads with an App Store Connect API key. It needs the secrets `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8` (the whole `.p8` text). **Never commit the key.**
- Xcode Cloud builds `main` with the pins in `ci_scripts/Package.resolved`.

## Only the account holder can do

1. Create the API key (App Store Connect, Users and Access, Integrations) and add the three secrets to the GitHub repository.
2. Create the app record: name, primary language, bundle id, SKU.
3. A privacy policy URL, and the "App Privacy" answers (the manifest above says: nothing collected).
4. Screenshots for the sizes App Store Connect asks for, and the description in English and Arabic.
5. **Export compliance.** `INFOPLIST_KEY_ITSAppUsesNonExemptEncryption` is `NO` today. iShell is an SSH client that ships its own implementation of standard algorithms (swift-nio-ssh with swift-crypto), not only the encryption Apple's system provides. Apple's guidance says `NO` fits only when all encryption is provided by the OS or is otherwise exempt, so this answer has to be checked before the first upload, and it is a legal question. Do not change the value, or leave it, by guess.
6. Review notes: say that it connects to the reviewer's own computer and servers, and give a way to try it (for example a test server they can reach), since the app does nothing without a paired PC or an SSH server.

## Before each upload

`python3 scripts/check-strings.py`, `swift test --package-path Packages/IShellCore`, CI green on the branch, and a patch bump of `MARKETING_VERSION` in `project.yml`.
