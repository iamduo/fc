#!/bin/bash
# Build the shared native C++17 / Objective-C++ / Metal / LibRaw core library for macOS.
# Outputs:
#   .work/mac/libLibRaw.a
#   .work/mac/libFilmComputerCore.a
#   .work/mac/default.metallib
set -euo pipefail
cd "$(dirname "$0")/.."

MAC_WORK="$PWD/.work/mac"
LIBRAW_DIR="$PWD/.work/ipad/LibRaw-0.22.2"
MATERIALS_DIR="$PWD/.work/ipad/Materials"
CORE_DIR="$PWD/native/iPad/Core"
mkdir -p "$MAC_WORK/obj/libraw" "$MAC_WORK/obj/core"

# 1. Ensure LibRaw 0.22.2 is present (reusing shared archive from .work/ipad).
if [[ ! -d "$LIBRAW_DIR/src" ]]; then
    mkdir -p "$PWD/.work/ipad"
    archive="$PWD/.work/ipad/LibRaw-0.22.2.tar.gz"
    if [[ ! -f "$archive" ]]; then
        curl -fsSL https://www.libraw.org/data/LibRaw-0.22.2.tar.gz -o "$archive.part"
        mv "$archive.part" "$archive"
    fi
    echo "de86b035655accff8d4010f1a221fdf50d353cb7b1422ba26f14a0db92612cfa  $archive" | shasum -a 256 -c -
    tar -xzf "$archive" -C "$PWD/.work/ipad"
fi

# 2. Ensure packed .fcp Materials exist (only invokes Python if catalog.json is missing).
if [[ ! -f "$MATERIALS_DIR/catalog.json" || "${1:-}" == "--repack" ]]; then
    source env.sh
    bash native/prepare-variants.sh
    "$PY" native/iPad/prepare.py
fi

SDK="$(xcrun --sdk macosx --show-sdk-path)"
ARCH="$(uname -m)"
NCPU="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"

# 3. Incrementally build libLibRaw.a
LIBRAW_LIB="$MAC_WORK/libLibRaw.a"
if [[ ! -f "$LIBRAW_LIB" ]]; then
    echo "Compiling LibRaw 0.22.2 for macOS ($ARCH)..."
    objs=()
    pids=()
    while IFS= read -r -d '' src; do
        rel="${src#$LIBRAW_DIR/src/}"
        obj="$MAC_WORK/obj/libraw/${rel//\//_}.o"
        objs+=("$obj")
        if [[ ! -f "$obj" || "$src" -nt "$obj" ]]; then
            clang++ -std=c++17 -O3 -fno-math-errno -DUSE_ZLIB -w \
                -arch "$ARCH" -isysroot "$SDK" -mmacosx-version-min=14.0 \
                -I"$LIBRAW_DIR" -c "$src" -o "$obj" &
            pids+=($!)
            if (( ${#pids[@]} >= NCPU )); then
                wait "${pids[0]}"
                pids=("${pids[@]:1}")
            fi
        fi
    done < <(find "$LIBRAW_DIR/src" -name '*.cpp' ! -name '*_ph.cpp' -print0 | sort -z)
    for pid in ${pids[@]+"${pids[@]}"}; do wait "$pid"; done
    rm -f "$LIBRAW_LIB"
    ar rcs "$LIBRAW_LIB" "${objs[@]}"
fi

# 4. Incrementally build libFilmComputerCore.a
CORE_LIB="$MAC_WORK/libFilmComputerCore.a"
CORE_HEADERS=(
    "$CORE_DIR/Bridge.h"
    "$CORE_DIR/Material.hpp"
    "$CORE_DIR/ThreadPool.hpp"
    "$CORE_DIR/OpticalLabCore.hpp"
    "$CORE_DIR/Scene.hpp"
    "$CORE_DIR/Draft.hpp"
    "$CORE_DIR/Framing.hpp"
    "$CORE_DIR/Preview.h"
    "$PWD/filmcomputer/fast_kernel.cpp"
    "$PWD/filmcomputer/negative_fidelity_kernel.cpp"
    "$PWD/filmcomputer/ScanKernel.hpp"
    "$PWD/filmcomputer/ScanIndependent.hpp"
    "$PWD/filmcomputer/Independent.hpp"
    "$PWD/filmcomputer/IndependentGrain.hpp"
    "$PWD/filmcomputer/Highlight15D.hpp"
    "$PWD/filmcomputer/PartialHighlight.hpp"
    "$PWD/filmcomputer/BayerChromaClean.hpp"
    "$PWD/filmcomputer/RawDenoise.hpp"
)

newest_header=0
for h in "${CORE_HEADERS[@]}"; do
    if [[ -f "$h" ]]; then
        ts=$(stat -f %m "$h")
        if (( ts > newest_header )); then newest_header=$ts; fi
    fi
done

CORE_SOURCES=(
    "$CORE_DIR/Input.cpp"
    "$CORE_DIR/Render.cpp"
    "$CORE_DIR/Lab.cpp"
    "$CORE_DIR/Scan.cpp"
    "$CORE_DIR/Independent.cpp"
    "$CORE_DIR/Tiff.mm"
    "$CORE_DIR/Preview.mm"
    "$CORE_DIR/ExportIO.mm"
)

core_objs=()
core_rebuilt=0
pids=()
for src in "${CORE_SOURCES[@]}"; do
    base="$(basename "$src")"
    obj="$MAC_WORK/obj/core/${base}.o"
    core_objs+=("$obj")
    src_ts=$(stat -f %m "$src")
    obj_ts=0
    if [[ -f "$obj" ]]; then obj_ts=$(stat -f %m "$obj"); fi
    if (( src_ts > obj_ts || newest_header > obj_ts )); then
        core_rebuilt=1
        extra_flags=()
        if [[ "$src" == *.mm ]]; then
            extra_flags=(-fobjc-arc)
        fi
        clang++ -std=c++17 -O3 -fno-math-errno -DUSE_ZLIB ${extra_flags[@]+"${extra_flags[@]}"} \
            -arch "$ARCH" -isysroot "$SDK" -mmacosx-version-min=14.0 \
            -I"$LIBRAW_DIR" -I"$CORE_DIR" -c "$src" -o "$obj" &
        pids+=($!)
    fi
done
for pid in ${pids[@]+"${pids[@]}"}; do wait "$pid"; done

if (( core_rebuilt == 1 )) || [[ ! -f "$CORE_LIB" ]]; then
    rm -f "$CORE_LIB"
    ar rcs "$CORE_LIB" "${core_objs[@]}"
fi

# 5. Compile Preview.metal -> default.metallib
METALLIB="$MAC_WORK/default.metallib"
METAL_SRC="$CORE_DIR/Preview.metal"
PREVIEW_H="$CORE_DIR/Preview.h"
if [[ ! -f "$METALLIB" || "$METAL_SRC" -nt "$METALLIB" || "$PREVIEW_H" -nt "$METALLIB" ]]; then
    xcrun -sdk macosx metal -fno-fast-math -I"$CORE_DIR" -c "$METAL_SRC" -o "$MAC_WORK/Preview.air"
    xcrun -sdk macosx metallib "$MAC_WORK/Preview.air" -o "$METALLIB"
    rm -f "$MAC_WORK/Preview.air"
fi

echo "Native macOS core ready: $CORE_LIB + $LIBRAW_LIB + $METALLIB"
