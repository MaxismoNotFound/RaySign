# RaySign

RaySign is a native iOS app that signs IPA files on the device with your own certificate, browses AltStore sources, and shows which apps in your library have newer versions.

It is written in Swift and SwiftUI for iOS 17 and later, and uses Liquid Glass on iOS 26. The whole project is maintained from Windows: [xtool](https://xtool.sh) builds it on your PC, and GitHub Actions can test it on a Mac in the cloud when you start it by hand.

## What it does

- **Signs IPAs** with a `.p12` certificate and a `.mobileprovision` profile, including frameworks, loose libraries, app extensions and watch apps. A result is saved only after every signature in it was verified, and the original IPA is never changed.
- **Adds dylibs** that you import to an app while signing it. Tweaks made for CydiaSubstrate get [ElleKit](https://github.com/tealbathingsuit/ellekit), which replaces it. Without a jailbreak, tweaks that patch C functions may not work.
- **Changes apps while signing**, with defaults for all apps in the settings: file sharing, ProMotion, Game Mode, Liquid Glass, URL schemes and more. It can also modify an app without signing it.
- **Shows App Store banners, screenshots and details** for apps that the App Store has. Apple receives their bundle identifiers for this.
- **Installs what it signed**, through iOS's own installer and without a VPN, computer or setup. It [needs the internet](docs/INSTALLING.md) and isn't confirmed on a real device yet. A signed app can be installed again without signing it again.
- **Handles bundle identifiers:** apps keep their own unless the profile allows only a certain group, and it offers [PPQ Protection](docs/INSTALLING.md#ppq-protection).
- **Keeps several certificates**, each with its provisioning profile and a nickname if you like. Private keys and passwords stay in the Keychain on the device.
- **Browses AltStore sources**, with suggestions on Home, a search across all of them, app details, versions, screenshots, permissions and IPA downloads.
- **Lists newer versions** for apps in your library. This is information only: nothing is updated automatically.
- **Remembers your library**, with signing history and reusable configurations, and deletes IPA files after signing if you want.

## What iOS doesn't allow

- RaySign can't install an app silently. iOS asks each time, and doesn't tell RaySign whether the installation succeeded.
- RaySign can't see which apps are installed. The library goes by what iOS installed from RaySign, and you can correct it. The Updates tab compares the versions in RaySign's own library.
- Apps downloaded from the App Store are encrypted and can't be re-signed.

You need a certificate and a profile issued by Apple. Only sign apps you have the right to modify and distribute.

## Get a build

Build it on your PC with `Scripts/xtool-build.sh`, as described in [docs/BUILDING.md](docs/BUILDING.md), or download one.

Open the [Actions tab](../../actions/workflows/build.yml), choose the latest successful run, and download an artifact. The same page explains signing secrets and what each artifact is for.

## Find your way around

| Path | Contents |
|---|---|
| `App/` | The SwiftUI app, one folder per screen |
| `RaySignKit/` | Signing, archives, certificates, profiles, sources, updates, library |
| `AppTests/`, `AppUITests/`, `RaySignKit/Tests/` | Tests |
| `Scripts/` | The xtool setup and build, the package tests on Linux, and the test certificates and signed build that GitHub Actions uses |
| `Package.swift`, `xtool.yml` | Project definition for xtool |
| `project.yml` | Project definition for Xcode, used by GitHub Actions through XcodeGen |

- [Technical assessment](docs/ASSESSMENT.md): what was learned from Feather, Quill and Zsign
- [Installing signed apps](docs/INSTALLING.md): how it works, and what to do when it fails
- [Architecture](docs/ARCHITECTURE.md): how the parts fit together, and why
- [Third-party components](docs/THIRD_PARTY.md)
