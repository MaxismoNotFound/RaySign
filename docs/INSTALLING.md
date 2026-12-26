# Installing signed apps

RaySign can hand a signed app straight to iOS. Nothing leaves the device, and no computer, VPN or outside server is involved.

This hasn't been tried on a real device yet. The certificate, the server and the setup screen are covered by automatic tests, but the iOS Simulator has no app installer.

## Set it up once

1. In RaySign, open **Settings**, **Installing apps**, and tap **Get the profile**. Safari has to be the default browser. Allow the download.
2. Open the **Settings** app, tap **Profile Downloaded**, then **Install**.
3. In **Settings**, open **General**, **About**, **Certificate Trust Settings**, and turn on **RaySign Local Install**.

RaySign's screen then says **Ready to install apps**. The certificate lasts a little over two years; after that, RaySign asks you to repeat the setup.

## Install an app

Tap **Install** after signing, or open an earlier result in the library. iOS asks for confirmation. Keep RaySign open until it says that iOS has the app, then look on the Home Screen.

The signed app still has to be allowed on your device:

- A Development or Ad Hoc profile must include the device. Development apps also need Developer Mode.
- An App Store profile can't be installed directly.
- The developer of [Assign](https://github.com/geegeekoby/Signer) reports that iOS 27 refuses this method for apps signed with a free Apple Account. RaySign hasn't confirmed that.

If installing doesn't work, use **Export IPA** and a sideloading tool.

## What you trust, and why it is limited

iOS downloads apps only from a secure address whose certificate it trusts. No public authority may issue one for `localhost`, so RaySign makes its own on your device:

- It is valid only for `localhost`, which is always the device itself.
- The key that could issue more certificates is destroyed as soon as the certificate exists.
- The server's own key stays in the Keychain, on this device only.
- The server answers only the device itself and runs only while the install screen is open.

To remove it, open **Settings**, **General**, **VPN & Device Management**, **RaySign Local Install**, and remove the profile.
