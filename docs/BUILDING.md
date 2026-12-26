# Building RaySign from Windows

You need Git and a GitHub account. You don't need a Mac or Xcode: GitHub Actions builds the app on a Mac in the cloud. This is free for public repositories. Private repositories use up included minutes faster on Mac machines.

## Make a change

Edit any file in your usual editor, then commit and push to `main`. A push that changes code starts a build. Project settings are in `project.yml`, and package dependencies are in `RaySignKit/Package.swift`.

To start a build by hand:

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

The next build makes the `RaySign-signed` artifact. The team, the bundle identifier and the kind of distribution are read from the profile. GitHub hides secrets in logs, and pull requests from forks can't read them.

### Which profile to use

| Profile | Who can install the app |
|---|---|
| Development | Devices registered in the profile, with Developer Mode on |
| Ad Hoc | Devices registered in the profile, up to 100 of each type a year |
| In-house | Members of an organization in the Apple Developer Enterprise Program |
| App Store | Nobody directly. It is for uploading to App Store Connect, and Apple is unlikely to accept an app that signs other apps. |
