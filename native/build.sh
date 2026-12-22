#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
bundle="Film Computer.app"
flags=(-swift-version 5)
if [[ "${1:-}" == --inside-film ]]; then
    bundle="Inside Film.app"
    flags+=(-D INSIDE_FILM)
else
    bash native/build-faces.sh
fi
app="$bundle/Contents"
mkdir -p .work/swift "$app/MacOS" "$app/Resources"
( source env.sh; "$PY" native/inside_film.py "$app/Resources/InsideFilm" )
swiftc "${flags[@]}" -parse-as-library -module-cache-path "$PWD/.work/swift" \
    native/FilmModel.swift native/MacLibrary.swift native/CropEditor.swift native/Gallery.swift native/Engine.swift native/Studio.swift native/Controls.swift native/SpectralFilters.swift native/FilterDataSheet.swift native/VisualScale.swift native/Workspace.swift \
    native/StockLab.swift native/StockFigures.swift native/InsideFilm.swift -o .work/FilmComputer
# Swap the executable without truncating a mapped copy in an open session.
cp .work/FilmComputer "$app/MacOS/FilmComputer.new"
mv "$app/MacOS/FilmComputer.new" "$app/MacOS/FilmComputer"
cp native/Info.plist "$app/Info.plist"
if [[ "${1:-}" == --inside-film ]]; then
    plutil -replace CFBundleIdentifier -string local.filmcomputer.inside "$app/Info.plist"
    plutil -replace CFBundleName -string "Inside Film" "$app/Info.plist"
    plutil -replace CFBundleDisplayName -string "Inside Film" "$app/Info.plist"
    plutil -remove NSDocumentsFolderUsageDescription "$app/Info.plist"
fi
# A linked checkout may not sit next to the lab. Store only explicit build overrides.
printf '%s' "${FC_LAB:-}" > "$app/Resources/Lab.txt"
icons=.work/FilmComputer.iconset
mkdir -p "$icons"
xcrun --sdk macosx swift native/iPad/Icon.swift .work/Icon-Mac.png --mac
for size in 16 32 128 256 512; do
    sips -Z "$size" .work/Icon-Mac.png --out "$icons/icon_${size}x${size}.png" >/dev/null
    sips -Z "$((size * 2))" .work/Icon-Mac.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Resources/Icon.icns"
/usr/bin/codesign --force --sign - "$bundle"
/usr/bin/codesign --verify "$bundle"
