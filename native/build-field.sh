#!/bin/bash
# Install a second, independent Mac app in this checkout.
set -eu
cd "$(dirname "$0")/.."
app="Film Computer Field.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" .work/swift
bash native/build-mac-core.sh
swiftc -O -swift-version 5 -parse-as-library -D FIELD -module-cache-path "$PWD/.work/swift" \
    -import-objc-header native/iPad/Core/Bridge.h \
    native/Brand.swift native/OpticalInstrument.swift native/FilmModel.swift native/ExportMetadata.swift native/ScanModel.swift native/ScanScopes.swift native/ScanPresets.swift native/ScanHistory.swift native/ScanBatch.swift native/ScanLightingGroups.swift native/ScanBatchExport.swift native/MacLibrary.swift native/EnlargerBurnOverlay.swift native/MacNativeEngine.swift native/Engine.swift native/Studio.swift native/SpectralFilters.swift native/FilterDataSheet.swift native/Concept/*.swift \
    .work/mac/libFilmComputerCore.a .work/mac/libLibRaw.a \
    -lc++ -lz \
    -framework Metal -framework Accelerate -framework Vision -framework CoreML -framework ImageIO -framework CoreGraphics \
    -o .work/Field
cp .work/Field "$contents/MacOS/Field.new"
mv "$contents/MacOS/Field.new" "$contents/MacOS/Field"
cp native/Info.plist "$contents/Info.plist"
cp .work/mac/default.metallib "$contents/Resources/default.metallib"
rm -rf "$contents/Resources/Materials"
mkdir -p "$contents/Resources/Materials"
cp .work/ipad/Materials/catalog.json .work/ipad/Materials/*.fcp "$contents/Resources/Materials/"
for f in .work/ipad/Materials/*.fcv .work/ipad/Materials/LibRaw-*.txt; do
    if [[ -f "$f" ]]; then cp "$f" "$contents/Resources/Materials/"; fi
done
plutil -replace CFBundleExecutable -string Field "$contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.filmcomputer.field "$contents/Info.plist"
for key in CFBundleName CFBundleDisplayName; do
    plutil -replace "$key" -string "Film Computer Field" "$contents/Info.plist"
done
bash native/build-icon.sh --field "$contents/Resources/Icon.icns"
printf '%s' "${FC_LAB:-}" > "$contents/Resources/FieldLab.txt"
codesign --force --sign - "$app"
codesign --verify "$app"
