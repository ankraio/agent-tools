#!/usr/bin/env bash
# Tests for resource-guards. Touches nothing outside a temp dir. Every case runs
# with HOME pointed at a scratch directory and a fake `go.real` that records its
# arguments, so the real toolchain, settings.json and CLAUDE.md are never read.
set -uo pipefail

SOURCE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
H="$SOURCE_DIR/hooks"
T="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/resource-guards-test.XXXXXX")" && pwd -P)"
trap 'rm -rf "$T"' EXIT
failures=0
pass() { printf 'ok    %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; failures=$((failures + 1)); }
check() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (want [$3] got [$2])"; fi; }

# ---------------------------------------------------------------- lint slot
if "$H/lint-slot-selftest.sh" >"$T/lint.out" 2>&1; then pass "lint-slot self-test"
else cat "$T/lint.out"; fail "lint-slot self-test"; fi

# ---------------------------------------------------------------- heavy classifier
heavy() { printf '%s' "$1" | awk -f "$H/heavy-cmd-classify.awk" | awk '{print $1}'; }
check "heavy: go test ./..."                "$(heavy 'cd go && go test -race ./...')" "HEAVY"
check "heavy: pnpm build"                   "$(heavy 'pnpm build')" "HEAVY"
check "not heavy: go test named in a quote" "$(heavy 'gh pr comment 1 --body "ran go test ./..."')" ""
check "not heavy: git push"                 "$(heavy 'git push -u origin feature')" ""

# ---------------------------------------------------------------- go-slot shim
export HOME="$T/home" LOGF="$T/go.log" RUND="$T/running"
mkdir -p "$HOME" "$T/bin" "$RUND"
cat >"$T/bin/go.real" <<'EOF'
#!/bin/bash
[ "${1:-}" = version ] && { echo "go version go0.0-fake"; exit 0; }
mkdir "$RUND/$$"; n=$(ls "$RUND" | wc -l | tr -d ' ')
echo "START $$ slot=${GO_SLOT_HELD:-none} running=$n args=$*" >>"$LOGF"
[ -n "${NESTED:-}" ] && NESTED= "$GO_ENTRY" test ./nested/...
sleep "${SLEEP:-0}"
rmdir "$RUND/$$"
EOF
chmod +x "$T/bin/go.real"
ln -s "$H/go-slot-shim.sh" "$T/bin/go"
export GO_ENTRY="$T/bin/go"
G="$T/bin/go"
last_args() { tail -1 "$LOGF" | sed 's/.*args=//'; }

"$G" test -race ./...;          check "adds -ldflags=-w to test"        "$(last_args)" "test -ldflags=-w -race ./..."
"$G" test -c -o x.test ./pkg;   check "keeps DWARF for -c/-o"           "$(last_args)" "test -c -o x.test ./pkg"
"$G" build -ldflags=-X=a ./...; check "respects caller ldflags"         "$(last_args)" "build -ldflags=-X=a ./..."
"$G" vet ./...;                 check "vet gets no ldflags"             "$(last_args)" "vet ./..."
GO_SLOT_KEEP_DWARF=1 "$G" test ./...; check "GO_SLOT_KEEP_DWARF"     "$(last_args)" "test ./..."
"$G" test ./...;  check "heavy run holds a slot"   "$(tail -1 "$LOGF" | grep -o 'slot=[a-z0-9-]*')" "slot=slot-1"
"$G" test ./internal/x; check "targeted run takes no slot" "$(tail -1 "$LOGF" | grep -o 'slot=[a-z0-9-]*')" "slot=none"

: >"$LOGF"
for _ in 1 2 3 4; do SLEEP=2 "$G" test ./... 2>>"$T/queue.err" & sleep 0.2; done
wait
max=$(grep -o 'running=[0-9]*' "$LOGF" | cut -d= -f2 | sort -n | tail -1)
check "4 heavy runs never exceed 2 at once" "$max" "2"
check "all 4 heavy runs completed"          "$(grep -c START "$LOGF")" "4"
grep -q 'queued (position' "$T/queue.err" && pass "waiters announce the queue" || fail "waiters announce the queue"

: >"$LOGF"
NESTED=1 "$G" test ./...
check "nested go call inherits the slot" "$(grep -c 'slot=slot-1' "$LOGF")" "2"

S="$HOME/.claude/locks/go-slots"
mkdir -p "$S/slot-1" "$S/slot-2"; echo 99999 >"$S/slot-1/pid"; echo 99998 >"$S/slot-2/pid"
"$G" build ./... 2>/dev/null & bg=$!
for _ in $(seq 1 50); do kill -0 "$bg" 2>/dev/null || break; sleep 0.2; done
if kill -0 "$bg" 2>/dev/null; then kill "$bg"; fail "dead holders are reclaimed (still queued after 10s)"
else wait "$bg" && pass "dead holders are reclaimed" || fail "dead holders are reclaimed"; fi

# A chain of symlinks (Homebrew style) still finds go.real.
mkdir -p "$T/brew/bin"; ln -s "$T/bin/go" "$T/brew/bin/go"
"$T/brew/bin/go" env GOFLAGS && check "shim resolves go.real through a symlink chain" "$(last_args)" "env GOFLAGS"

# ---------------------------------------------------------------- go-slot-install
TC="$T/toolchain/bin"; mkdir -p "$TC"
printf '#!/bin/sh\necho "go version go0.0-fake"\n' >"$TC/go"; chmod +x "$TC/go"
mkdir -p "$T/hookcopy"; cp "$H"/go-slot-*.sh "$T/hookcopy/"
"$T/hookcopy/go-slot-install.sh" "$TC" >/dev/null
check "install: go is a link to the shim" "$(readlink "$TC/go")" "$T/hookcopy/go-slot-shim.sh"
check "install: go.real kept"            "$("$TC/go.real" version)" "go version go0.0-fake"
"$T/hookcopy/go-slot-install.sh" "$TC" | grep -q already && pass "install is idempotent" || fail "install is idempotent"
mkdir -p "$T/pathbin"; ln -s "$TC/go" "$T/pathbin/go"
# PATH is pinned rather than prepended, so a broken link here can never let the
# installer find the machine's real toolchain.
PATH="$T/pathbin:/usr/bin:/bin" "$T/hookcopy/go-slot-install.sh" | grep -q already \
  && pass "install follows go on PATH through symlinks" || fail "install follows go on PATH through symlinks"
"$T/hookcopy/go-slot-install.sh" --uninstall "$TC" >/dev/null
[ ! -L "$TC/go" ] && [ ! -e "$TC/go.real" ] && pass "uninstall restores the plain binary" || fail "uninstall restores the plain binary"

# ---------------------------------------------------------------- pressure verdict
# mem-pressure-guard.sh and `mem-pressure-status.sh --wait` share one verdict.
# Every reader is replaced, so nothing here reads this machine.
# verdict_of LEVEL SWAPINS_NOW LOAD1 IDLE [STORED_SAMPLE] prints "clear" or the
# first word of the reason. The clock reads 100000 throughout.
verdict_of() {
  ( fake_level=$1 fake_swapins=$2 fake_load=$3 fake_idle=$4
    if [ -n "${5:-}" ]; then printf '%s\n' "$5" >"$T/mp.sample"; else rm -f "$T/mp.sample"; fi
    MEMGUARD_STATE="$T/mp.sample"
    . "$H/mem-pressure-verdict.sh"
    mp_pressure_level() { echo "$fake_level"; }
    mp_swapins() { echo "$fake_swapins"; }
    mp_now() { echo 100000; }
    mp_pause() { :; }
    mp_ncpu() { echo 12; }
    mp_load1() { echo "$fake_load"; }
    mp_idle_pct() { echo "$fake_idle"; }
    if mem_pressure_verdict; then echo clear; else echo "${MP_REASON%% *}"; fi )
}
check "verdict: kernel pressure level 2 refuses"          "$(verdict_of 2 0 1 90)" "kernel"
check "verdict: paging over the last 10s refuses"         "$(verdict_of 1 60000 1 90 '99990 50000')" "swapping"
check "verdict: paging 10 min ago is not paging now"      "$(verdict_of 1 600000 1 90 '99400 0')" "clear"
check "verdict: a counter that went back (reboot) is not paging" "$(verdict_of 1 1000 1 90 '99990 900000')" "clear"
check "verdict: pinned CPU under high load refuses"       "$(verdict_of 1 0 30 3)" "CPU"
check "verdict: high load with idle CPU is clear"         "$(verdict_of 1 0 30 50)" "clear"
check "verdict: low load is clear without sampling idle"  "$(verdict_of 1 0 5 3)" "clear"
check "verdict: unreadable level fails open"              "$(verdict_of '' 0 1 90)" "clear"

# The hook and --wait both decide by mem_pressure_verdict. With a stub verdict
# they refuse and wait on it, and agree when it clears.
mkdir -p "$T/mphooks" "$T/mphome"
cp "$H/mem-pressure-guard.sh" "$H/mem-pressure-status.sh" "$H/heavy-cmd-classify.awk" "$T/mphooks/"
cat >"$T/mphooks/mem-pressure-verdict.sh" <<'EOF'
mem_pressure_verdict() { MP_LEVEL=2; MP_SWAPIN_RATE=0; MP_REASON="stub saturation"; [ "${STUB_CLEAR:-0}" = 1 ]; }
EOF
guard() { printf '{"tool_input":{"command":%s}}' "$(jq -Rn --arg c "$1" '$c')" | HOME="$T/mphome" "$T/mphooks/mem-pressure-guard.sh"; }
denial=$(guard 'MEMGUARD_DISABLE=1 go test ./...')
check "guard: a MEMGUARD_DISABLE=1 prefix is refused like any command" \
  "$(printf '%s' "$denial" | jq -r .hookSpecificOutput.permissionDecision)" "deny"
reason=$(printf '%s' "$denial" | jq -r .hookSpecificOutput.permissionDecisionReason)
case "$reason" in *"Signal: stub saturation"*) pass "guard: the refusal names the verdict's reason" ;; *) fail "guard: the refusal names the verdict's reason" ;; esac
case "$reason" in *"prefix with MEMGUARD_DISABLE"*) fail "guard: the refusal offers no prefix override" ;; *) pass "guard: the refusal offers no prefix override" ;; esac
case "$reason" in *"no per-command override"*) pass "guard: the refusal says there is no per-command override" ;; *) fail "guard: the refusal says there is no per-command override" ;; esac
check "guard: lets the command through once the verdict clears" "$(STUB_CLEAR=1 guard 'go test ./...')" ""
check "guard: not heavy is never judged"                        "$(guard 'git status')" ""
check "guard: MEMGUARD_DISABLE in its own environment turns it off" "$(MEMGUARD_DISABLE=1 guard 'go test ./...')" ""
waited=$(MEMGUARD_WAIT_TIMEOUT=0 "$T/mphooks/mem-pressure-status.sh" --wait 2>&1); waited_status=$?
check "status --wait: gives up on the verdict's saturation"     "$waited_status" "1"
case "$waited" in *"waiting: stub saturation"*) pass "status --wait: says which signal it waits on" ;; *) fail "status --wait: says which signal it waits on" ;; esac
STUB_CLEAR=1 "$T/mphooks/mem-pressure-status.sh" --wait >/dev/null 2>&1
check "status --wait: returns when the verdict clears"          "$?" "0"
rm "$T/mphooks/mem-pressure-verdict.sh"
check "guard: a missing verdict file fails open"                "$(guard 'go test ./...')" ""
grep -q "guard off: mem-pressure-verdict.sh is missing" "$T/mphome/.claude/logs/mem-pressure-guard.log" \
  && pass "guard: a missing verdict file is logged" || fail "guard: a missing verdict file is logged"

# ---------------------------------------------------------------- install.sh end to end
export HOME="$T/fresh"; mkdir -p "$HOME/.claude"
cat >"$HOME/.claude/settings.json" <<'EOF'
{"model":"x","hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"other-hook.sh"}]}]}}
EOF
printf '# My rules\n\nkeep me\n' >"$HOME/.claude/CLAUDE.md"
inst() { RESOURCE_GUARDS_SKIP_TESTS=1 PATH="/usr/bin:/bin:$(dirname "$(command -v jq)")" "$SOURCE_DIR/install.sh" --no-go-shim "$@"; }
inst >"$T/inst1.out" 2>&1 || { cat "$T/inst1.out"; fail "install.sh runs"; }
inst >"$T/inst2.out" 2>&1 || { cat "$T/inst2.out"; fail "install.sh re-runs"; }
cnt() { jq "[.hooks.$1[]?.hooks[]?.command | select(contains(\"$2\"))] | length" "$HOME/.claude/settings.json"; }
check "settings: lint-guard-pre registered once"      "$(cnt PreToolUse lint-guard-pre.sh)" "1"
check "settings: mem-pressure-guard registered once"  "$(cnt PreToolUse mem-pressure-guard.sh)" "1"
check "settings: lint-guard-post on PostToolUse"      "$(cnt PostToolUse lint-guard-post.sh)" "1"
check "settings: lint-guard-post on failure too"      "$(cnt PostToolUseFailure lint-guard-post.sh)" "1"
check "settings: other hooks and keys preserved"      "$(jq -r '.model + " " + (.hooks.PreToolUse[0].hooks[0].command)' "$HOME/.claude/settings.json")" "x other-hook.sh"
check "CLAUDE.md: block written once"                 "$(grep -c 'resource-guards:begin' "$HOME/.claude/CLAUDE.md")" "1"
grep -q 'keep me' "$HOME/.claude/CLAUDE.md" && pass "CLAUDE.md: existing text preserved" || fail "CLAUDE.md: existing text preserved"
[ -x "$HOME/.claude/hooks/go-slot-shim.sh" ] && pass "scripts copied" || fail "scripts copied"
[ -r "$HOME/.claude/hooks/mem-pressure-verdict.sh" ] && pass "pressure verdict copied beside the hook" || fail "pressure verdict copied beside the hook"
inst --uninstall >"$T/un.out" 2>&1 || { cat "$T/un.out"; fail "uninstall runs"; }
check "uninstall: hooks removed"          "$(cnt PreToolUse lint-guard-pre.sh)" "0"
check "uninstall: other hook kept"        "$(cnt PreToolUse other-hook.sh)" "1"
check "uninstall: CLAUDE.md block removed" "$(grep -c 'resource-guards' "$HOME/.claude/CLAUDE.md")" "0"

echo
if [ "$failures" -eq 0 ]; then echo "all resource-guards tests pass"; else echo "$failures resource-guards test(s) FAILED"; exit 1; fi
