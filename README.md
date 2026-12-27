<a id="readme-top"></a>

[![Contributors][contributors-shield]][contributors-url]
[![Forks][forks-shield]][forks-url]
[![Stargazers][stars-shield]][stars-url]
[![Issues][issues-shield]][issues-url]
[![MIT License][license-shield]][license-url]

<br />
<div align="center">
  <a href="https://github.com/MaxismoNotFound/RaySign">
    <img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon-light.png" alt="RaySign icon" width="80" height="80">
  </a>

<h3 align="center">RaySign</h3>

  <p align="center">
    An iOS app that signs IPA files on your device with your own certificate
    <br />
    <a href="docs"><strong>Explore the docs »</strong></a>
    <br />
    <br />
    <a href="https://github.com/MaxismoNotFound/RaySign/releases">Download</a>
    &middot;
    <a href="https://github.com/MaxismoNotFound/RaySign/issues/new?labels=bug">Report Bug</a>
    &middot;
    <a href="https://github.com/MaxismoNotFound/RaySign/issues/new?labels=enhancement">Request Feature</a>
  </p>
</div>

<details>
  <summary>Table of Contents</summary>
  <ol>
    <li>
      <a href="#about-the-project">About The Project</a>
      <ul>
        <li><a href="#built-with">Built With</a></li>
      </ul>
    </li>
    <li>
      <a href="#getting-started">Getting Started</a>
      <ul>
        <li><a href="#prerequisites">Prerequisites</a></li>
        <li><a href="#installation">Installation</a></li>
      </ul>
    </li>
    <li><a href="#usage">Usage</a></li>
    <li><a href="#roadmap">Roadmap</a></li>
    <li><a href="#contributing">Contributing</a></li>
    <li><a href="#license">License</a></li>
    <li><a href="#contact">Contact</a></li>
    <li><a href="#acknowledgments">Acknowledgments</a></li>
  </ol>
</details>

## About The Project

RaySign is a native iOS app that signs IPA files on the device with your own certificate, browses AltStore sources, and shows which apps in your library have newer versions. The whole project is maintained from Windows.

- **Signs IPAs** with a `.p12` certificate and a `.mobileprovision` profile, including frameworks, loose libraries, app extensions and watch apps. A result is saved only after every signature in it was verified, and the original IPA is never changed.
- **Adds dylibs** that you import to an app while signing it. Tweaks made for CydiaSubstrate get [ElleKit](https://github.com/tealbathingsuit/ellekit), which replaces it. Without a jailbreak, tweaks that patch C functions may not work.
- **Changes apps while signing**, with defaults for all apps in the settings: file sharing, ProMotion, Game Mode, Liquid Glass, URL schemes and more. It can also modify an app without signing it.
- **Shows App Store banners, screenshots and details** for apps that the App Store has. Apple receives their bundle identifiers for this.
- **Installs what it signed**, through iOS's own installer and without a VPN, computer or setup. It [needs the internet](docs/INSTALLING.md). Signing and installing are confirmed on iOS 27.3.1. A signed app can be installed again without signing it again.
- **Handles bundle identifiers:** apps keep their own unless the profile allows only a certain group, and it offers [PPQ Protection](docs/INSTALLING.md#ppq-protection).
- **Keeps several certificates**, each with its provisioning profile and a nickname if you like. Private keys and passwords stay in the Keychain on the device.
- **Browses AltStore sources**, with suggestions on Home, a search across all of them that shows each app once, a menu to choose the source and version, app details, versions, screenshots, permissions and IPA downloads.
- **Updates apps** in your library: one button downloads the newer version and signs it like the one before, and iOS asks before installing it. You can choose which source an app's updates come from. Nothing is updated automatically.
- **Remembers your library**, with signing history and reusable configurations, and deletes IPA files after signing if you want.

<p align="right">(<a href="#readme-top">back to top</a>)</p>

### Built With

* [![Swift][Swift-shield]][Swift-url]
* [![SwiftUI][SwiftUI-shield]][SwiftUI-url]
* [![OpenSSL][OpenSSL-shield]][OpenSSL-url]
* [![xtool][xtool-shield]][xtool-url]

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Getting Started

### Prerequisites

* A device with iOS 17 or later.
* A certificate (`.p12`) and a provisioning profile (`.mobileprovision`) issued by Apple, from the paid Apple Developer Program. See [Get a certificate](docs/BUILDING.md#get-a-certificate).
* A way to install the unsigned RaySign IPA: a signer such as AltStore, SideStore, Feather or Sideloadly.

### Installation

1. Add this source to AltStore, SideStore, Feather or another signer that reads AltStore sources:
   ```
   https://raw.githubusercontent.com/MaxismoNotFound/RaySign/main/altsource.json
   ```
   The IPA files are also under [Releases](https://github.com/MaxismoNotFound/RaySign/releases), unsigned.
2. Install RaySign with that signer.

RaySign tells you about new versions in **Updates** and in **Settings**, **About RaySign**.

#### Build it yourself

You don't need a Mac: [xtool](https://xtool.sh) builds the app on your PC through WSL.

1. Clone the repo
   ```sh
   git clone https://github.com/MaxismoNotFound/RaySign.git
   ```
2. [Set up WSL, Swift and xtool](docs/BUILDING.md#set-it-up-once) once. You need the Xcode 27.3 `.xip` file from Apple.
3. Build. The result is `xtool/RaySign-release.ipa`, unsigned.
   ```powershell
   wsl -d RaySign -u root -- bash Scripts/xtool-build.sh
   ```

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Usage

1. In **Settings**, **Certificates**, import your certificate and its provisioning profile.
2. Get an app: import an IPA in **Library**, or add a source under **Settings**, **Sources** and download from it.
3. Open the app, change what you like and sign it.
4. Install the signed app, or export its IPA.

Only sign apps you have the right to modify and distribute.

_For more, see the documentation:_

- [Installing signed apps](docs/INSTALLING.md): how it works, and what to do when it fails
- [Building from Windows](docs/BUILDING.md)
- [Architecture](docs/ARCHITECTURE.md): how the parts fit together, and why
- [Technical assessment](docs/ASSESSMENT.md): what was learned from Feather, Quill and Zsign
- [Third-party components](docs/THIRD_PARTY.md)

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Roadmap

- [x] Sign IPAs on the device
- [x] Browse AltStore sources and update apps from them
- [x] Liquid Glass app icon
- [x] Install signed apps, confirmed on iOS 27.3.1

See the [open issues](https://github.com/MaxismoNotFound/RaySign/issues) for proposed features and known problems.

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Contributing

Suggestions and fixes are welcome. Open an issue with the tag "enhancement", or send a pull request:

1. Fork the Project
2. Create your Feature Branch (`git checkout -b feature/AmazingFeature`)
3. Commit your Changes (`git commit -m 'Add some AmazingFeature'`)
4. Push to the Branch (`git push origin feature/AmazingFeature`)
5. Open a Pull Request

Where things are:

| Path | Contents |
|---|---|
| `App/` | The SwiftUI app, one folder per screen |
| `RaySignKit/` | Signing, archives, certificates, profiles, sources, updates, library |
| `Scripts/` | The xtool setup and build, and the ElleKit and icon builds |
| `Package.swift`, `xtool.yml` | Project definition for xtool |
| `altsource.json` | The source that signers and RaySign itself read to find new versions |
| `project.yml` | Project definition for Xcode on a Mac, through XcodeGen |

<p align="right">(<a href="#readme-top">back to top</a>)</p>

### Top contributors:

<a href="https://github.com/MaxismoNotFound/RaySign/graphs/contributors">
  <img src="https://contrib.rocks/image?repo=MaxismoNotFound/RaySign" alt="contrib.rocks image" />
</a>

## License

Distributed under the MIT License: you may use, fork, modify and share RaySign freely, as long as you keep the copyright notice. See [LICENSE](LICENSE). The [third-party components](docs/THIRD_PARTY.md) keep their own licenses.

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Contact

maxismo - [@MaxismoNotFound](https://github.com/MaxismoNotFound)

Project Link: [https://github.com/MaxismoNotFound/RaySign](https://github.com/MaxismoNotFound/RaySign)

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Acknowledgments

* [Zsign](https://github.com/zhlynn/zsign), which signs the binaries
* [Feather](https://github.com/khcrysalis/Feather) and Quill, studied for the [technical assessment](docs/ASSESSMENT.md)
* [ElleKit](https://github.com/tealbathingsuit/ellekit)
* [xtool](https://xtool.sh) and [accord](https://github.com/MiloLug/dine-accord), which make building without a Mac possible
* [Best-README-Template](https://github.com/othneildrew/Best-README-Template)

<p align="right">(<a href="#readme-top">back to top</a>)</p>

[contributors-shield]: https://img.shields.io/github/contributors/MaxismoNotFound/RaySign.svg?style=for-the-badge
[contributors-url]: https://github.com/MaxismoNotFound/RaySign/graphs/contributors
[forks-shield]: https://img.shields.io/github/forks/MaxismoNotFound/RaySign.svg?style=for-the-badge
[forks-url]: https://github.com/MaxismoNotFound/RaySign/network/members
[stars-shield]: https://img.shields.io/github/stars/MaxismoNotFound/RaySign.svg?style=for-the-badge
[stars-url]: https://github.com/MaxismoNotFound/RaySign/stargazers
[issues-shield]: https://img.shields.io/github/issues/MaxismoNotFound/RaySign.svg?style=for-the-badge
[issues-url]: https://github.com/MaxismoNotFound/RaySign/issues
[license-shield]: https://img.shields.io/github/license/MaxismoNotFound/RaySign.svg?style=for-the-badge
[license-url]: https://github.com/MaxismoNotFound/RaySign/blob/main/LICENSE
[Swift-shield]: https://img.shields.io/badge/Swift-F05138?style=for-the-badge&logo=swift&logoColor=white
[Swift-url]: https://www.swift.org
[SwiftUI-shield]: https://img.shields.io/badge/SwiftUI-0071E3?style=for-the-badge&logo=swift&logoColor=white
[SwiftUI-url]: https://developer.apple.com/swiftui/
[OpenSSL-shield]: https://img.shields.io/badge/OpenSSL-721412?style=for-the-badge&logo=openssl&logoColor=white
[OpenSSL-url]: https://www.openssl.org
[xtool-shield]: https://img.shields.io/badge/xtool-333333?style=for-the-badge
[xtool-url]: https://xtool.sh
