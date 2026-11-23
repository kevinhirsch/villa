#!/usr/bin/env bash
# From an upstream checkout with the benchmark tools built in ./build: the README's own sequence on the repo's FULL
# render case and an EMPTY cache: `benchmarks/prefetch.sh render_tifxyz`, then the cached run. Usage: prefetch_full.sh CACHE_DIR
# The manifest is the repo's, with three changes: the cache folder, no saved-results comparison, and a 6 GB chunk
# cache in place of 16 GB (the hosted runner has 16 GB of memory). Prints each step's exit status; never fails the job.
set -uo pipefail
ROOT="$PWD"; CACHE="$1"; CFG="$ROOT/prefetch-full.json"; BENCH="$ROOT/build/bin/bench_render_tifxyz"; CASE=w028-037-center-quarter
rm -rf "${CACHE:?}"; mkdir -p "$CACHE"
export TMPDIR="$ROOT/work-$(basename "$CACHE")"; rm -rf "${TMPDIR:?}"; mkdir -p "$TMPDIR"
df -h "$CACHE" | tail -1 | awk '{print "free disk where the cache lives: " $4}'; free -g | awk '/Mem:/{print "memory: " $2 " GB"}'; nproc
python3 - "$ROOT/volume-cartographer/benchmarks/benchmarks.json" "$CFG" "$CACHE" <<'PY'
import json, sys
src, dst, cache = sys.argv[1:4]
c = json.load(open(src)); c["cache"] = cache
for k in ("csv", "results", "baseline"): c.pop(k, None)
c["defaults"]["cache_gb"] = 6
json.dump(c, open(dst, "w"), indent=1)
print("case:", json.dumps(c["benchmarks"]["render_tifxyz"][0]))
PY
cd "$ROOT/volume-cartographer/benchmarks"
show() { tr '\r' '\n' | grep -v 'tiles/s' | grep -E '^Error|^== |bench_render_tifxyz:|out_mean|out_images|cpu_ms|wall_ms|prefetch:' | cut -c1-300; }
echo "# 1. benchmarks/prefetch.sh render_tifxyz (online, empty cache)"
CONFIG="$CFG" BUILD="$ROOT/build" bash ./prefetch.sh render_tifxyz 2>&1 | show; echo "exit status ${PIPESTATUS[0]}"
echo "cache after prefetch: $(du -sh "$CACHE" | cut -f1); pyramid level documents cached: $(find "$CACHE" -name .zarray -o -name zarr.json | wc -l)"
echo "# 2. cached run: bench_render_tifxyz --case $CASE"
"$BENCH" --config "$CFG" --case "$CASE" 2>&1 | show; echo "exit status ${PIPESTATUS[0]}"
rm -rf "${CACHE:?}"
exit 0
