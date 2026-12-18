#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ANDROID_DIR="$ROOT/android"
IPAD_WORK="$ROOT/.work/ipad"
ASSETS_DIR="$ANDROID_DIR/app/src/main/assets/Materials"

cd "$ROOT"

# 1. Ensure LibRaw 0.22.2 source is present (shared with iPad under ignored .work/ipad).
if [[ ! -d "$IPAD_WORK/LibRaw-0.22.2/src" ]]; then
    mkdir -p "$IPAD_WORK"
    archive="$IPAD_WORK/LibRaw-0.22.2.tar.gz"
    if [[ ! -f "$archive" ]]; then
        curl -fsSL https://www.libraw.org/data/LibRaw-0.22.2.tar.gz -o "$archive.part"
        mv "$archive.part" "$archive"
    fi
    echo "de86b035655accff8d4010f1a221fdf50d353cb7b1422ba26f14a0db92612cfa  $archive" | shasum -a 256 -c -
    tar -xzf "$archive" -C "$IPAD_WORK"
fi

# 2. Ensure packed spectral calibration Materials (.fcp + catalog.json) are present.
if [[ ! -f "$IPAD_WORK/Materials/catalog.json" ]]; then
    echo "Packing spectral calibration Materials via native/iPad/prepare.py..."
    source "$ROOT/env.sh"
    "$PY" "$ROOT/native/iPad/prepare.py" "$@"
fi

# 3. Mirror Materials into gitignored android/app/src/main/assets/Materials (hardlink if possible).
rm -rf "$ASSETS_DIR"
mkdir -p "$ASSETS_DIR"
for f in "$IPAD_WORK/Materials"/*; do
    [[ -f "$f" ]] || continue
    base="$(basename "$f")"
    # Skip bundled example photos unless explicitly requested via FC_ANDROID_INCLUDE_EXAMPLES=1
    if [[ "$base" == example-* && "${FC_ANDROID_INCLUDE_EXAMPLES:-0}" != "1" ]]; then
        continue
    fi
    ln "$f" "$ASSETS_DIR/$base" 2>/dev/null || cp "$f" "$ASSETS_DIR/$base"
done

# 4. Write gitignored local.properties if missing.
if [[ ! -f "$ANDROID_DIR/local.properties" ]]; then
    SDK_DIR="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}"
    if [[ -d "$SDK_DIR" ]]; then
        printf 'sdk.dir=%s\n' "$SDK_DIR" > "$ANDROID_DIR/local.properties"
        echo "Wrote android/local.properties -> $SDK_DIR"
    fi
fi

echo "Android materials prepared ($(ls -1 "$ASSETS_DIR" | wc -l | tr -d ' ') files)."
