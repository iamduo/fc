#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mode="$1"
destination="$2"
name="Icon-${mode#--}"
renderer=".work/$name-render"
mkdir -p .work/swift
xcrun --sdk macosx swiftc -parse-as-library -module-cache-path "$PWD/.work/swift" \
    native/Brand.swift native/iPad/Icon.swift -o "$renderer"
if [[ "$mode" == "--ipad" ]]; then
    "$renderer" "$destination"
    exit
fi
png=".work/$name.png"
icons=".work/$name.iconset"
mkdir -p "$icons"
"$renderer" "$png" "$mode"
for size in 16 32 128 256 512; do
    sips -Z "$size" "$png" --out "$icons/icon_${size}x${size}.png" >/dev/null
    sips -Z "$((size * 2))" "$png" --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$destination"
