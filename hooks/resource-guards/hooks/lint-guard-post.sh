#!/bin/bash
# PostToolUse/PostToolUseFailure(Bash) hook: release the machine-wide
# lint/typecheck lock that lint-guard-pre.sh took for THIS tool call.
#
# It used to decide with a regex of its own (LINT_RE) whether the finished
# command was a lint, while the pre hook acquired on lint-slot-classify.awk.
# Every command the two rules disagreed on (`pnpm -s typecheck` with a flag
# between pnpm and the script, `make check`, `just lint`, `staticcheck`, a bare
# `prettier`) took the lock and never gave it back. The owner pid is the
# long-lived claude process, so the dead-owner check never fired either, and
# every other session waited out the 15-minute backstop with nothing linting.
#
# Now the release follows the acquisition exactly:
#   * the pre hook records the tool_use_id it took the lock for, and this hook
#     releases when that same call finishes (PostToolUseFailure included, which
#     is also what an interrupt fires). A parallel `ls` from the same session
#     finishing first does not free a lock a running lint still needs.
#   * with no id on either side (a lock from an older pre hook, or a hook input
#     without one) it falls back to the pre hook's own classifier, so the verdict
#     that acquired is the verdict that releases.
set -u

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOCK_DIR="$HOME/.claude/locks/lint-typecheck.lock"

input=$(cat)
[ -d "$LOCK_DIR" ] || exit 0

session=$(printf '%s' "$input" | jq -r '.session_id // "unknown"')
owner=$(cat "$LOCK_DIR/session" 2>/dev/null || echo "")
[ -n "$owner" ] && [ "$owner" = "$session" ] || exit 0

tool_use_id=$(printf '%s' "$input" | jq -r '.tool_use_id // empty')
lock_tool_use_id=$(cat "$LOCK_DIR/tool_use_id" 2>/dev/null || echo "")
if [ -n "$tool_use_id" ] && [ -n "$lock_tool_use_id" ]; then
  [ "$tool_use_id" = "$lock_tool_use_id" ] && rm -rf "$LOCK_DIR"
  exit 0
fi

cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // empty')
[ -n "$cmd" ] || exit 0
verdict=$(printf '%s' "$cmd" | awk -f "$HOOK_DIR/lint-slot-classify.awk" 2>/dev/null || true)
[ -n "$verdict" ] && rm -rf "$LOCK_DIR"
exit 0
