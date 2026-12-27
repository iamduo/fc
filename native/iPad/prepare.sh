#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
source env.sh
root=.work/ipad
mkdir -p "$root"
archive="$root/LibRaw-0.22.2.tar.gz"
if [[ ! -f "$archive" ]]; then
    curl -fsSL https://www.libraw.org/data/LibRaw-0.22.2.tar.gz -o "$archive.part"
    mv "$archive.part" "$archive"
fi
echo "de86b035655accff8d4010f1a221fdf50d353cb7b1422ba26f14a0db92612cfa  $archive" | shasum -a 256 -c -
tar -xzf "$archive" -C "$root"
"$PY" native/patch-libraw-gcd.py "$root/LibRaw-0.22.2"
bash native/prepare-variants.sh
"$PY" native/iPad/prepare.py "$@"
# Render the full-bleed iPad mark before compiling the asset catalog.
icons="$root/Assets.xcassets/AppIcon.appiconset"
mkdir -p "$icons"
bash native/build-icon.sh --ipad "$icons/FilmComputer.png"
cat > "$icons/Contents.json" <<'JSON'
{
  "images": [
    {"filename":"FilmComputer.png","idiom":"universal","platform":"ios","size":"1024x1024"}
  ],
  "info":{"author":"xcode","version":1}
}
JSON
if [[ -n "${FC_DEVELOPMENT_TEAM:-}" ]]; then
    printf 'settings:\n  base:\n    DEVELOPMENT_TEAM: "%s"\n' "$FC_DEVELOPMENT_TEAM" > "$root/Signing.yml"
fi
xcodegen generate --spec native/iPad/project.yml
