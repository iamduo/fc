source "$(dirname "$0")/env.sh"
"$PY" inputs.py
"$PY" -u decode.py
