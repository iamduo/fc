set -eu
cd "$(dirname "${BASH_SOURCE[0]}")"
export LC_ALL=en_US.UTF-8
export LAB_ROOT="${LAB_ROOT:-$(cd ../../pocketlab && pwd)}"
export DB="$LAB_ROOT/.pocketlab-local/Proof-Map/stock-data"
export PYTHONPATH="$DB/spektrafilm-0.3.3/src"
export PYTHONDONTWRITEBYTECODE=1
export PY="${BENCH_PYTHON:-$DB/venv/bin/python3}"
export NUMBA_CACHE_DIR="$PWD/.work/numba" MPLCONFIGDIR="$PWD/.work/mpl" NUMBA_NUM_THREADS=5
export OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
mkdir -p .work/{mpl,numba,modules,linear} private Review/images
