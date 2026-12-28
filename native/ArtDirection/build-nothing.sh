#!/bin/bash
# Build the standalone "Film Computer (1).app" (Nothing Art Direction prototype)
# running in-process on the real native C++17 / Metal / LibRaw core.
set -euo pipefail
cd "$(dirname "$0")/../.."

app="Film Computer (1).app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" .work/swift

# Ensure native core & sample photograph exist
if [[ ! -f .work/mac/libFilmComputerCore.a || ! -f .work/mac/default.metallib ]]; then
    bash native/build-mac-core.sh
fi
if [[ ! -f .work/SampleCoast.png ]]; then
    sips -s format png experiments/light-path/coast.webp --out .work/SampleCoast.png >/dev/null
fi

swiftc -swift-version 5 -parse-as-library -module-cache-path "$PWD/.work/swift" \
    -import-objc-header native/iPad/Core/Bridge.h \
    native/Brand.swift native/FilmModel.swift native/ExportMetadata.swift \
    native/ScanModel.swift native/ScanScopes.swift native/ScanPresets.swift \
    native/ScanHistory.swift native/ScanBatch.swift native/ScanLightingGroups.swift \
    native/ScanBatchExport.swift native/MacLibrary.swift native/CropEditor.swift \
    native/MacNativeEngine.swift native/Engine.swift native/Studio.swift \
    native/SpectralFilters.swift native/FilterDataSheet.swift native/VisualScale.swift \
    native/ArtDirection/Shared/ArtShared.swift \
    native/ArtDirection/Nothing/NdotMatrix.swift \
    native/ArtDirection/Nothing/NothingTokens.swift \
    native/ArtDirection/Nothing/NothingGlyphs.swift \
    native/ArtDirection/Nothing/NothingCartridge.swift \
    native/ArtDirection/Nothing/NothingSpec.swift \
    native/ArtDirection/Nothing/NothingApp.swift \
    .work/mac/libFilmComputerCore.a .work/mac/libLibRaw.a \
    -lc++ -lz \
    -framework Metal -framework Accelerate -framework Vision -framework CoreML -framework ImageIO -framework CoreGraphics \
    -o .work/FilmComputerNothing

cp .work/FilmComputerNothing "$contents/MacOS/FilmComputerNothing.new"
mv "$contents/MacOS/FilmComputerNothing.new" "$contents/MacOS/FilmComputerNothing"
cp native/Info.plist "$contents/Info.plist"
cp .work/mac/default.metallib "$contents/Resources/default.metallib"
cp .work/SampleCoast.png "$contents/Resources/SampleCoast.png"

rm -rf "$contents/Resources/Materials"
mkdir -p "$contents/Resources/Materials"
cp .work/ipad/Materials/catalog.json .work/ipad/Materials/*.fcp "$contents/Resources/Materials/"
for f in .work/ipad/Materials/*.fcv .work/ipad/Materials/LibRaw-*.txt; do
    if [[ -f "$f" ]]; then cp "$f" "$contents/Resources/Materials/"; fi
done

plutil -replace CFBundleExecutable -string FilmComputerNothing "$contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.filmcomputer.nothing "$contents/Info.plist"
for key in CFBundleName CFBundleDisplayName; do
    plutil -replace "$key" -string "Film Computer (1)" "$contents/Info.plist"
done

# Render custom Nothing dot-matrix app icon
xcrun --sdk macosx swiftc -parse-as-library -module-cache-path "$PWD/.work/swift" \
    native/ArtDirection/IconRenderer.swift -o .work/art-icon-render
.work/art-icon-render .work/Icon-nothing.png --nothing
icons=".work/Icon-nothing.iconset"
rm -rf "$icons" && mkdir -p "$icons"
for size in 16 32 128 256 512; do
    sips -Z "$size" .work/Icon-nothing.png --out "$icons/icon_${size}x${size}.png" >/dev/null
    sips -Z "$((size * 2))" .work/Icon-nothing.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$contents/Resources/Icon.icns"

/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify "$app"
echo "Built $PWD/$app"
