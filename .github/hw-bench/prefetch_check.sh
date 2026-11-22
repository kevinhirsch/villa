#!/usr/bin/env bash
# From an upstream checkout with the benchmark tools built in ./build: prefetch a small crop of the repo's render
# case into an EMPTY cache (online), then run it from the cache. Usage: prefetch_check.sh CACHE_DIR
# Prints each step's exit status; never fails the job itself, so both steps are always shown.
set -uo pipefail
ROOT="$PWD"; CACHE="$1"; CFG="$ROOT/prefetch-check.json"; BENCH="$ROOT/build/bin/bench_render_tifxyz"; CASE=w028-037-center-quarter
rm -rf "${CACHE:?}"; mkdir -p "$CACHE"
export TMPDIR="$ROOT/work-$(basename "$CACHE")"; rm -rf "${TMPDIR:?}"; mkdir -p "$TMPDIR"
df -h "$CACHE" | tail -1 | awk '{print "free disk where the cache lives: " $4 " (the reader stops caching below 20 GiB free)"}'
python3 - "$ROOT/volume-cartographer/benchmarks/benchmarks.json" "$CFG" "$CACHE" <<'PY'
import json, sys
src, dst, cache = sys.argv[1:4]
c = json.load(open(src)); c["cache"] = cache
for k in ("csv", "results", "baseline"): c.pop(k, None)
for case in c["benchmarks"]["render_tifxyz"]:
    case.update(crop=[20000, 5000, 1024, 512], slices=1, iterations=1)
json.dump(c, open(dst, "w"), indent=1)
PY
cd "$ROOT/volume-cartographer/benchmarks"
show() { tr '\r' '\n' | grep -v 'tiles/s' | grep -E '^Error|bench_render_tifxyz:|out_mean|out_images|prefetch:' | cut -c1-300; }
echo "# 1. prefetch, online: bench_render_tifxyz --case $CASE --prefetch"
"$BENCH" --config "$CFG" --case "$CASE" --prefetch 2>&1 | show; echo "exit status ${PIPESTATUS[0]}"
echo "cache after prefetch: $(du -sh "$CACHE" | cut -f1); pyramid level documents cached: $(find "$CACHE" -name .zarray -o -name zarr.json | wc -l)"
echo "# 2. cached run: bench_render_tifxyz --case $CASE"
"$BENCH" --config "$CFG" --case "$CASE" 2>&1 | show; echo "exit status ${PIPESTATUS[0]}"
exit 0
