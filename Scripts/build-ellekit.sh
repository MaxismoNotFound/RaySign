#!/bin/bash
# Builds App/Resources/ElleKit/CydiaSubstrate.framework from ElleKit's source: bash Scripts/build-ellekit.sh
# Only needed to update ElleKit. The result is in the repository, so other builds don't need the source.
set -euo pipefail

commit=1017a0d09606ea49ba8bc4d6cccc530d372e640e # 1.2 with its fixes for Swift packages
project=$(cd "$(dirname "$0")/.." && pwd)
source="$HOME/raysign-ellekit"
framework="$project/App/Resources/ElleKit/CydiaSubstrate.framework"

mkdir -p "$source"
cd "$source"
git init -q
git fetch -q --depth 1 https://github.com/tealbathingsuit/ellekit.git "$commit"
git checkout -qf FETCH_HEAD

# Tweaks look for Substrate, so ElleKit takes its name. The package itself describes a static library.
sed -i -e '0,/    products: \[/s//    platforms: [.iOS(.v15)],\n    products: [/' \
    -e '0,/            targets: \["ellekit"\]/s//            type: .dynamic,\n            targets: ["ellekit"]/' Package.swift
# The newer build system doesn't find the iOS platform here.
swift build --build-system native --swift-sdk arm64-apple-ios --configuration release --product ellekit \
    -Xlinker -install_name -Xlinker @rpath/CydiaSubstrate.framework/CydiaSubstrate -Xlinker -x

binary=.build/arm64-apple-ios/release/libellekit.dylib
llvm-nm --defined-only --extern-only "$binary" | grep ' _MSHookMessageEx$' > /dev/null || { echo "The library lacks Substrate's functions." >&2; exit 1; }
mkdir -p "$framework"
cp "$binary" "$framework/CydiaSubstrate"
cp LICENSE "$project/App/Resources/Licenses/ElleKit.txt"
ls -l "$framework"
