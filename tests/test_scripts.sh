#!/usr/bin/env bash
# Runs the scripts against throwaway processes and a temporary HOME.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
PIDS=()
cleanup() { for p in "${PIDS[@]:-}"; do [[ -n "$p" ]] && kill -9 "$p" 2>/dev/null; done; rm -rf "$TMP"; }
trap cleanup EXIT
fail=0
check() { if "${@:2}"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
alive() { kill -0 "$1" 2>/dev/null; }
dead() { ! alive "$1"; }

mkdir -p "$TMP/bin"
# A fake ps keeps the test away from the real node processes of this machine.
cat > "$TMP/bin/ps" <<'PS'
#!/usr/bin/env bash
if [[ "$1" == "-p" ]]; then
  kill -0 "$2" 2>/dev/null || exit 1
  n=$(( $(cat "$FAKE_DIR/calls" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$FAKE_DIR/calls"
  if [[ -n "${FAKE_REUSE:-}" && "$n" -gt 1 ]]; then echo "Tue Jan  2 00:00:00 2024 other"; else echo "Mon Jan  1 00:00:00 2024 node $FAKE_ARGS"; fi
else
  echo "  PID ELAPSED %CPU COMM ARGS"
  echo "$FAKE_PID 05:00:00 ${FAKE_CPU:-50.0} node node $FAKE_ARGS"
fi
PS
chmod +x "$TMP/bin/ps"
export FAKE_DIR="$TMP" FAKE_ARGS="worker.js" SENTINEL_HOME="$TMP/sentinel"
run() { rm -f "$TMP/calls"; PATH="$TMP/bin:$PATH" bash "$ROOT/scripts/mcp-zombie-killer.sh" "$@"; }
spawn() { sleep 300 & FAKE_PID=$!; export FAKE_PID; PIDS+=("$FAKE_PID"); disown; }

spawn; run
check "reports without killing" alive "$FAKE_PID"
mkdir -p "$SENTINEL_HOME"; printf '# note\n\nworker.js' > "$SENTINEL_HOME/zombie-allowlist.txt"
run --apply
check "allowlisted process survives" alive "$FAKE_PID"
rm "$SENTINEL_HOME/zombie-allowlist.txt"
FAKE_REUSE=1 run --apply
check "reused pid is not signalled" alive "$FAKE_PID"
FAKE_CPU=1.0 run --apply
check "idle process survives" alive "$FAKE_PID"
run --apply; sleep 0.2
check "--apply terminates" dead "$FAKE_PID"
run --bogus 2>/dev/null; check "unknown option is rejected" test "$?" -eq 2

# harden.sh: only the .env step, with the temporary HOME
mkdir -p "$TMP/home/Documents"; echo A=1 > "$TMP/home/Documents/.env"; echo B=1 > "$TMP/outside"
chmod 644 "$TMP/home/Documents/.env" "$TMP/outside"; ln -s "$TMP/outside" "$TMP/home/Documents/.env.link"
found=$(HOME="$TMP/home" bash -c "$(grep -E '^find ~/Documents' "$ROOT/advanced/harden.sh" | sed 's/ 2>.*//')")
check "harden.sh selects only regular files" test "$found" = "$TMP/home/Documents/.env"
exit "$fail"
