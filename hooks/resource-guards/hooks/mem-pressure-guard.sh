#!/bin/bash
# PreToolUse(Bash) hook: refuse to START a heavy build/test workload while this
# machine is already thrashing on memory.
#
# Why: a 12-core Mac once sat at load 114 with 0.28% idle, but 71% of that was
# SYSTEM time. 32 GB of RAM was exhausted, 16 GB sat in the compressor and swap
# was full, so the kernel was compressing and swapping pages instead of running
# anyone's build. Adding another `go test` at that point makes every existing
# job slower and none of them finish faster.
#
# It blocks NEW heavy work in the two states mem-pressure-verdict.sh measures.
# One is memory thrash (the case above, 28% user / 71% sys, compressor 16 GB,
# swap full). The other is CPU saturation (a second case the same afternoon,
# 75% user, idle pinned at 0.0% while several background jobs ran test suites
# at once). The verdict lives in that file so `mem-pressure-status.sh --wait`
# waits on exactly what this hook refuses on.
#
# It does not serialise builds (the lint slot does that for lint/typecheck).
# It fails OPEN on any error, because a broken guard must never block work.
#
# MEMGUARD_DISABLE=1 turns it off, read from the environment Claude Code runs
# hooks with. A prefix on the refused command never reaches this process, so
# the refusal does not offer one. Turning the guard off is the person's
# decision, made where Claude Code is started.
set -u

[ "${MEMGUARD_DISABLE:-0}" = "1" ] && exit 0

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG="$HOME/.claude/logs/mem-pressure-guard.log"
if ! . "$HOOK_DIR/mem-pressure-verdict.sh" 2>/dev/null; then
  mkdir -p "$(dirname "$LOG")" 2>/dev/null
  printf '%s guard off: mem-pressure-verdict.sh is missing beside the hook; re-run resource-guards/install.sh\n' \
    "$(date '+%Y-%m-%dT%H:%M:%S')" >>"$LOG" 2>/dev/null
  exit 0
fi

input=$(cat 2>/dev/null) || exit 0
cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // empty' 2>/dev/null) || exit 0
[ -n "$cmd" ] || exit 0

# Is this actually a heavy build/test invocation?
verdict=$(printf '%s' "$cmd" | awk -f "$HOOK_DIR/heavy-cmd-classify.awk" 2>/dev/null || true)
[ -n "$verdict" ] || exit 0

mem_pressure_verdict && exit 0

mkdir -p "$(dirname "$LOG")" 2>/dev/null
swap=$(sysctl -n vm.swapusage 2>/dev/null)
printf '%s deny verdict=%s level=%s rate=%s reason=%s cmd=%s\n' \
  "$(date '+%Y-%m-%dT%H:%M:%S')" "$verdict" "$MP_LEVEL" "$MP_SWAPIN_RATE" "${MP_REASON%% *}" \
  "$(printf '%s' "$cmd" | head -c 120)" >>"$LOG" 2>/dev/null

jq -n --arg reason "BLOCKED: this machine is already saturated, so starting more heavy work ($verdict) would slow every running job without finishing yours sooner.

Signal: $MP_REASON
Swap:   $swap

Check or wait with:
  ~/.claude/hooks/mem-pressure-status.sh          # what the machine looks like now
  ~/.claude/hooks/mem-pressure-status.sh --wait   # block until this same check passes

Then retry this exact command. Do NOT background it, and do NOT split it into
parallel jobs, because that is what caused the pressure.

There is no per-command override. A MEMGUARD_DISABLE=1 prefix does not reach
this hook, so the command is refused exactly as without it. Turning the guard
off is the person's decision, made in the environment Claude Code starts with." \
  '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$reason}}'
exit 0
