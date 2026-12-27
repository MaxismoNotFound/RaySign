# Building RaySign from Windows

You don't need a Mac. There are two ways to build, and they work side by side:

- **On your PC with xtool.** Fast, and doesn't need GitHub. Most package tests run there too. The app and interface tests need macOS and the iOS Simulator.
- **On GitHub Actions.** Runs every test on a Mac in the cloud, only when you start it by hand. This is free for public repositories. Private repositories use up included minutes faster on Mac machines.

## Build on your PC

[xtool](https://xtool.sh) builds iOS apps on Linux, which Windows runs through WSL.

### Set it up once

1. Download **Xcode 27.3** (the `.xip` file) from [Apple's download page](https://developer.apple.com/download/all/?q=Xcode). You need an Apple Account; a free one is enough. xtool takes the iOS SDK from this file. You don't need to open it.
2. In PowerShell, create a separate Ubuntu for RaySign:

   ```powershell
   wsl --install Ubuntu-24.04 --name RaySign --no-launch
   ```

   Check with `wsl --list --verbose` that it shows version 2. If not, run `wsl --set-version RaySign 2`. Swift, xtool and the SDK take up about 10 GB.
3. In the repository folder, install Swift and xtool. The script checks both downloads.

   ```powershell
   wsl -d RaySign -u root -- bash Scripts/setup-xtool.sh
   ```

4. Give xtool the Xcode file. Replace the path with your own; `C:\` is `/mnt/c/` here.

   ```powershell
   wsl -d RaySign -u root -- xtool sdk install --slim /mnt/c/Users/you/Downloads/Xcode_27.3.xip
   ```

You can delete the Xcode file afterwards.

### Build

```powershell
wsl -d RaySign -u root -- bash Scripts/xtool-build.sh
```

The result is `xtool/RaySign-release.ipa`, unsigned. Add `debug` at the end for a version with debugging information. The first build takes longer than later ones, and later ones reuse unchanged parts. Use the script instead of running `xtool dev build` yourself: it works on a copy on the faster Linux disk, and it corrects an [xtool 1.x bug](https://github.com/xtool-org/xtool/issues/351) that makes iOS show the app without Liquid Glass.

This build doesn't change its app icon with light and dark mode, because xtool can't compile asset catalogs. The dark icon can be chosen in the app under **Settings**, **Appearance**.

xtool can also sign and install the app over USB with your Apple Account. See [its documentation](https://xtool.sh/tutorials/xtool/).

### Run the package tests

```powershell
wsl -d RaySign -u root -- bash Scripts/linux-tests/run.sh
```

This runs the tests in `RaySignKit/Tests` on Linux, on a copy in which small replacements stand in for Apple's CryptoKit, Security and parts of Foundation. To run only some, add for example `--filter SigningTests`.

It leaves out the server that hands apps to iOS, the revocation check, the Keychain, Apple's `codesign` as a second opinion, and the exclusion from backups. Only GitHub Actions covers those, apart from the revocation check, which has no test. The sample app is signed with RaySign's own signing core instead of `codesign`.

If the tests can't find OpenSSL, you set up the Ubuntu before they existed: run `Scripts/setup-xtool.sh` again.

## Make a change

Edit any file in your usual editor, build on your PC, then commit and push to `main`. Pushing doesn't start a build on GitHub. Project settings are in `project.yml` for Xcode and `xtool.yml` for xtool, and package dependencies are in `RaySignKit/Package.swift`.

To start a build on GitHub:

1. Open the repository on GitHub and choose **Actions**.
2. Choose **Build**, then **Run workflow**.

## Download a build

1. Choose **Actions**, then a run with a green check mark.
2. Scroll to **Artifacts** and choose one. GitHub always wraps artifacts in a ZIP file, so extract it first.

| Artifact | Use it for |
|---|---|
| `RaySign-Release-unsigned` | The app itself. It must be signed before it can be installed. |
| `RaySign-Debug-unsigned` | The same with debugging information |
| `RaySign-signed` | Ready to install. Made only when signing secrets are set. |
| `screenshots` | Every tab in light and dark, from the interface tests |
| `package-tests-log`, `app-tests-log` | Full test output |

## Read errors

Choose a failed run, then the job with the red mark. The step that failed opens with the error. Compiler errors show the file and line.

## Install RaySign

iOS opens only signed apps. There are two ways:

- **Sign the unsigned IPA on your PC** with a sideloading tool such as Sideloadly or AltServer, which use your Apple Account. With a free account, the app stops opening after 7 days and must be installed again.
- **Let GitHub Actions sign it** with your certificate from the paid Apple Developer Program, as described next.

## Set up signing

You need two files from your [Apple Developer account](https://developer.apple.com/account/resources):

- a certificate with its private key, as a `.p12` file with a password
- a provisioning profile that includes that certificate and, for Development and Ad Hoc profiles, the UDID of your device

### Create the P12 on Windows

Git for Windows includes OpenSSL. Run these commands in **Git Bash**, in a folder outside the repository:

```bash
openssl req -new -newkey rsa:2048 -nodes -keyout key.pem -out request.csr -subj "//CN=RaySign"
```

Upload `request.csr` when you create the certificate on Apple's website, and download the `.cer` file. Then:

```bash
openssl x509 -inform DER -in certificate.cer -out certificate.pem
openssl pkcs12 -export -legacy -inkey key.pem -in certificate.pem -out certificate.p12
```

Keep these files private. `.gitignore` excludes them, but it is safer to keep them outside the repository.

### Add the secrets

Copy each file as text in PowerShell:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("certificate.p12")) | Set-Clipboard
```

In the repository, choose **Settings**, **Secrets and variables**, **Actions**, **New repository secret**:

| Secret | Value |
|---|---|
| `SIGNING_CERTIFICATE_P12` | The P12 file as text |
| `SIGNING_CERTIFICATE_PASSWORD` | The password of the P12 file |
| `PROVISIONING_PROFILE` | The `.mobileprovision` file as text, copied the same way |

The next build you start makes the `RaySign-signed` artifact. The team, the bundle identifier and the kind of distribution are read from the profile. GitHub hides secrets in logs.

### Which profile to use

| Profile | Who can install the app |
|---|---|
| Development | Devices registered in the profile, with Developer Mode on |
| Ad Hoc | Devices registered in the profile, up to 100 of each type a year |
| In-house | Members of an organization in the Apple Developer Enterprise Program |
| App Store | Nobody directly. It is for uploading to App Store Connect, and Apple is unlikely to accept an app that signs other apps. |
