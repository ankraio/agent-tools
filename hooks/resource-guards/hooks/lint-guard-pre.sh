#!/bin/bash
# PreToolUse(Bash) hook: enforce that only ONE lint/typecheck process runs on
# this machine at a time (multiple maxes out the CPU and stalls everything).
#
# Denies a Bash lint/typecheck command when either:
#   1. another Claude session holds the machine-wide lint lock, or
#   2. a lint/typecheck process is already running (any source: other
#      sessions, manual terminal runs, Docker-based gates).
# Otherwise it acquires the lock and records the tool_use_id it was taken for;
# lint-guard-post.sh releases it when that same tool call finishes.
#
# Both halves used to work off text matching and denied commands that ran no
# lint at all:
#   * the command classifier matched the whole string, so an issue comment or a
#     commit message that merely NAMED a tool was denied;
#   * the "already running" probe was `pgrep -fl`, which matched other agents'
#     wait-loops and the `/bin/sh -c` wrapper of a finished vet phase.
# Classification now looks at command position only (lint-slot-classify.awk) and
# detection looks at executables only (lint-slot-procs.sh).
set -u

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOCK_DIR="$HOME/.claude/locks/lint-typecheck.lock"
LOCK_MAX_AGE_MIN=15

input=$(cat)
cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // empty')
session=$(printf '%s' "$input" | jq -r '.session_id // "unknown"')
tool_use_id=$(printf '%s' "$input" | jq -r '.tool_use_id // empty')

[ -n "$cmd" ] || exit 0

# Does this command actually invoke a lint/typecheck?
verdict=$(printf '%s' "$cmd" | awk -f "$HOOK_DIR/lint-slot-classify.awk" 2>/dev/null || true)
[ -n "$verdict" ] || exit 0

deny() {
  jq -n --arg reason "$1" \
    '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$reason}}'
  exit 0
}

WAIT_HINT="Wait for it to finish, then retry this exact command. Check or wait with:
  ~/.claude/hooks/lint-slot-status.sh          # what is running right now
  ~/.claude/hooks/lint-slot-status.sh --wait   # block until the machine is clear
Do NOT run it in parallel or in the background, and do NOT hand-roll a pgrep wait-loop."

# --- Lock check (guards the race between two sessions starting at once) ---
mkdir -p "$(dirname "$LOCK_DIR")"
# The lock is always a DIRECTORY this hook makes with mkdir. Anything else at
# that path (an empty regular file left by an agent that ran `flock` or `touch`
# on it, a symlink) is not a lock any session holds, yet it makes every mkdir
# below fail, which denied every lint on the machine as "acquired just now"
# while lint-slot-status.sh said CLEAR. Remove it and record that it happened,
# so whoever creates it can be traced. The live process check below still
# stops two lints running at once, so this cannot let a second one start.
if [ -e "$LOCK_DIR" ] || [ -L "$LOCK_DIR" ]; then
  if [ ! -d "$LOCK_DIR" ] || [ -L "$LOCK_DIR" ]; then
    mkdir -p "$HOME/.claude/logs"
    printf '%s session=%s removed a non-directory at the lint lock path: %s\n' \
      "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$session" \
      "$(ls -ld "$LOCK_DIR" 2>/dev/null | tr -s ' ')" >> "$HOME/.claude/logs/lint-guard.log"
    rm -f "$LOCK_DIR"
  fi
fi
if [ -d "$LOCK_DIR" ]; then
  owner_session=$(cat "$LOCK_DIR/session" 2>/dev/null || echo "")
  owner_pid=$(cat "$LOCK_DIR/pid" 2>/dev/null || echo "")
  if [ "$owner_session" = "$session" ]; then
    rm -rf "$LOCK_DIR"  # our own previous lock; re-acquire below
  elif [ -n "$owner_pid" ] && ! kill -0 "$owner_pid" 2>/dev/null; then
    rm -rf "$LOCK_DIR"  # owning Claude process died; stale
  elif [ -n "$(find "$LOCK_DIR" -maxdepth 0 -mmin +"$LOCK_MAX_AGE_MIN" 2>/dev/null)" ]; then
    rm -rf "$LOCK_DIR"  # expired backstop (process check below still guards live runs)
  else
    deny "BLOCKED: another Claude session (${owner_session}) holds the machine-wide lint/typecheck lock. Only ONE lint/typecheck may run at a time (CPU maxes out otherwise).
$WAIT_HINT"
  fi
fi

# --- Live process check (catches manual runs, Docker gates, background runs) ---
running=$("$HOOK_DIR/lint-slot-procs.sh" 2>/dev/null || true)
if [ -n "$running" ]; then
  deny "BLOCKED: a lint/typecheck process is already running on this machine:
$running
Only ONE lint/typecheck may run at a time (CPU maxes out otherwise).
$WAIT_HINT"
fi

# --- Acquire the lock ---
if mkdir "$LOCK_DIR" 2>/dev/null; then
  printf '%s' "$session" > "$LOCK_DIR/session"
  printf '%s' "$PPID" > "$LOCK_DIR/pid"
  # The post hook releases on this id, so it frees exactly the lock this call
  # took, whatever the command looked like. It used to re-classify the command
  # with a narrower regex of its own, and every command the two rules disagreed
  # on (`pnpm -s typecheck`, `make check`, `just lint`, `staticcheck`) kept the
  # lock until the 15-minute backstop with nothing linting.
  [ -n "$tool_use_id" ] && printf '%s' "$tool_use_id" > "$LOCK_DIR/tool_use_id"
else
  deny "BLOCKED: another session acquired the machine-wide lint/typecheck lock just now. Only ONE lint/typecheck may run at a time.
$WAIT_HINT"
fi
exit 0
