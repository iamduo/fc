#!/bin/bash
# Invoked from the project root. Keep third-party measurements outside git.
set -eu
source env.sh
if ! "$PY" -c 'from filmcomputer import variants as v
import sys
sys.exit(any(not (v.PACKS / (e["revision"]+".fcv")).is_file() for e in v.records(include_replay=True)))'; then
    if [[ -x .work/e100-env/bin/python && -f .work/cameras/5294_grain.csv ]]; then
        .work/e100-env/bin/python -m research.e100.pack_variants
    elif [[ -d .work/stock-variants ]]; then
        echo "Incomplete E100 packs. Prepare the local inputs and rebuild as described in README." >&2
        exit 1
    else
        echo "Independent E100 packs absent. See README for setup. Building with installed stocks." >&2
    fi
fi
"$PY" -m filmcomputer.variants > .work/StockVariants.json
