#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
app="Film Computer.app/Contents"
mkdir -p .work/swift "$app/MacOS" "$app/Resources"
bash native/build-faces.sh
swiftc -swift-version 5 -parse-as-library -module-cache-path "$PWD/.work/swift" \
    native/Brand.swift native/FilmModel.swift native/ExportMetadata.swift native/ScanModel.swift native/ScanScopes.swift native/ScanPresets.swift native/ScanHistory.swift native/ScanBatch.swift native/ScanLightingGroups.swift native/ScanBatchExport.swift native/MacLibrary.swift native/CropEditor.swift native/Gallery.swift native/Engine.swift native/MacBatch.swift native/MacLightingGroups.swift native/MacBatchExport.swift native/Studio.swift native/Controls.swift native/SpectralFilters.swift native/FilterDataSheet.swift native/VisualScale.swift native/ProofHistoryViews.swift native/ScanStudio.swift native/Workspace.swift \
    native/StockLab.swift native/StockFigures.swift -o .work/FilmComputer
# Swap the executable without truncating a mapped copy in an open session.
cp .work/FilmComputer "$app/MacOS/FilmComputer.new"
mv "$app/MacOS/FilmComputer.new" "$app/MacOS/FilmComputer"
cp native/Info.plist "$app/Info.plist"
mkdir -p "$app/Resources/ScanGuide"
cp docs/ScanGuide/index.html docs/ScanGuide/*.jpg "$app/Resources/ScanGuide/"
bash native/prepare-variants.sh
cp .work/StockVariants.json "$app/Resources/StockVariants.json"
# A linked checkout or /Applications install may not sit next to the repo or lab.
printf '%s' "$PWD" > "$app/Resources/Root.txt"
printf '%s' "${FC_LAB:-}" > "$app/Resources/Lab.txt"
bash native/build-icon.sh --mac "$app/Resources/Icon.icns"
/usr/bin/codesign --force --sign - "Film Computer.app"
/usr/bin/codesign --verify "Film Computer.app"
if [[ "${1:-}" == "--install" ]]; then
    dest="/Applications/Film Computer.app"
    staging="/Applications/.Film Computer.app.new.$$"
    rm -rf "$staging"
    ditto "Film Computer.app" "$staging"
    xattr -dr com.apple.quarantine "$staging" 2>/dev/null || true
    rm -rf "$dest"
    mv "$staging" "$dest"
    /usr/bin/codesign --verify --deep --strict "$dest"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$dest"
    echo "Installed $dest"
fi
