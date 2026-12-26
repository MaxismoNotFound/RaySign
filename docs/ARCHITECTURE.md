# Architecture

RaySign has two parts. `RaySignKit` is a Swift package with all the logic and no interface. `App` is the SwiftUI app on top of it. The package also builds for macOS, so its tests run quickly without a simulator.

## Components

| Component | Where |
|---|---|
| Entry point, navigation | `App/RaySignApp.swift`, `App/RootView.swift`, `App/AppModel.swift` |
| Design system | `App/Design` |
| Screens | `App/Home`, `App/Sign`, `App/Sources`, `App/Updates`, `App/Library`, `App/Settings` |
| IPA parser | `RaySignKit/…/Archive`, `MachO` |
| Signing engine and verifier | `RaySignKit/…/Signing` |
| Certificates, profiles | `RaySignKit/…/Certificates`, `Provisioning` |
| Sources, networking | `RaySignKit/…/Sources` |
| Update detection | `RaySignKit/…/Updates` |
| Installing signed apps | `RaySignKit/…/Install`, `App/Install` |
| Library, persistence, Keychain | `RaySignKit/…/Library`, `Persistence`, `Security` |
| Signing core in C and C++ | `RaySignKit/Sources/CSigner`, `CMinizip` |

`AppModel` creates the managers and passes them to the views through the SwiftUI environment. Managers are `@Observable` and run on the main actor. Slow work runs elsewhere: `SigningEngine` is an actor, and imports and parsing are asynchronous.

## How an app is signed

1. **Check.** The archive's directory is validated before anything is written. Certificate, profile, app and options are checked for conflicts.
2. **Extract** `Payload/` into a temporary folder.
3. **Modify.** Apply the options and remove the old signatures.
4. **Sign** from the inside out, because each signature covers the files below it. Each app and extension gets the best matching profile and its own entitlements.
5. **Verify** with `SignatureVerifier`, which shares no hashing or parsing code with the signing core.
6. **Package**, then read the new archive back and check every checksum.
7. **Publish.** Move the file to its final place. This step can't overwrite an existing file.

If any step fails or is cancelled, the temporary folder is deleted and no output exists.

## Decisions

**Two short project files.** `Package.swift` and `xtool.yml` let xtool build the app on Windows. `project.yml` lets XcodeGen create the Xcode project that the tests and signed builds need. Both share `App/Info.plist`. xtool can't compile asset catalogs, so the accent color is defined in code.

**JSON files instead of a database.** The library holds at most a few thousand small records. Each file has a version number and is written atomically. A file that can't be read is renamed and reported, never overwritten.

**P12 files in the Keychain.** The certificate file and its password form one Keychain item, readable only while the device is unlocked and never synced or backed up. The key is decrypted in memory for each signing and is never written to disk.

**Sources are untrusted.** Only secure addresses are accepted, also after redirects. Sizes are limited, text is cleaned, and broken entries are reported. A downloaded app must have the bundle identifier that the source listed. A link can suggest a source, but the user has to add it.

**Archives and binaries are untrusted.** `ZipReader` rejects paths that leave the folder, symbolic links, duplicates, encryption and archive bombs. `MachOFile` checks every offset before the C++ core reads the file. Tests feed both with damaged files.

**Each device has its own install certificate.** RaySign creates a small authority and one certificate for `localhost`, then destroys the authority's key. Trusting it can't affect any other address, and no shared key ships in the app. The server accepts connections only from the device itself, under a random path.

**Networking is separate from signing.** Code in `Sources` never touches a certificate, and code in `Signing` never uses the network. The one exception to local processing is the revocation check, which runs only on request.

**An unreadable version isn't a guess.** Versions that can't be compared are listed separately instead of being shown as updates.

## Tests

- `RaySignKit/Tests` covers archives, certificates, profiles, signing, verification, sources, versions, updates and storage. `Scripts/linux-tests` runs most of them on Windows through WSL.
- Apple's `codesign` checks signed test apps as a second opinion.
- `AppTests` checks the Keychain inside the real app.
- `AppUITests` signs an app through the interface and takes screenshots of every tab.

`Scripts/make-fixtures.sh` creates new test certificates, profiles and apps for each run, so no key is stored in the repository. Sample data exists only in the `Debug-UITest` build.
