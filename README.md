# RaySign

RaySign is a native iOS app that signs IPA files on the device with your own certificate, browses AltStore sources, and shows which apps in your library have newer versions.

It is written in Swift and SwiftUI for iOS 17 and later, and uses Liquid Glass on iOS 26. The whole project is maintained from Windows: GitHub Actions compiles and tests it on a Mac in the cloud.

## What it does

- **Signs IPAs** with a `.p12` certificate and a `.mobileprovision` profile, including frameworks, loose libraries, app extensions and watch apps. A result is saved only after every signature in it was verified, and the original IPA is never changed.
- **Keeps several certificates and profiles.** Private keys and passwords stay in the Keychain on the device.
- **Browses AltStore sources**, with app details, versions, screenshots, permissions and IPA downloads.
- **Lists newer versions** for apps in your library. This is information only: nothing is updated automatically.
- **Remembers your library**, with signing history and reusable configurations.

## What iOS doesn't allow

- RaySign can't install an IPA. Export it and install it with Apple Configurator, a device management service or a sideloading app.
- RaySign can't see which apps are installed. The Updates tab compares the versions in RaySign's own library.
- Apps downloaded from the App Store are encrypted and can't be re-signed.

You need a certificate and a profile issued by Apple. Only sign apps you have the right to modify and distribute.

## Get a build

Open the [Actions tab](../../actions/workflows/build.yml), choose the latest successful run, and download an artifact. [docs/BUILDING.md](docs/BUILDING.md) explains the setup, signing secrets and what each artifact is for.

## Find your way around

| Path | Contents |
|---|---|
| `App/` | The SwiftUI app, one folder per screen |
| `RaySignKit/` | Signing, archives, certificates, profiles, sources, updates, library |
| `AppTests/`, `AppUITests/`, `RaySignKit/Tests/` | Tests |
| `Scripts/` | Test certificates and the signed build, both run by GitHub Actions |
| `project.yml` | Project definition; XcodeGen creates the Xcode project from it |

- [Technical assessment](docs/ASSESSMENT.md): what was learned from Feather, Quill and Zsign
- [Architecture](docs/ARCHITECTURE.md): how the parts fit together, and why
- [Third-party components](docs/THIRD_PARTY.md)
