#!/bin/sh
# Project-local Apple Silicon toolchain. Extract only the compiler and standard library.
set -eu
cd "$(dirname "$0")/.."
version=0.0.24
sha=092cfc0b1a1b47b59e237d0ccf419a0c39ccc57e2f88b348fea947490574fac7
if [ "$(uname -sm)" != "Darwin arm64" ]; then
    echo "DesktopDudes requires macOS on Apple Silicon." >&2
    exit 1
fi
mkdir -p .build/toolchain
archive=.build/blood-$version.tar.gz
if [ ! -f "$archive" ]; then
    curl -fsSL --retry 2 "https://github.com/anomalyco/blood/releases/download/v$version/blood-$version-macos-arm64.tar.gz" -o "$archive.part"
    mv "$archive.part" "$archive"
fi
echo "$sha  $archive" | shasum -a 256 -c -
tar -xzf "$archive" -C .build/toolchain blood std-store
.build/toolchain/blood --version
