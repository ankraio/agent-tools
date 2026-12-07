#!/bin/bash
# The one supported way to ask "may I run a lint/typecheck right now?".
#
# Point every agent, prompt and CLAUDE.md at this script instead of a
# hand-retyped `pgrep -f 'eslint|vue-tsc|...'`. Retyped patterns livelocked
# agents before. `-f` matches whole command lines, so an agent parked in a
# wait-loop that names the tools is itself a match for every other agent's
# identical check, and two waiters block each other forever while nothing lints.
#
#   lint-slot-status.sh          report and exit 0 when clear, 1 when busy
#   lint-slot-status.sh --wait   block until clear (then exit 0)
#   lint-slot-status.sh --quiet  no output, exit status only
#
# --wait polls this script's own executable-based probe, so a waiter is never
# mistaken for a run. The waiting process is a shell, and a shell is not a lint.
# A lock held by the caller's own Claude session does not block it, the same
# rule the gate applies, so `lint-slot-status.sh --wait && <lint>` is safe.
set -u

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOCK_DIR="$HOME/.claude/locks/lint-typecheck.lock"
# Must match lint-guard-pre.sh. A waiter that is stricter than the gate waits
# for a lock the gate would have cleared, which is the same stranding this
# whole mechanism exists to prevent.
LOCK_MAX_AGE_MIN=15
POLL_SECONDS=20
WAIT_TIMEOUT_SECONDS=${LINT_SLOT_WAIT_TIMEOUT:-1800}

wait_mode=0
quiet=0
for arg in "$@"; do
  case "$arg" in
    --wait) wait_mode=1 ;;
    --quiet|-q) quiet=1 ;;
    -h|--help) sed -n '2,17p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

say() { [ "$quiet" -eq 1 ] || printf '%s\n' "$*"; }

# Reports the blocking reason on stdout, or nothing when the machine is clear.
blocker() {
  local procs owner_session owner_pid
  procs=$("$HOOK_DIR/lint-slot-procs.sh" 2>/dev/null || true)
  if [ -n "$procs" ]; then
    printf 'running lint/typecheck:\n%s\n' "$procs"
    return
  fi
  if [ -d "$LOCK_DIR" ]; then
    owner_session=$(cat "$LOCK_DIR/session" 2>/dev/null || echo unknown)
    owner_pid=$(cat "$LOCK_DIR/pid" 2>/dev/null || echo "")
    # A lock whose owning Claude process is gone is stale, not a blocker, and
    # neither is one past the age backstop. The gate clears both on the next
    # attempt, so reporting them as busy would strand the caller. A live
    # process check on top of that is what makes the wait honest. An owner
    # holding the lock without linting still blocks, because it is about to.
    if [ -n "$owner_pid" ] && ! kill -0 "$owner_pid" 2>/dev/null; then
      return
    fi
    if [ -n "$(find "$LOCK_DIR" -maxdepth 0 -mmin +"$LOCK_MAX_AGE_MIN" 2>/dev/null)" ]; then
      return
    fi
    # The caller's own session is not a blocker either, by the gate's own rule
    # (lint-guard-pre.sh clears a same-session lock and re-takes it). Without
    # this, `lint-slot-status.sh --wait && <lint>` waited on itself. The gate takes
    # the lock for that whole command before the inner --wait runs, so the wait saw
    # its own session's lock and sat out the 15-minute backstop, with every other
    # session queued behind it. Claude Code exports the session id
    # to every Bash command as CLAUDE_CODE_SESSION_ID; it is the same id the hook
    # writes to the lock. Outside Claude Code it is unset and nothing changes.
    if [ -n "${CLAUDE_CODE_SESSION_ID:-}" ] && [ "$owner_session" = "$CLAUDE_CODE_SESSION_ID" ]; then
      return
    fi
    printf 'lock held by session %s (pid %s)\n' "$owner_session" "${owner_pid:-?}"
  fi
}

deadline=$(( $(date +%s) + WAIT_TIMEOUT_SECONDS ))
while :; do
  reason=$(blocker)
  if [ -z "$reason" ]; then
    say "lint slot: CLEAR"
    exit 0
  fi
  say "lint slot: BUSY - $reason"
  [ "$wait_mode" -eq 1 ] || exit 1
  if [ "$(date +%s)" -ge "$deadline" ]; then
    say "lint slot: still busy after ${WAIT_TIMEOUT_SECONDS}s, giving up"
    exit 1
  fi
  sleep "$POLL_SECONDS"
done
