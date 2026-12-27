# Building RaySign from Windows

You don't need a Mac: [xtool](https://xtool.sh) builds iOS apps on Linux, which Windows runs through WSL.

## Set it up once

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

## Build

```powershell
wsl -d RaySign -u root -- bash Scripts/xtool-build.sh
```

The result is `xtool/RaySign-release.ipa`, unsigned. Add `debug` at the end for a version with debugging information. The first build takes longer than later ones, and later ones reuse unchanged parts. Use the script instead of running `xtool dev build` yourself: it works on a copy on the faster Linux disk, and it corrects an [xtool 1.x bug](https://github.com/xtool-org/xtool/issues/351) that makes iOS show the app without Liquid Glass.

The app icon follows light, dark and mono mode. An icon that is always dark can be chosen in the app under **Settings**, **Appearance**.

xtool can also sign and install the app over USB with your Apple Account. See [its documentation](https://xtool.sh/tutorials/xtool/).

## Make a change

Edit any file in your usual editor, build on your PC, then commit and push to `main`. Project settings are in `project.yml` for Xcode and `xtool.yml` for xtool, and package dependencies are in `RaySignKit/Package.swift`.

## Change the icon

xtool can't compile Icon Composer files, so the compiled icon is kept in `App/Resources/Icon`. After changing `RaySign Icon.icon`, rebuild it with [accord](https://github.com/MiloLug/dine-accord), a replacement for Apple's compiler. Install it once, in PowerShell:

```powershell
wsl -d RaySign -u root -- apt-get install -y cargo-1.97 rustc-1.97 build-essential git
```

```powershell
wsl -d RaySign -u root -- env RUSTC=rustc-1.97 cargo-1.97 install --git https://github.com/MiloLug/dine-accord --tag v2.4.0 --locked --root /usr/local
```

Then run:

```powershell
wsl -d RaySign -u root -- python3 Scripts/make-icon.py
```

The script also sets the dark colours and works around faults in accord, so its output can differ from what Icon Composer shows: the overlay blend is missing.

## Publish a version

1. Raise `CFBundleShortVersionString` and `CFBundleVersion` in `App/Info.plist`, and build.
2. In `altsource.json`, add the version at the top of `versions`, with the size of `xtool/RaySign-release.ipa` in bytes, and repeat it in the fields above, which older signers read.
3. Create the release before you push `altsource.json`, because signers and RaySign offer the version as soon as the file is on `main`:

   ```powershell
   gh release create v1.1.0 xtool/RaySign-release.ipa --title "RaySign 1.1.0" --notes "What is new"
   ```

## Install RaySign

iOS opens only signed apps. Sign the unsigned IPA with a sideloading tool such as Sideloadly or AltServer, which use your Apple Account. With a free account, the app stops opening after 7 days and must be installed again.

## Get a certificate

RaySign signs other apps with a certificate from the paid Apple Developer Program.

You need two files from your [Apple Developer account](https://developer.apple.com/account/resources):

- a certificate with its private key, as a `.p12` file with a password
- a provisioning profile that includes that certificate and, for Development and Ad Hoc profiles, the UDID of your device

## Create the P12 on Windows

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

## Which profile to use

| Profile | Who can install the app |
|---|---|
| Development | Devices registered in the profile, with Developer Mode on |
| Ad Hoc | Devices registered in the profile, up to 100 of each type a year |
| In-house | Members of an organization in the Apple Developer Enterprise Program |
| App Store | Nobody directly. It is for uploading to App Store Connect, and Apple is unlikely to accept an app that signs other apps. |
