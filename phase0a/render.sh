source "$(dirname "$0")/env.sh"
export NUMBA_NUM_THREADS=2
if [ ! -e private/key.json ]; then "$PY" render.py setup; fi
pids=""
for i in 0 1 2 3; do
    "$PY" render.py "$i" 4 > ".work/run-$i.log" 2>&1 &
    pids="$pids $!"
done
failed=0
for pid in $pids; do wait "$pid" || failed=1; done
exit $failed
