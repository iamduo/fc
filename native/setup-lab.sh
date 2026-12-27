#!/bin/bash
# Bootstrap the local, gitignored Python environment and pinned upstream film
# profile archives under .work/lab/Proof-Map/stock-data, then verify every
# profile SHA-256 against filmcomputer/stock_versions.json.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LAB="${FC_LAB:-$ROOT/.work/lab}"
DATA="${FC_DATA:-$LAB/Proof-Map/stock-data}"
VENV="$DATA/venv"

SPEK_DIR="$DATA/spektrafilm-0.3.3"
JAN_REV="9245e7fb83e3fdf01a755369e55f25dfc1cd0e5d"
JAN_DIR="$DATA/spectral_film_lut-$JAN_REV"

mkdir -p "$DATA"

if [[ ! -d "$SPEK_DIR/src/spektrafilm/data/profiles" ]]; then
    echo "Downloading spektrafilm v0.3.3..."
    curl -fsSL "https://github.com/andreavolpato/spektrafilm/archive/refs/tags/v0.3.3.tar.gz" | tar -xz -C "$DATA"
fi

if [[ ! -d "$JAN_DIR/src/spectral_film_lut/data" ]]; then
    echo "Downloading spectral_film_lut@$JAN_REV..."
    curl -fsSL "https://github.com/JanLohse/spectral_film_lut/archive/$JAN_REV.tar.gz" | tar -xz -C "$DATA"
fi

if [[ ! -x "$VENV/bin/python3" ]]; then
    command -v uv >/dev/null 2>&1 || { echo "uv is required to build the Python 3.13.12 venv (https://docs.astral.sh/uv/)." >&2; exit 1; }
    echo "Creating Python 3.13.12 virtual environment at $VENV..."
    uv venv --python 3.13.12 "$VENV"
fi

echo "Ensuring pinned Python packages in $VENV..."
uv pip install --python "$VENV/bin/python3" \
    "colour-science==0.4.7" \
    "numpy==2.4.6" \
    "scipy==1.18.1" \
    "rawpy==0.28.0" \
    "Pillow==13.0.0" \
    "OpenImageIO==3.2.2.0" \
    "tifffile==2026.11.26" \
    "scikit-image" \
    "matplotlib" \
    "opencv-python-headless"

echo "Verifying all stock profile hashes against filmcomputer/stock_versions.json..."
cd "$ROOT"
export FC_LAB="$LAB"
export FC_DATA="$DATA"
source "$ROOT/env.sh"
"$PY" -m research.stock_versions check > /dev/null
echo "Local lab ready and verified at $DATA"
