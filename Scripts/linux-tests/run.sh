#!/bin/bash
# Runs the package tests on Linux: bash Scripts/linux-tests/run.sh [swift test arguments]. See docs/BUILDING.md.
# Works on a copy, where small replacements stand in for Apple's modules. Left out: installing
# (Network), the revocation check (Security), the check with Apple's codesign, and iOS backups.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
kit=$(cd "$here/../../RaySignKit" && pwd)
copy="$HOME/raysign-tests"
sources="$copy/Sources"

mkdir -p "$sources"/{OpenSSL/include,CryptoKit,Security,sign-sample} "$copy/Tests"
rsync -a --delete --exclude=/RaySignKit/Install --exclude=/RaySignKit/Certificates/RevocationChecker.swift \
    --filter='P /OpenSSL' --filter='P /CryptoKit' --filter='P /Security' --filter='P /sign-sample' \
    --filter='P /RaySignKit/LinuxSupport.swift' "$kit/Sources/" "$sources/"
rsync -a --delete --exclude=InstallTests.swift "$kit/Tests/" "$copy/Tests/"
rsync -a "$here/Package.swift" "$copy/"
rsync -a "$here/CryptoKit.swift" "$sources/CryptoKit/"
rsync -a "$here/Security.swift" "$sources/Security/"
rsync -a "$here/LinuxSupport.swift" "$sources/RaySignKit/"
rsync -a "$here/sign-sample.cpp" "$sources/sign-sample/main.cpp"
ln -sfn /usr/include/openssl "$sources/OpenSSL/include/OpenSSL"
[[ -e $sources/OpenSSL/empty.c ]] || touch "$sources/OpenSSL/empty.c"
[[ -e $sources/OpenSSL/include/module.modulemap ]] || cat > "$sources/OpenSSL/include/module.modulemap" <<'MAP'
module OpenSSL { header "OpenSSL/evp.h" export * }
MAP
sed -i -E 's/\((\w+) as AnyObject\)\.isEqual\((\w+)\)/isEqualObject(\1, \2)/' "$sources/RaySignKit/Provisioning/EntitlementsResolver.swift"

cd "$copy"
# The newer build system doesn't find the tests, because setup-xtool.sh unpacks Swift without its "usr" folder.
options=(--build-system native)
swift build "${options[@]}" --build-tests
SIGN_SAMPLE="$(swift build "${options[@]}" --show-bin-path)/sign-sample"
export SIGN_SAMPLE RAYSIGN_FIXTURES="$copy/fixtures"
rm -rf "$RAYSIGN_FIXTURES"
PATH="$here/tools:$PATH" OPENSSL="$here/tools/openssl" bash "$here/../make-fixtures.sh" "$RAYSIGN_FIXTURES"
swift test "${options[@]}" --skip-build --parallel \
    --skip testAppleCodesignAcceptsTheResult --skip testStorageIsExcludedFromBackup "$@"
