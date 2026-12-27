#!/bin/bash
# Builds an unsigned IPA with xtool: bash Scripts/xtool-build.sh [debug|release]. See docs/BUILDING.md.
# Works on a copy on the Linux disk, because Windows folders are several times slower from WSL.
set -euo pipefail

configuration=${1:-release}
[[ $configuration == debug || $configuration == release ]] || { echo "Use debug or release." >&2; exit 2; }
project=$(cd "$(dirname "$0")/.." && pwd)
copy="$HOME/raysign-$configuration"

# xtool 1.x records the minimum iOS version as the SDK version, and iOS then turns Liquid Glass off.
# This corrects the linker's argument. Fixed in xtool 2: https://github.com/xtool-org/xtool/issues/351
sdk_root="$HOME/.swiftpm/swift-sdks/darwin.artifactbundle"
sdk=$(basename "$sdk_root"/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS[0-9]*.sdk .sdk)
sdk=${sdk#iPhoneOS}
linker="$sdk_root/toolset/bin/ld64.lld"
(
    flock 9
    if ! grep -q RAYSIGN_SDK "$linker"; then
        awk -v sdk="$sdk" '/^exec .*orig\/ld64\.lld/ {
            print "RAYSIGN_SDK=" sdk "; before2=; before1="
            print "for argument do"
            print "    shift"
            print "    value=$argument"
            print "    [ \"$before2\" = ios ] && [ \"$argument\" = \"$before1\" ] && value=$RAYSIGN_SDK"
            print "    set -- \"$@\" \"$value\"; before2=$before1; before1=$argument"
            print "done"
        } { print }' "$linker" > "$linker.new"
        chmod +x "$linker.new"
        mv "$linker.new" "$linker"
    fi
) 9> "$HOME/.raysign-linker.lock"

mkdir -p "$copy" "$project/xtool"
rsync -a --delete --include='/App/***' --include='/RaySignKit/***' --include=/Package.swift --include=/xtool.yml \
    --filter='P /.build' --filter='P /xtool' --filter='P /Package.resolved' --filter='P /.bsp' --exclude='*' "$project/" "$copy/"
cd "$copy"
xtool dev build --ipa --configuration "$configuration"

unzip -qop xtool/RaySign.ipa Payload/RaySign.app/RaySign > "$copy/xtool/binary"
built=$(llvm-objdump --macho --private-headers "$copy/xtool/binary" | awk '$1 == "sdk" && !sdk { sdk = $2 } END { print sdk }')
[[ $built == "$sdk" ]] || { echo "The app was linked for SDK $built instead of $sdk." >&2; exit 1; }
cp xtool/RaySign.ipa "$project/xtool/RaySign-$configuration.ipa"
echo "Copied to xtool/RaySign-$configuration.ipa, built with the iOS $sdk SDK"
