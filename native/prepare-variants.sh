#!/bin/bash
# Invoked from the project root. Keep third-party measurements outside git.
set -eu
source env.sh
if [[ ! -d .work/stock-variants ]]; then
    if [[ -x .work/e100-env/bin/python && -f .work/cameras/5294_grain.csv ]]; then
        .work/e100-env/bin/python -m research.e100.pack_variants
    else
        echo "Independent E100 packs absent. See README for setup. Building with installed stocks." >&2
    fi
fi
"$PY" -m filmcomputer.variants > .work/StockVariants.json
