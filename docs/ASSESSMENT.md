# Technical assessment

This is a summary of what was studied before RaySign was built, and what it led to.

## Can an iPhone sign an IPA?

Yes, but only with code that the app brings along. iOS has no public API for signing apps. A code signature is a documented data structure plus a standard cryptographic message (CMS), so an app can compute one itself. Feather and Quill both do this with Zsign, and RaySign does too.

## Projects studied

| Project | Revision | License | What it is |
|---|---|---|---|
| [Feather](https://github.com/khcrysalis/Feather) | `dcd33d8` | GPL-3.0 | On-device signer and source browser |
| [Quill](https://github.com/NuzProjects/Quill) | `439dcd4` | GPL-3.0 | Fork of Feather with a patched Zsign |
| [Zsign](https://github.com/zhlynn/zsign) | `9299685` | MIT | Signing engine in C++ |

The address given for Quill, `nyo/Quill`, doesn't exist. `NuzProjects/Quill` was studied instead, on the assumption that it is the project that was meant.

### Feather

Feather wraps Zsign in a Swift package, stores its data in Core Data and parses sources in its own package. These points shaped RaySign:

- The P12 password is stored in the database as plain text.
- Many errors are swallowed, so a failure can look like success.
- An update is reported whenever two version texts differ, even if the source is older.
- Every bundle in an app gets the same entitlements.
- The result isn't verified after signing.

Feather installs apps by running a small web server on the device and asking iOS to download from it. iOS wants a short description of the app, the manifest, from a secure address on the internet, so Feather lets the public service `api.palera.in` write it. RaySign works the same way, with its own code. Feather's older variant served the manifest from the device with a public certificate from backloop.dev, which [ended in September 2026](https://backloop.dev/). Its other method needs a pairing file from a computer and a VPN app, so RaySign doesn't use it.

### Quill

Quill adds patches that let each app extension use its own profile. RaySign supports this as well, with its own implementation.

### Zsign

Zsign is widely used, and its Mach-O signing is the hardest part to get right. Its weak spot is that it follows offsets inside a file without checking them, so a damaged or hostile binary can crash it.

## Decisions

| Reused | Written for RaySign | Adapted |
|---|---|---|
| Zsign's Mach-O signing core | Archive handling, bundle traversal, profiles, entitlements, resource seals, verification | Zsign receives the key from memory, never from a file |
| OpenSSL for P12, CMS and certificates | AltStore sources, version comparison, library, storage | Zsign stores a per-architecture limit that it used to share between architectures |
| minizip for the ZIP format | The whole interface | Zsign's log output is captured as an error message |

Nothing was copied from Feather or Quill. Their GPL license would require RaySign to use the same license.

Zsign never sees a file that RaySign's own strict parser hasn't accepted first.

## Limitations

- **Installing:** only iOS can install an app. RaySign offers it the signed IPA and can't see the result. See [Installing signed apps](INSTALLING.md).
- **Installed apps:** iOS doesn't let an app list other apps. The library lists an app as installed after iOS fetched it from RaySign, and the user can change that. Updates are found by comparing the library with the sources.
- **Device identifier:** an app can't read the device's UDID, so RaySign can't tell whether a profile includes this device.
- **App Store apps:** they are encrypted with FairPlay. RaySign detects this and refuses to sign them.
- **Capabilities:** a signed app can't use more than its profile allows. Push notifications, iCloud and app groups often stop working. RaySign lists what was left out.
- **Watch apps:** the WatchKit stub keeps Apple's signature, and a watch app probably needs a profile that covers its identifier. Without one RaySign only warns.
- **Revocation:** the check uses Apple's servers through iOS. If iOS gives no clear answer, RaySign says so.
- **AltStore PAL:** apps distributed only through the marketplace have no downloadable IPA. RaySign lists them without a download.
- **Background:** iOS pauses RaySign when it leaves the screen, so signing and downloads need the app to stay open.
