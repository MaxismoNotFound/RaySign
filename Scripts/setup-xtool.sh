#!/bin/bash
# Installs Swift and xtool in a fresh Ubuntu 24.04 (WSL). Run as root. See docs/BUILDING.md.
set -euo pipefail

SWIFT=6.4.4
XTOOL=1.26.0
XTOOL_SHA256=1db531d39dcc96e18d7365b990f4803b896b20bbb5c2b4c9aac4da860460f26d

export DEBIAN_FRONTEND=noninteractive
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

swift_name="swift-$SWIFT-RELEASE-ubuntu24.04.tar.gz"
swift_url="https://download.swift.org/swift-$SWIFT-release/ubuntu2404/swift-$SWIFT-RELEASE/$swift_name"
curl -fsSL "$swift_url" -o swift.tar.gz & swift_job=$!
curl -fsSL "https://github.com/xtool-org/xtool/releases/download/$XTOOL/xtool-x86_64.AppImage" -o xtool.AppImage & xtool_job=$!

apt-get update -qq
apt-get install -y -qq --no-install-recommends \
    binutils ca-certificates curl git gnupg2 libc6-dev libcurl4-openssl-dev libedit2 libgcc-13-dev \
    libncurses-dev libpython3-dev libsqlite3-0 libssl-dev libstdc++-13-dev libxml2-dev libz3-dev pkg-config \
    openssl python3 rsync tzdata unzip zip zlib1g-dev >/dev/null
wait "$swift_job"
wait "$xtool_job"

curl -fsSL "$swift_url.sig" -o swift.sig
curl -fsSL https://www.swift.org/keys/all-keys.asc | gpg --quiet --import
gpg --verify swift.sig swift.tar.gz
echo "$XTOOL_SHA256  xtool.AppImage" | sha256sum --check

mkdir -p /opt/swift
tar xzf swift.tar.gz --strip-components=2 -C /opt/swift
ln -sf /opt/swift/bin/* /usr/local/bin/

# Unpacked, so it doesn't need FUSE.
chmod +x xtool.AppImage
./xtool.AppImage --appimage-extract >/dev/null
rm -rf /opt/xtool
mv squashfs-root /opt/xtool
chmod -R a+rX /opt/xtool
printf '#!/bin/sh\nexec /opt/xtool/AppRun "$@"\n' > /usr/local/bin/xtool
chmod +x /usr/local/bin/xtool

swift --version
xtool --version
