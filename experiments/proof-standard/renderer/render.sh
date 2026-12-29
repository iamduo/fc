#!/bin/bash
# From the repository root after native/iPad/prepare.sh and native/build-mac-core.sh:
#   bash experiments/proof-standard/renderer/render.sh [--check-only] [output-directory]
# The default destination is .work/render. Use an empty directory for a fresh run.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
cd "$here/../../.."
check=""
if [[ "${1:-}" == "--check-only" ]]; then
    check=--check-only
    shift
fi
if (( $# > 1 )); then
    echo "Usage: bash render.sh [--check-only] [output-directory]" >&2
    exit 2
fi
out="${1:-.work/render}"
build=.work/proof-renderer
export FC_ROOT="$PWD" FC_MATERIALS="$PWD/.work/ipad/Materials"
if [[ ! -f "$FC_MATERIALS/catalog.json" || ! -f .work/mac/libFilmComputerCore.a || ! -f .work/mac/libLibRaw.a ]]; then
    echo "Run bash native/iPad/prepare.sh and bash native/build-mac-core.sh first." >&2
    exit 1
fi

mkdir -p "$build/swift"
if [[ -z "$check" ]]; then
    mkdir -p "$out"
    if [[ -n "$(ls -A "$out")" ]]; then
        echo "Choose an empty output directory or use --check-only." >&2
        exit 1
    fi
    sips -s format png experiments/light-path/coast.webp --out "$out/0.png"
    swift -module-cache-path "$build/swift" "$here/Roll.swift" "$here/../roll.jpg" "$out"
fi

# SCALE_TEST disables the usual app entry point. The generator uses the same
# NativeMacEngine, JPEG encoder and recipe writer as File > Export.
sources=()
for file in native/*.swift; do
    if [[ "$file" != native/Faces.swift ]]; then sources+=("$file"); fi
done
swiftc -parse-as-library -swift-version 5 -D SCALE_TEST -module-cache-path "$build/swift" \
    -import-objc-header native/iPad/Core/Bridge.h "${sources[@]}" "$here/Generate.swift" \
    .work/mac/libFilmComputerCore.a .work/mac/libLibRaw.a -lc++ -lz \
    -framework Metal -framework Accelerate -framework Vision -framework CoreML \
    -framework ImageIO -framework CoreGraphics -o "$build/Generate"

# Keep the opening scene directly in the destination. The nine roll frames
# have matching numbered subdirectories. Each input retains its exact bytes.
"$build/Generate" "$out/0.png" "$out" ${check:+"$check"}
for i in {1..9}; do
    "$build/Generate" "$out/$i.png" "$out/$i" ${check:+"$check"}
done
