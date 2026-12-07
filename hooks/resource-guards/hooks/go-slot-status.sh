#!/bin/bash
# Show (or wait out) the machine-wide heavy Go slots managed by go-slot-shim.sh.
#   go-slot-status.sh          - holders and queue right now
#   go-slot-status.sh --wait   - block until at least one slot is free
set -u
BASE="$HOME/.claude/locks/go-slots"
slots="${GO_SLOTS:-}"
[ -z "$slots" ] && [ -r "$HOME/.claude/locks/go-slots.conf" ] && slots=$(tr -dc '0-9' <"$HOME/.claude/locks/go-slots.conf")
case "$slots" in ''|*[!0-9]*|0) slots=2 ;; esac

busy_count() {
  local n=0 i pid
  for i in $(seq 1 "$slots"); do
    pid=$(cat "$BASE/slot-$i/pid" 2>/dev/null) || continue
    kill -0 "$pid" 2>/dev/null && n=$((n + 1))
  done
  echo "$n"
}

show() {
  local now i s pid q
  now=$(date +%s)
  echo "heavy Go slots: $(busy_count)/$slots busy"
  for i in $(seq 1 "$slots"); do
    s="$BASE/slot-$i"
    pid=$(cat "$s/pid" 2>/dev/null) || { echo "  slot-$i free"; continue; }
    if kill -0 "$pid" 2>/dev/null; then
      echo "  slot-$i pid $pid for $((now - $(cat "$s/since" 2>/dev/null || echo "$now")))s in $(cat "$s/cwd" 2>/dev/null)"
      echo "          $(cat "$s/cmd" 2>/dev/null)"
    else
      echo "  slot-$i free (stale holder $pid)"
    fi
  done
  q=$(ls "$BASE/queue" 2>/dev/null | wc -l | tr -d ' ')
  echo "queued: $q"
}

if [ "${1:-}" = "--wait" ]; then
  started=$(date +%s)
  while [ "$(busy_count)" -ge "$slots" ]; do sleep 5; done
  echo "a heavy Go slot is free after $(( $(date +%s) - started ))s"
fi
show
