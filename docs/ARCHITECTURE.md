# Architecture

RaySign has two parts. `RaySignKit` is a Swift package with all the logic and no interface. `App` is the SwiftUI app on top of it.

## Components

| Component | Where |
|---|---|
| Entry point, navigation | `App/RaySignApp.swift`, `App/RootView.swift`, `App/AppModel.swift` |
| Design system | `App/Design` |
| Screens | `App/Home`, `App/Library`, `App/Updates`, `App/Search`, `App/Settings` are the tabs. `App/Sign` opens as a sheet, `App/Sources` from Settings |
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
3. **Modify.** Apply the options, remove the old signatures and add the chosen dylibs. With **Modify only**, steps 4 and 5 are left out.
4. **Sign** from the inside out, because each signature covers the files below it. Each app and extension gets the best matching profile and its own entitlements. Extensions that no profile covers share the one of the app.
5. **Verify** with `SignatureVerifier`, which shares no hashing or parsing code with the signing core.
6. **Package**, then read the new archive back and check every checksum.
7. **Publish.** Move the file to its final place. This step can't overwrite an existing file.

If any step fails or is cancelled, the temporary folder is deleted and no output exists.

## Decisions

**Two short project files.** `Package.swift` and `xtool.yml` let xtool build the app on Windows. `project.yml` lets XcodeGen create an Xcode project on a Mac. Both share `App/Info.plist`. xtool can't compile asset catalogs, so the accent colors are defined in code, in `Theme.swift`, and the dark app icon is a separate file that the user can choose in the settings.

**JSON files instead of a database.** The library holds at most a few thousand small records. Each file has a version number and is written atomically. A file that can't be read is renamed and reported, never overwritten.

**P12 files in the Keychain.** The certificate file and its password form one Keychain item, readable only while the device is unlocked and never synced or backed up. The key is decrypted in memory for each signing and is never written to disk.

**Certificates and profiles are paired by content.** A profile lists the certificates it includes, so the Certificates page groups them by that list, and no link between the two is stored. Profiles that match no imported certificate are listed separately.

**Sources are untrusted.** Only secure addresses are accepted, also after redirects. Texts are cleaned and shortened, and broken entries are reported. A source may have any size. A downloaded app must have the bundle identifier that the source listed. A link can suggest a source, but the user has to add it.

**Archives and binaries are untrusted.** `ZipReader` rejects paths that leave the folder, symbolic links, duplicates, encryption and archive bombs. `MachOFile` checks every offset before the C++ core reads the file. Tests feed both with damaged files.

**A public service writes the install manifest.** iOS refuses a manifest from the device itself, whatever its certificate, so no certificate made on the device can work. `api.palera.in` writes it from the app's name, identifier and version. The app itself comes from a small server in RaySign that accepts connections only from the device, under a random path. It uses plain sockets, so the Linux tests run the same server as the device. `InstallSession` belongs to the app and not to a screen, because iOS goes on downloading after the user has left. RaySign opens the installer itself, which seems to need the exception for `127.0.0.1` in Info.plist. See [Installing signed apps](INSTALLING.md).

**Apps keep their bundle identifier where possible.** Under a profile for one other identifier, only the signature claims the profile's, as in Feather, because apps may check their own: a crash report showed Hevy closing in the license check of its photo editor after RaySign had renamed it. Under a group such as `com.example.*`, `ProvisioningProfile.permittedIdentifier` gives one that the group covers. It contains the whole original, so two apps never get the same one. The compatibility check announces both cases. An identifier the user entered is never replaced. `SigningOptions.identifier` adds PPQ Protection for free accounts (`ProvisioningProfile.isPaid` tells them apart by how long the profile lasts), for which a profile for one identifier does rename the app, and is the one place that decides, for signing, the check and the options page.

**Extensions may share the app's profile.** Their own identifier then differs from the one in their signature. Zsign and Feather always sign this way, and [Feather issue 782](https://github.com/claration/feather/issues/782) shows iOS 18 installing such an app. RaySign does it only when no profile covers the extension, and says so before signing.

**Large sources stay off the main actor.** A source can list tens of thousands of apps. Saved catalogs are read after the app has started, and searches run in the background. `discover` checks only as many versions as it needs. `Pictures` decodes each picture at the size it shows and keeps it in memory, because `AsyncImage` does neither. A picture on disk shows without waiting for its server, and is checked in the background for the next time.

**Dylibs are added by RaySign's own code.** Zsign can do it too, but writes without checking the space when it can't tell how much there is. `MachOFile.addLibrary` checks it first. The options choose the folder and whether the app finds the dylib through `@executable_path` or `@rpath`; for the second, RaySign adds the search path if it's missing.

**ElleKit stands in for CydiaSubstrate.** The original Substrate is closed source and doesn't run on current iOS versions. If an added dylib loads Substrate, libhooker or ElleKit, from whatever path, RaySign points it to `CydiaSubstrate.framework` next to it and adds that framework, which is ElleKit under Substrate's name. Hooks of Objective-C methods use Apple's runtime and need no jailbreak. Hooks of C functions change code in memory, which iOS normally blocks. Tweaks that the app already contained are left as they are. An option turns this off.

**Liquid Glass depends on the SDK version in the app's file.** iOS 26 gives the new design to apps built with its SDK. The option raises that number in the main binary, so an app that wasn't made for it may look wrong or close.

**Every app starts with the user's defaults.** `Preference.signingDefaults` holds the options from the settings. An app that was signed before keeps the ones used last. Missing values in saved options get their default, so older libraries stay readable.

**Networking is separate from signing.** Code in `Sources` never touches a certificate, and code in `Signing` never uses the network. Three features send something about the user's files. The revocation check and installing do so only on request. `AppStoreLookup` sends Apple the bundle identifier of each app on the Home screen or whose page is open.

**App Store banners come from the product page.** Apple's lookup service returns details and screenshots, but no banner. `AppStoreLookup` reads its address from the public web page, which Apple can change at any time. Many apps have none; the cards then show a screenshot or the icon. Results stay in memory until RaySign closes.

**RaySign finds its own updates in its own source.** `SelfUpdater` reads `altsource.json` from the repository, the same file that other signers add, so there is one list of versions. It compares it with the running app and not with the library, and looks for the published identifier, because whatever signed RaySign may have changed it. When an update is signed, `SigningSession` suggests the identifier of the running app: iOS would otherwise install a second RaySign without the user's data.

**Updates wait for the preferred source.** Several sources can list one app under the same identifier, often with different modifications. When the user prefers one of them, `UpdateFinder` ignores the others, even if they have a newer version, so an update never replaces one modification with another. The others count again when the source is removed or drops the app, but not while its catalog hasn't loaded. The choice is stored in `SourceRecord`, so it goes when the source is removed. The menu for it, and for the source and version to download, is on every page of an app, and updates open the same page as search results. Search and Home show each app once, through `onePerApp`: from the preferred source, or else the newest version that can be downloaded.

**An update goes the way of Resign.** The Update button downloads the version, then signs it with the configuration of the app's last successful signing. If the signing screen is in use, or the user cancels, the library already holds the new version, so it's no longer an update; `UpdateReport.downloaded` keeps it on the Updates page until it is signed.

**An unreadable version isn't a guess.** Versions that can't be compared are listed separately instead of being shown as updates.
