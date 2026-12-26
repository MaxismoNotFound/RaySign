# RaySign

RaySign is a native iOS app that signs IPA files on the device with your own certificate, browses AltStore sources, and shows which apps in your library have newer versions.

It is written in Swift and SwiftUI for iOS 17 and later, and uses Liquid Glass on iOS 26. The whole project is maintained from Windows: [xtool](https://xtool.sh) builds it on your PC, and GitHub Actions can test it on a Mac in the cloud when you start it by hand.

## What it does

- **Signs IPAs** with a `.p12` certificate and a `.mobileprovision` profile, including frameworks, loose libraries, app extensions and watch apps. A result is saved only after every signature in it was verified, and the original IPA is never changed.
- **Installs what it signed**, through iOS's own installer and without a server, VPN or computer. This needs a [one-time setup](docs/INSTALLING.md) and hasn't been tried on a real device yet.
- **Keeps several certificates and profiles.** Private keys and passwords stay in the Keychain on the device.
- **Browses AltStore sources**, with app details, versions, screenshots, permissions and IPA downloads.
- **Lists newer versions** for apps in your library. This is information only: nothing is updated automatically.
- **Remembers your library**, with signing history and reusable configurations.

## What iOS doesn't allow

- RaySign can't install an app silently. iOS asks each time, and doesn't tell RaySign whether the installation succeeded.
- RaySign can't see which apps are installed. The Updates tab compares the versions in RaySign's own library.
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
- [Installing signed apps](docs/INSTALLING.md): the setup, and how it works
- [Architecture](docs/ARCHITECTURE.md): how the parts fit together, and why
- [Third-party components](docs/THIRD_PARTY.md)
