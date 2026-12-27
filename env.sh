# Source with bash from this project or its parent.
export FC_HOME="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "${FC_LAB:-}" ]]; then
    if [[ -d "$FC_HOME/.work/lab/Proof-Map/stock-data" ]]; then
        export FC_LAB="$FC_HOME/.work/lab"
    elif [[ -d "$FC_HOME/../pocketlab/.pocketlab-local/Proof-Map/stock-data" ]]; then
        export FC_LAB="$FC_HOME/../pocketlab/.pocketlab-local"
    else
        export FC_LAB="$FC_HOME/.work/lab"
    fi
fi
export FC_DATA="${FC_DATA:-$FC_LAB/Proof-Map/stock-data}"
export PY="${FC_PYTHON:-$FC_DATA/venv/bin/python3}"
export MPLCONFIGDIR="$FC_HOME/.work/mpl" NUMBA_CACHE_DIR="$FC_HOME/.work/numba"
export PYTHONDONTWRITEBYTECODE=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 NUMBA_NUM_THREADS=4
export PYTHONPATH="$FC_HOME${PYTHONPATH:+:$PYTHONPATH}"
