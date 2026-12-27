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
  if [[ -n "${FAKE_REUSE:-}" ]]; then echo "Tue Jan  2 00:00:00 2024 vim thesis.txt"; else echo "Mon Jan  1 00:00:00 2024 /opt/homebrew/bin/node $FAKE_ARGS"; fi
else
  cpu="${FAKE_CPU:-50.0}"; [[ "${LC_ALL:-}" == C ]] || cpu="${cpu/./,}"
  echo "  PID STARTED ELAPSED %CPU ARGS"
  echo "$FAKE_PID Mon Jan  1 00:00:00 2024 05:00:00 $cpu /opt/homebrew/bin/node $FAKE_ARGS"
fi
PS
chmod +x "$TMP/bin/ps"
export FAKE_ARGS="worker.js" SENTINEL_HOME="$TMP/sentinel"
run() { PATH="$TMP/bin:$PATH" bash "$ROOT/scripts/mcp-zombie-killer.sh" "$@"; }
spawn() { sleep 300 & FAKE_PID=$!; export FAKE_PID; PIDS+=("$FAKE_PID"); disown; }

spawn; FAKE_CPU=12.5 run
check "finds node by full path" grep -q "Would terminate PID $FAKE_PID" "$SENTINEL_HOME/logs/mcp-zombie-killer.log"
check "reports without killing" alive "$FAKE_PID"
mkdir -p "$SENTINEL_HOME"; printf '# note\n\nworker.js' > "$SENTINEL_HOME/zombie-allowlist.txt"
run --apply
check "allowlisted process survives" alive "$FAKE_PID"
printf 'worker.js \r\n' > "$SENTINEL_HOME/zombie-allowlist.txt"; run --apply
check "CRLF and trailing spaces still protect" alive "$FAKE_PID"
printf '# diseño\nworker.js\n' > "$SENTINEL_HOME/zombie-allowlist.txt"; run --apply
check "accents in comments are fine" alive "$FAKE_PID"
printf 'diseño/worker.js\n' > "$SENTINEL_HOME/zombie-allowlist.txt"
run --apply 2>/dev/null; check "non-ASCII entry stops the run" test "$?" -eq 1
check "and the process survives" alive "$FAKE_PID"
rm "$SENTINEL_HOME/zombie-allowlist.txt"; mkdir "$SENTINEL_HOME/zombie-allowlist.txt"
run --apply 2>/dev/null; check "unreadable allowlist stops the run" test "$?" -eq 1
check "and nothing was signalled" alive "$FAKE_PID"
rmdir "$SENTINEL_HOME/zombie-allowlist.txt"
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
