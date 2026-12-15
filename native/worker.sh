#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
source env.sh
test -x "$PY" || { echo "Research Python is missing. Please check FC_PYTHON." >&2; exit 69; }
exec "$PY" -m filmcomputer.worker
