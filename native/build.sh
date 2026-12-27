#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
app="Film Computer.app/Contents"
mkdir -p .work/swift "$app/MacOS" "$app/Resources"
bash native/build-faces.sh
swiftc -swift-version 5 -parse-as-library -module-cache-path "$PWD/.work/swift" \
    native/Brand.swift native/FilmModel.swift native/ScanModel.swift native/ScanScopes.swift native/ScanPresets.swift native/ScanHistory.swift native/ScanBatch.swift native/ScanLightingGroups.swift native/ScanBatchExport.swift native/MacLibrary.swift native/CropEditor.swift native/Gallery.swift native/Engine.swift native/MacBatch.swift native/MacLightingGroups.swift native/MacBatchExport.swift native/Studio.swift native/Controls.swift native/SpectralFilters.swift native/FilterDataSheet.swift native/VisualScale.swift native/ProofHistoryViews.swift native/ScanStudio.swift native/Workspace.swift \
    native/StockLab.swift native/StockFigures.swift -o .work/FilmComputer
# Swap the executable without truncating a mapped copy in an open session.
cp .work/FilmComputer "$app/MacOS/FilmComputer.new"
mv "$app/MacOS/FilmComputer.new" "$app/MacOS/FilmComputer"
cp native/Info.plist "$app/Info.plist"
bash native/prepare-variants.sh
cp .work/StockVariants.json "$app/Resources/StockVariants.json"
# A linked checkout may not sit next to the lab. Store only explicit build overrides.
printf '%s' "${FC_LAB:-}" > "$app/Resources/Lab.txt"
bash native/build-icon.sh --mac "$app/Resources/Icon.icns"
/usr/bin/codesign --force --sign - "Film Computer.app"
/usr/bin/codesign --verify "Film Computer.app"
