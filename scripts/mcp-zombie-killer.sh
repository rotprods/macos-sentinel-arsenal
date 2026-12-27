#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C  # decimal points and dates independent of the user locale

# MCP Zombie Killer — find node/mcp processes running too long and hot.
#
# Reports only by default. Pass --apply to terminate them.
# Commands listed in $SENTINEL_HOME/zombie-allowlist.txt (one text per line) are never signalled.

SENTINEL_HOME="${SENTINEL_HOME:-$HOME/.local/share/sentinel-arsenal}"
LOG_DIR="$SENTINEL_HOME/logs"
LOG_FILE="$LOG_DIR/mcp-zombie-killer.log"
MAX_CPU="${MAX_CPU:-5.0}"
MAX_AGE_MIN="${MAX_AGE_MIN:-240}"
ALLOWLIST="$SENTINEL_HOME/zombie-allowlist.txt"
APPLY=0
case "${1:-}" in
  --apply) APPLY=1 ;;
  "") ;;
  *) echo "usage: $0 [--apply]" >&2; exit 2 ;;
esac

mkdir -p "$LOG_DIR"

log() {
  printf '%s [mcp-zombie] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG_FILE"
}

alert() {
  log "$*"
  if command -v terminal-notifier >/dev/null 2>&1; then
    terminal-notifier -title "Sentinel MCP Zombie" -message "$*" 2>/dev/null || true
  fi
}

if ! command -v ps >/dev/null 2>&1; then
  log "ERROR: ps not available"
  exit 1
fi

# Listing: PID, CPU and identity (start time + command). The identity comes from the same
# snapshot that selected the process, so a reused PID never matches.
candidates=$(ps -eo pid,lstart,etime,pcpu,args | awk -v max_age="$MAX_AGE_MIN" '
  {
    name = $9
    sub(/^.*\//, "", name)
    if (name !~ /^(node|mcp|mcp-server|mcp-|npm|npx)$/) next
    # Parse etime [DD-]HH:MM:SS
    t = $7
    days = 0; hours = 0; mins = 0; secs = 0
    if (match(t, /-/)) { days = substr(t, 1, RSTART-1); t = substr(t, RSTART+1) }
    n = split(t, parts, /:/)
    if (n == 3) { hours = parts[1]; mins = parts[2]; secs = parts[3] }
    else if (n == 2) { mins = parts[1]; secs = parts[2] }
    else if (n == 1) { secs = parts[1] }
    if (days*1440 + hours*60 + mins + secs/60 < max_age) next
    id = $2 " " $3 " " $4 " " $5 " " $6
    for (k = 9; k <= NF; k++) id = id " " $k
    print $1 "\t" $8 "\t" id
  }
')

identity() { ps -p "$1" -o lstart= -o args= 2>/dev/null | awk '{$1=$1; print; exit}' || true; }

if [[ -e "$ALLOWLIST" && ! ( -f "$ALLOWLIST" && -r "$ALLOWLIST" ) ]]; then
  log "ERROR: cannot read $ALLOWLIST; nothing was signalled"
  echo "cannot read $ALLOWLIST; nothing was signalled" >&2
  exit 1
fi

# ps rewrites accented characters, so such an entry would never match. Stop instead of ignoring it.
if [[ -e "$ALLOWLIST" ]] && grep -v '^[[:space:]]*#' "$ALLOWLIST" | tr -d '\t\r' | grep '[^ -~]' >/dev/null; then
  log "ERROR: $ALLOWLIST has non-ASCII entries; nothing was signalled"
  echo "$ALLOWLIST: use only ASCII text in each entry; nothing was signalled" >&2
  exit 1
fi

allowed() {
  [[ -e "$ALLOWLIST" ]] || return 1
  local entry
  while IFS= read -r entry || [[ -n "$entry" ]]; do
    entry="${entry//$'\r'/}"
    entry="${entry#"${entry%%[![:space:]]*}"}"
    entry="${entry%"${entry##*[![:space:]]}"}"
    [[ -z "$entry" || "$entry" == \#* ]] && continue
    [[ "$1" == *"$entry"* ]] && return 0
  done < "$ALLOWLIST"
  return 1
}

killed=0
found=0
while IFS=$'\t' read -r pid cpu id; do
  [[ -z "$pid" ]] && continue
  awk -v c="$cpu" -v m="$MAX_CPU" 'BEGIN {exit !(c + 0 >= m + 0)}' || continue
  if allowed "$id"; then
    log "Allowlisted PID $pid"
    continue
  fi
  found=$((found + 1))
  if (( ! APPLY )); then
    log "Would terminate PID $pid (cpu $cpu%)"
    continue
  fi
  if [[ "$(identity "$pid")" == "$id" ]] && kill -TERM "$pid" 2>/dev/null; then
    log "Sent TERM to PID $pid (cpu $cpu%)"
    sleep 2
    if [[ "$(identity "$pid")" == "$id" ]]; then
      kill -KILL "$pid" 2>/dev/null || true
      log "Sent KILL to PID $pid"
    fi
    killed=$((killed + 1))
  else
    log "Could not signal PID $pid"
  fi
done <<< "$candidates"

if (( killed > 0 )); then
  alert "Terminated $killed long-running MCP/node processes"
elif (( found > 0 )); then
  alert "Found $found long-running MCP/node processes; review the log, then run with --apply"
else
  log "No zombies found"
fi
