#!/usr/bin/env bash
# Render benchmark for PR #2536 on any machine: main's reader against the PR's, one change at a time.
# The same tools and data for every variant; only the reader library is swapped (LD_PRELOAD), run by run.
# Usage: .github/hw-bench/run.sh        environment: BUILD, TYPE, ROUNDS, JOBS, EXTRA_CMAKE, CACHE, PREFETCH=0|1
set -euo pipefail
ROOT="$(git rev-parse --show-toplevel)"; cd "$ROOT"
BUILD="${BUILD:-$ROOT/build-hw}"; TYPE="${TYPE:-Release}"; ROUNDS="${ROUNDS:-3}"; JOBS="${JOBS:-$(nproc)}"
CACHE="${CACHE:-$ROOT/hw-bench-cache}"; PREFETCH="${PREFETCH:-1}"; CASE=w028-037-center-quarter
BASE=2d3fb38d33a18b257230c0bd23986436c3d4722e   # the PR's merge base with main
STEP=7379bd5058d61614c4fffdacccbb41e0b2b212c5   # the PR after its first three commits
F1=vc_reader/src/cpp/sample_point.hpp; F2=vc_reader/src/cpp/display/display.cpp; F3=vc_reader/src/cpp/grid/grid.cpp

echo "== machine"
lscpu | grep -E 'Architecture|Model name|^CPU\(s\)|Thread\(s\)|Hypervisor' | sed 's/  */ /g'
grep -o -w -E 'avx2|avx512f|asimd' /proc/cpuinfo | sort | uniq -c | sed 's/^ */cpu flag count: /' || true
free -g | sed -n 2p; "${CXX:-c++}" --version | head -1; echo "build type: $TYPE $*"

# The benchmark's prefetch does not cache every pyramid level's metadata on an empty cache; this is the fix.
git apply --check .github/hw-bench/bench-prefetch-all-levels.patch 2>/dev/null && git apply .github/hw-bench/bench-prefetch-all-levels.patch

# shellcheck disable=SC2086
cmake -S volume-cartographer -B "$BUILD" -G Ninja -DCMAKE_BUILD_TYPE="$TYPE" ${EXTRA_CMAKE:-} \
  -DVC_BUILD_BENCHMARKS=ON -DVC_TESTING=OFF -DVC_BUILD_FLATBOI=OFF > "$BUILD.configure.log" 2>&1 || { tail -40 "$BUILD.configure.log"; exit 1; }

variant() {  # NAME: build the reader as the tree stands and keep a copy of the library
  cmake --build "$BUILD" -j "$JOBS" --target vc_reader_native > "$BUILD.build-$1.log" 2>&1 || { tail -40 "$BUILD.build-$1.log"; exit 1; }
  cp "$(find "$BUILD" -name 'libvc_reader_native.so*' -type f | head -1)" "$BUILD/reader.$1.so"
  echo "built reader variant $1"
}
restore() { git -C "$ROOT" checkout -q HEAD -- "$F1" "$F2" "$F3"; }
trap restore EXIT
git show "$BASE:$F1" > "$F1"; git show "$BASE:$F2" > "$F2"; git show "$BASE:$F3" > "$F3"; variant main
git show "$STEP:$F1" > "$F1"; variant division
git show "$STEP:$F2" > "$F2"; variant conversion
git show "$STEP:$F3" > "$F3"; variant inline
restore; variant head
cmake --build "$BUILD" -j "$JOBS" --target bench_render_tifxyz vc_render_tifxyz > "$BUILD.build-tools.log" 2>&1 || { tail -40 "$BUILD.build-tools.log"; exit 1; }

# The repo's own case with a 2048 x 1024 crop from the middle of its crop, default (bicubic) interpolation.
CFG="$BUILD/hw-bench.json"
python3 - "$ROOT/volume-cartographer/benchmarks/benchmarks.json" "$CFG" "$CACHE" <<'PY'
import json, sys
src, dst, cache = sys.argv[1:4]
c = json.load(open(src))
c["cache"] = cache
c.pop("csv", None); c.pop("results", None); c.pop("baseline", None)
for case in c["benchmarks"]["render_tifxyz"]:
    case.update(crop=[21076, 5288, 2048, 1024], slices=21, surface_interpolation="bicubic", iterations=1)
json.dump(c, open(dst, "w"), indent=1)
PY
cd volume-cartographer/benchmarks
BENCH="$BUILD/bin/bench_render_tifxyz"
if [ "$PREFETCH" = 1 ]; then
  echo "== prefetch"
  LD_PRELOAD="$BUILD/reader.head.so" "$BENCH" --config "$CFG" --case "$CASE" --prefetch 2>&1 | tr '\r' '\n' | grep -v 'tiles/s' | tail -5
  du -sh "$CACHE" | cut -f1
fi
OUT="${TMPDIR:-/tmp}/vc_bench_render_tifxyz/render_tifxyz-vc_reader-cpu-0"
python3 -c 'import tifffile' 2>/dev/null || python3 -m pip install --quiet --break-system-packages tifffile numpy 2>/dev/null || true
pixels() {  # sha256 over the decoded pixels of every output image (file bytes differ run to run: tiles are written in thread order)
  python3 - "$OUT" <<'PY' 2>/dev/null || echo unverified
import hashlib, pathlib, sys, tifffile
total = hashlib.sha256()
for p in sorted(pathlib.Path(sys.argv[1]).glob("*.tif")):
    a = tifffile.imread(p)
    total.update(p.name.encode()); total.update(str((a.shape, str(a.dtype))).encode()); total.update(a.tobytes())
print(total.hexdigest()[:24])
PY
}
echo "== runs (CPU seconds per render; lower is better)"
RES="$BUILD/hw-bench-results.txt"; : > "$RES"
for round in $(seq 1 "$ROUNDS"); do
  for v in main division conversion inline head; do
    out=$(LD_PRELOAD="$BUILD/reader.$v.so" "$BENCH" --config "$CFG" --case "$CASE" 2>&1 | tr '\r' '\n' | grep -E 'wall_ms|cpu_ms|max_rss' || true)
    w=$(echo "$out" | awk '/wall_ms/{print $5}'); c=$(echo "$out" | awk '/cpu_ms/{print $5}'); m=$(echo "$out" | awk '/max_rss/{print $5}')
    echo "round=$round reader=$v cpu_ms=$c wall_ms=$w rss_mb=$m pixels=$(pixels)" | tee -a "$RES"
  done
done
echo "== medians"
python3 - "$RES" <<'PY'
import re, statistics, sys
d, h = {}, set()
for line in open(sys.argv[1]):
    m = re.search(r"reader=(\w+) cpu_ms=([\d.]+).*pixels=(\w+)", line)
    if m:
        d.setdefault(m[1], []).append(float(m[2]) / 1000); h.add(m[3])
base = statistics.median(d["main"])
for k in ["main", "division", "conversion", "inline", "head"]:
    med = statistics.median(d[k])
    print(f"{k:10s} {med:7.2f} s   {base / med:4.2f}x of main   ({' / '.join(f'{x:.2f}' for x in d[k])})")
print("pixel hashes:", ", ".join(sorted(h)), "(one value = identical pixels for every variant)")
PY
