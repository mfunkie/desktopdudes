#!/bin/sh
set -eu
dir=.build/DesktopDudes.iconset
mkdir -p "$dir"
for points in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=""
        if [ "$scale" = 2 ]; then suffix="@2x"; fi
        sips -Z "$((points * scale))" .build/icon.png \
            --out "$dir/icon_${points}x${points}$suffix.png" >/dev/null
    done
done
iconutil -c icns "$dir" -o .build/DesktopDudes.icns
