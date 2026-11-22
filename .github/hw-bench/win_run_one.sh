# Run one test program with a 120 s limit; a program still alive then is reported and killed with taskkill.
run_one() {
  local name="$1" i
  echo "== $name"
  "./$name" > "$name.out" 2>&1 &
  local pid=$!
  for i in $(seq 1 60); do
    sleep 2
    if ! kill -0 "$pid" 2>/dev/null; then
      wait "$pid" && echo "exit=0" || echo "exit=$?"
      tail -n 3 "$name.out"
      return 0
    fi
  done
  echo "still running after 120 s; its output so far:"
  tail -n 3 "$name.out"
  taskkill //F //T //IM "$name.exe" || true
  powershell -NoProfile -Command "Stop-Process -Name $name -Force -ErrorAction SilentlyContinue" || true
  sleep 3
  tasklist | grep -i "$name" || echo "$name is gone"
  return 0
}
