#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
source env.sh
export FC_DETECTOR="${FC_DETECTOR:-cascade}"
"$PY" native/iPad/prepare.py "$@"
xcodegen generate --spec native/iPad/project.yml
