#!/bin/bash
# Creates throwaway certificates, profiles and an IPA for the tests. Runs on the macOS runner, so no
# key is ever committed. Usage: make-fixtures.sh <output folder>
set -euo pipefail

OUT="$1"
SSL="${OPENSSL:-$(brew --prefix openssl@3)/bin/openssl}"
mkdir -p "$OUT"
cd "$OUT"

TEAM=RAYTEST001
PASSWORD=correct-horse

# --- Certificates -----------------------------------------------------------------------------
"$SSL" req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.pem -days 3650 \
  -subj "/CN=RaySign Test CA/O=RaySign Tests" \
  -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" 2>/dev/null

cat > leaf.ext <<EXT
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
EXT
echo "basicConstraints=critical,CA:FALSE" > plain.ext

leaf() { # name, team, extensions, validity arguments...
  local name="$1" team="$2" ext="$3"; shift 3
  "$SSL" req -newkey rsa:2048 -nodes -keyout "$name.key" -out "$name.csr" \
    -subj "/UID=$team/CN=Apple Development: $name ($team)/OU=$team/O=RaySign Tests/C=US" 2>/dev/null
  "$SSL" x509 -req -in "$name.csr" -CA ca.pem -CAkey ca.key -CAcreateserial -extfile "$ext" -out "$name.pem" "$@" 2>/dev/null
}
leaf valid "$TEAM" leaf.ext -days 365 &
leaf expired "$TEAM" leaf.ext -not_before 20200101000000Z -not_after 20210101000000Z &
leaf other OTHERTEAM1 leaf.ext -days 365 &
leaf nosign "$TEAM" plain.ext -days 365 &
wait
for name in valid expired other nosign; do test -s "$name.pem"; done

p12() { "$SSL" pkcs12 -export -inkey "$1.key" -in "$1.pem" -certfile ca.pem -passout "pass:$PASSWORD" -out "$2" "${@:3}"; }
p12 valid valid.p12
p12 valid legacy.p12 -legacy
PASSWORD='pàsswörd €' p12 valid accented.p12
PASSWORD='pàsswörd €' p12 valid accented-legacy.p12 -legacy
p12 expired expired.p12
p12 other other.p12
p12 nosign nosign.p12
"$SSL" pkcs12 -export -nokeys -in valid.pem -passout "pass:$PASSWORD" -out nokey.p12
"$SSL" pkcs12 -export -inkey valid.key -in valid.pem -certfile ca.pem -passout pass: -out nopassword.p12

# --- Provisioning profiles --------------------------------------------------------------------
cat > profiles.py <<'PY'
import datetime, plistlib, subprocess, sys, uuid
ssl = sys.argv[1]
now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None, microsecond=0)
def der(name): return subprocess.check_output([ssl, "x509", "-in", name + ".pem", "-outform", "DER"])
def profile(file, app_id, cert="valid", team="RAYTEST001", days=365, platform=("iOS",), devices=("00008030-000000000000001E",), extra=None, debug=True, ppq=None, age=30):
    entitlements = {
        "application-identifier": f"{team}.{app_id}",
        "com.apple.developer.team-identifier": team,
        "get-task-allow": debug,
        "keychain-access-groups": [f"{team}.*", "com.apple.token"],
        **(extra or {}),
    }
    value = {
        "AppIDName": file, "ApplicationIdentifierPrefix": [team], "CreationDate": now - datetime.timedelta(days=age),
        "Platform": list(platform), "DeveloperCertificates": [der(cert)], "Entitlements": entitlements,
        "ExpirationDate": now + datetime.timedelta(days=days), "Name": f"Test {file}", "TeamIdentifier": [team],
        "TeamName": "RaySign Tests", "TimeToLive": age + days, "UUID": str(uuid.uuid4()).upper(), "Version": 1,
    }
    if ppq is not None: value["PPQCheck"] = ppq
    if devices is not None: value["ProvisionedDevices"] = list(devices)
    with open(file + ".plist", "wb") as output: plistlib.dump(value, output)
    subprocess.check_call([ssl, "cms", "-sign", "-binary", "-nodetach", "-outform", "DER", "-signer", "valid.pem", "-inkey",
                           "valid.key", "-certfile", "ca.pem", "-in", file + ".plist", "-out", file + ".mobileprovision"])
groups = {"com.apple.security.application-groups": ["group.app.raysign.sample"]}
profile("wildcard", "*")
profile("explicit", "app.raysign.sample", extra=groups)
profile("prefix", "com.example.*")
profile("extension", "app.raysign.sample.widget")
profile("expired-profile", "*", days=-1)
profile("foreign", "*", cert="other", team="OTHERTEAM1")
profile("appstore", "*", devices=None, debug=False)
# Apple's free accounts get profiles for seven days.
profile("ppq", "*", ppq=True, age=1, days=6)
profile("ppq-explicit", "app.raysign.sample", ppq=True, age=1, days=6)
profile("ppq-paid", "*", ppq=True)
profile("ppq-paid-explicit", "app.raysign.sample", ppq=True)
profile("tvos", "*", platform=("tvOS",))
PY
python3 -I profiles.py "$SSL"

# --- Sample app -------------------------------------------------------------------------------
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
CC=(xcrun --sdk iphoneos clang -isysroot "$SDK" -miphoneos-version-min=17.0)
APP="ipa/Payload/Sample.app"
mkdir -p "$APP/Frameworks/Kit.framework" "$APP/PlugIns/Widget.appex" "$APP/en.lproj" "$APP/Empty"
echo 'int kit(void) { return 42; }' > kit.c
echo 'int kit(void); int main(void) { return kit(); }' > main.c
echo 'int loose(void) { return 1; }' > loose.c
"${CC[@]}" -arch arm64 -arch arm64e -dynamiclib kit.c -install_name @rpath/Kit.framework/Kit -o "$APP/Frameworks/Kit.framework/Kit"
"${CC[@]}" -arch arm64 -dynamiclib loose.c -install_name @rpath/libloose.dylib -o "$APP/Frameworks/libloose.dylib"
"${CC[@]}" -arch arm64 -arch arm64e main.c "$APP/Frameworks/Kit.framework/Kit" -Wl,-rpath,@executable_path/Frameworks -o "$APP/Sample"
"${CC[@]}" -arch arm64 main.c -Wl,-undefined,dynamic_lookup -o "$APP/PlugIns/Widget.appex/Widget"

cat > app.py <<'PY'
import plistlib, struct, sys, zlib
app = sys.argv[1]
def write(path, value, fmt=plistlib.FMT_BINARY):
    with open(f"{app}/{path}", "wb") as output: plistlib.dump(value, output, fmt=fmt)
base = {"CFBundleShortVersionString": "1.4.0", "CFBundleVersion": "27", "MinimumOSVersion": "17.0", "CFBundleSupportedPlatforms": ["iPhoneOS"]}
write("Info.plist", {**base, "CFBundleIdentifier": "app.raysign.sample", "CFBundleExecutable": "Sample", "CFBundleName": "Sample",
    "CFBundleDisplayName": "Ray Sample", "CFBundlePackageType": "APPL", "UISupportedDevices": ["iPhone16,1"],
    "CFBundleIcons": {"CFBundlePrimaryIcon": {"CFBundleIconFiles": ["AppIcon60x60"]}}})
write("Frameworks/Kit.framework/Info.plist", {**base, "CFBundleIdentifier": "app.raysign.kit", "CFBundleExecutable": "Kit", "CFBundleName": "Kit", "CFBundlePackageType": "FMWK"})
write("PlugIns/Widget.appex/Info.plist", {**base, "CFBundleIdentifier": "app.raysign.sample.widget", "CFBundleExecutable": "Widget",
    "CFBundleName": "Widget", "CFBundlePackageType": "XPC!", "NSExtension": {"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"}})
write("en.lproj/InfoPlist.strings", {"CFBundleDisplayName": "Localized Sample"})
open(f"{app}/PkgInfo", "w").write("APPL????")
open(f"{app}/data.txt", "w").write("sample data\n" * 5000)
size = 120
def chunk(kind, body): return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
rows = b"".join(b"\0" + bytes((232, 89 + y // 2, 12)) * size for y in range(size))
open(f"{app}/AppIcon60x60@2x.png", "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))
PY
python3 -I app.py "$APP"

cat > original.entitlements <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>application-identifier</key><string>ORIGINAL01.app.raysign.sample</string>
<key>com.apple.security.application-groups</key><array><string>group.app.raysign.sample</string></array>
<key>aps-environment</key><string>production</string>
<key>keychain-access-groups</key><array><string>ORIGINAL01.shared</string></array>
</dict></plist>
PLIST
codesign -s - -f "$APP/Frameworks/Kit.framework" "$APP/Frameworks/libloose.dylib" "$APP/PlugIns/Widget.appex" 2>/dev/null
codesign -s - -f --entitlements original.entitlements "$APP" 2>/dev/null
(cd ipa && zip -qry ../sample.ipa Payload)

cat > source.json <<'JSON'
{
  "name": "Sample Source", "subtitle": "Generated for tests", "apps": [
    {"name": "Ray Sample", "bundleIdentifier": "app.raysign.sample", "developerName": "RaySign Tests", "subtitle": "A sample app",
     "localizedDescription": "Used by the automated tests.",
     "versions": [{"version": "2.1.0", "date": "2026-12-01", "localizedDescription": "Faster start.\nFixes a crash when opening large files.", "downloadURL": "https://fixture.test/sample.ipa", "size": 48000000, "minOSVersion": "17.0"},
                  {"version": "1.4.0", "date": "2026-06-01", "downloadURL": "https://fixture.test/old.ipa", "size": 47000000}]},
    {"name": "Notes", "bundleIdentifier": "app.raysign.notes", "developerName": "RaySign Tests",
     "versions": [{"version": "3.2", "date": "2026-11-12", "downloadURL": "https://fixture.test/notes.ipa", "size": 12000000}]}
  ]
}
JSON

rm -rf ./*.key ./*.csr ./*.ext ./*.srl ./*.c profiles.py app.py ipa
echo "Fixtures ready in $OUT"
