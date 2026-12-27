#!/usr/bin/env bash
set -euo pipefail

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

# List candidate processes: node, mcp, mcp-server, or similar.
candidates=$(ps -eo pid,etime,pcpu,comm,args | awk -v max_age="$MAX_AGE_MIN" '
  $4 ~ /^(node|mcp|mcp-server|mcp-|npm|npx)$/ {
    # Parse etime [DD-]HH:MM:SS
    t = $2
    days = 0; hours = 0; mins = 0; secs = 0
    if (match(t, /-/)) { days = substr(t, 1, RSTART-1); t = substr(t, RSTART+1) }
    n = split(t, parts, /:/)
    if (n == 3) { hours = parts[1]; mins = parts[2]; secs = parts[3] }
    else if (n == 2) { mins = parts[1]; secs = parts[2] }
    else if (n == 1) { secs = parts[1] }
    total_min = days*1440 + hours*60 + mins + secs/60
    if (total_min >= max_age) print $0
  }
')

# Start time and command identify a process; a PID alone can be reused.
identity() { ps -p "$1" -o lstart= -o args= 2>/dev/null || true; }

allowed() {
  [[ -r "$ALLOWLIST" ]] || return 1
  local entry
  while IFS= read -r entry || [[ -n "$entry" ]]; do
    [[ -z "$entry" || "$entry" == \#* ]] && continue
    [[ "$1" == *"$entry"* ]] && return 0
  done < "$ALLOWLIST"
  return 1
}

killed=0
found=0
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  pid=$(printf '%s' "$line" | awk '{print $1}')
  cpu=$(printf '%s' "$line" | awk '{print $3}')
  awk -v c="$cpu" -v m="$MAX_CPU" 'BEGIN {exit !(c >= m)}' || continue
  id=$(identity "$pid")
  [[ -z "$id" ]] && continue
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
