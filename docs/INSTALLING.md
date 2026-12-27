# Installing signed apps

Tap **Install** after signing, or on the app's page in the library, and confirm when iOS asks. You can then go to the Home Screen, but don't close RaySign in the app switcher until iOS has the app. There is nothing to set up. **Open** then starts the app.

The percentage counts twice: first while RaySign hands the app to iOS, then while iOS installs it. The second one comes from iOS, through a function that Apple doesn't document. It stays at 0 until iOS reports something. If there is no news for a minute, RaySign says that iOS has the app, and its icon on the Home Screen shows the rest.

After signing, the same page shows the installation.

With **Install after signing**, under **Signing options** in the settings, the installation starts by itself as soon as an app is signed. iOS still asks. An app that was only modified, not signed, can't be installed, so RaySign offers just the export.

An app that is already signed doesn't need signing again: its page in the library, and the menu when you hold it in the list, offer **Install** as long as the signed IPA is there and its profile is valid.

RaySign opens the installer itself, without a Safari page. An earlier version that did so stopped after the question from iOS on a real device; its Info.plist didn't yet allow the local connection described below. The current version hasn't been tried on a device yet, and the iOS Simulator has no app installer.

## If it doesn't work

- **iOS doesn't ask anything, or nothing happens after its question:** tap **Use Safari**. It opens a page in Safari that starts the same installation. If iOS doesn't ask there either, tap **Install the app** on the page.
- **iOS asks, and then nothing happens:** open **Details** on the install screen. It lists what iOS asked RaySign for, and **Copy** copies it.
  - No line with `app.ipa`: iOS never came to fetch the app. Turn off any VPN, proxy or ad blocker and try again, or tap **Use Safari**.
  - Lines with `app.ipa`, but no "Sent" line for the whole size: the download broke off.
  - Everything was sent: iOS has the app and refused it. See the next points about the profile.
- **RaySign can't reach the install service:** check the internet connection. A VPN or ad blocker may block `api.palera.in`.
- **RaySign installs itself and nothing happens after the question:** go to the Home Screen, but don't close RaySign in the app switcher.
- **iOS says that the app can't be installed:** the profile must allow your device.
  - A Development or Ad Hoc profile must include the device. Development apps also need Developer Mode, in **Settings**, **Privacy & Security**.
  - An app signed with an enterprise certificate must be trusted in **Settings**, **General**, **VPN & Device Management**.
  - An App Store profile can't be installed directly.
- **The app replaced another one:** see "The bundle identifier" below.

If installing still fails, use **Export IPA** and a sideloading tool.

## How it works

iOS installs an app from outside the App Store in two steps. It first reads a short list, the manifest, with the app's name, identifier, version and address. Then it downloads the app from that address.

- **The manifest** must come from a secure address on the internet. iOS refuses one that comes from the device itself, even with a certificate the user trusts. RaySign therefore uses the public service `api.palera.in`, as Feather does.
- **The question** appears when RaySign opens an `itms-services` address. RaySign's Info.plist allows insecure connections to `127.0.0.1` (`NSAppTransportSecurity`). iOS seems to apply this rule of the asking app to its own download: signing apps that open the installer directly, such as [ipadn](https://github.com/mengangs/ipadn), all have it, while [Feather](https://github.com/claration/Feather/blob/main/.github/HOW_IT_WORKS.md) doesn't and needs a Safari page. Apple doesn't document this.
- **The app** may come from the device. RaySign runs a small web server that only the device itself can reach, under a random address, during the installation.

iOS suspends an app soon after you leave it, which would stop the download from RaySign. RaySign therefore plays silence while an installation is under way. It stops when iOS has finished, a minute after the last news from it, or after five minutes without a request.

**RaySign itself** needs one more step. iOS doesn't replace an app while it runs: the new version waits at 0 until the old one is closed. RaySign can't close at once, because iOS downloads the new version from it. So it closes by itself three seconds after iOS has all of it. Older iOS versions closed the app themselves, and iOS 26 stopped doing so, as [a developer reports to Apple](https://developer.apple.com/forums/thread/847091). Sentry's updater and other signers that install themselves close too. This hasn't been tried on a device yet.

So the app never leaves the device. The service receives its name, bundle identifier and version, and sees your IP address like any website.

The service belongs to the [palera1n project](https://github.com/palera1n/plistworker), not to RaySign. If it stops, installing stops until RaySign uses another one. Its address is in one place, `InstallLink.swift`.

## The bundle identifier

A profile is made for certain bundle identifiers. RaySign tells you before you start if the app's own isn't one of them:

| The profile allows | The app gets |
|---|---|
| Everything (`*`), or the app's own identifier | Its own identifier |
| A group, such as `com.example.*` | `com.example.` followed by its own identifier |
| One other identifier | Its own identifier |

In the last case, the app's identifier differs from the one in its signature. Feather signs this way too. It matters because some apps close within seconds under another identifier: Hevy, for example, contains a photo editor whose license is made for Hevy's own. It also keeps apps signed with the same profile apart. If iOS refuses to install such an app:

- Delete the version from the App Store or from another signer first, if you have one. That also deletes its data on the device.
- Otherwise, enter the profile's identifier under **Options**. All apps that get it replace each other, including their data.

An identifier you enter under **Options** always wins.

Widgets and other app extensions need an identifier of their own, which such a profile doesn't cover. RaySign then signs them with the app's profile, as other signers do, and warns you. Some extensions may still not work, or not show the app's data. If iOS refuses the app, turn on **Remove app extensions** under **Options**, or use a wildcard profile.

### PPQ Protection

Some profiles, mostly those of personal Apple Accounts, make iOS ask Apple about each app when it opens. Signing an app that Apple knows under its original identifier can then get the account flagged. **PPQ Protection** in the settings adds a random ending to the identifier, the same one for all apps on this device. It works as in Feather, and is off at first.

- It only works for free Apple Accounts. Paid certificates, from your own membership or a signing service, ignore it. RaySign tells them apart by the profile: a free one lasts 7 days, a paid one about a year.
- It changes only apps whose profile asks for this check and allows any identifier (`*` or a group). If the profile allows only one, the app gets that one, and RaySign warns you.
- An app that is already installed under its old identifier stays, and the new one is installed next to it with its own data.

## Installed or not

iOS doesn't tell RaySign which apps are on the device. The library lists an app as installed once iOS has fetched all of it from RaySign and stopped working on it. If you delete it, or iOS refuses it, swipe it in the library to move it.

## Deleting files after signing

**Delete after signing**, under **Signing options** in the settings, decides what RaySign deletes by itself:

| Setting | After signing | After the installation |
|---|---|---|
| Keep all files | Nothing | Nothing |
| Delete the original IPA | The imported IPA | Nothing |
| Delete all files, keep the record | The imported IPA | The app's signed IPAs |
| Remove from library | The imported IPA | The signed IPAs and the library entry |

RaySign sees when iOS stops working on an app, but not whether it succeeded. With the last two, a failed installation means importing the app again.

## If you used an earlier version

Earlier versions needed a profile named **RaySign Local Install**. You can remove it in **Settings**, **General**, **VPN & Device Management**.
