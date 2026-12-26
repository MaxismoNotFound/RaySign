#!/bin/bash
# Archives and exports a signed IPA. Runs only in GitHub Actions, with the signing secrets in the environment.
# Usage: signed-build.sh <output folder>
set -euo pipefail

OUT="$1"
WORK="$(mktemp -d)"
KEYCHAIN="$WORK/build.keychain-db"
cleanup() { security delete-keychain "$KEYCHAIN" 2>/dev/null || true; rm -rf "$WORK"; }
trap cleanup EXIT

printf %s "$SIGNING_CERTIFICATE_P12" | base64 --decode > "$WORK/certificate.p12"
printf %s "$PROVISIONING_PROFILE" | base64 --decode > "$WORK/profile.mobileprovision"

# A throwaway keychain, so the runner's own one is never touched.
KEYCHAIN_PASSWORD="$(uuidgen)"
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -lut 3600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security import "$WORK/certificate.p12" -k "$KEYCHAIN" -P "$SIGNING_CERTIFICATE_PASSWORD" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
security list-keychains -d user -s "$KEYCHAIN" login.keychain-db

security cms -D -i "$WORK/profile.mobileprovision" > "$WORK/profile.plist"
field() { /usr/libexec/PlistBuddy -c "Print $1" "$WORK/profile.plist" 2>/dev/null; }
UUID="$(field :UUID)"
TEAM="$(field :TeamIdentifier:0)"
APP_ID="$(field :Entitlements:application-identifier)"
BUNDLE_ID="${APP_ID#*.}"
case "$BUNDLE_ID" in
  '*') BUNDLE_ID=app.raysign.RaySign ;;
  *'*') BUNDLE_ID="${BUNDLE_ID%\*}RaySign" ;;
esac
if [ "$(field :ProvisionsAllDevices)" = true ]; then METHOD=enterprise
elif ! field :ProvisionedDevices >/dev/null; then METHOD=app-store-connect
elif [ "$(field :Entitlements:get-task-allow)" = true ]; then METHOD=debugging
else METHOD=release-testing
fi
echo "Export method: $METHOD"

PROFILES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$PROFILES"
cp "$WORK/profile.mobileprovision" "$PROFILES/$UUID.mobileprovision"

IDENTITY="$(security find-identity -v -p codesigning "$KEYCHAIN" | awk 'NR==1 {print $2}')"
if [ -z "$IDENTITY" ]; then echo "::error::The certificate in SIGNING_CERTIFICATE_P12 isn't valid for code signing."; exit 1; fi

xcodebuild archive -project RaySign.xcodeproj -scheme RaySign -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$WORK/RaySign.xcarchive" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" OTHER_CODE_SIGN_FLAGS="--keychain $KEYCHAIN" \
  RAYSIGN_TEAM="$TEAM" RAYSIGN_PROFILE="$UUID" RAYSIGN_BUNDLE_ID="$BUNDLE_ID"

cat > "$WORK/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>$METHOD</string>
<key>signingStyle</key><string>manual</string>
<key>teamID</key><string>$TEAM</string>
<key>provisioningProfiles</key><dict><key>$BUNDLE_ID</key><string>$UUID</string></dict>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$WORK/RaySign.xcarchive" -exportOptionsPlist "$WORK/export.plist" -exportPath "$OUT"
