#!/bin/bash
# Install a second, independent Mac app in this checkout.
set -eu
cd "$(dirname "$0")/.."
source env.sh
app="Film Computer Field.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" .work/swift
bash native/build-faces.sh
swiftc -swift-version 5 -parse-as-library -D FIELD -module-cache-path "$PWD/.work/swift" \
    native/Brand.swift native/FilmModel.swift native/ScanModel.swift native/ScanScopes.swift native/ScanPresets.swift native/ScanHistory.swift native/ScanBatch.swift native/ScanLightingGroups.swift native/ScanBatchExport.swift native/MacLibrary.swift native/Engine.swift native/Studio.swift native/SpectralFilters.swift native/FilterDataSheet.swift native/Concept/*.swift -o .work/Field
cp .work/Field "$contents/MacOS/Field.new"
mv "$contents/MacOS/Field.new" "$contents/MacOS/Field"
cp native/Info.plist "$contents/Info.plist"
plutil -replace CFBundleExecutable -string Field "$contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.filmcomputer.field "$contents/Info.plist"
for key in CFBundleName CFBundleDisplayName; do
    plutil -replace "$key" -string "Film Computer Field" "$contents/Info.plist"
done
bash native/build-icon.sh --field "$contents/Resources/Icon.icns"
# A linked checkout can be far from the lab. Keep its location local to the build.
printf '%s' "$FC_LAB" > "$contents/Resources/FieldLab.txt"
codesign --force --sign - "$app"
codesign --verify "$app"
