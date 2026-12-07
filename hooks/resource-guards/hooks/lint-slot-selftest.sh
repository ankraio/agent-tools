#!/bin/bash
# Boundary tests for the lint-slot classifier.
#
# The LINT cases must keep being denied. The machine rule is real, and a
# classifier that lets two lints run is worse than the bug it replaced.
# The CLEAR cases are the regression. Every one of them was denied by the old
# whole-string regex while running no lint at all.
set -u

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLASSIFY="$HOOK_DIR/lint-slot-classify.awk"
failures=0

check() {
  local want="$1" cmd="$2" got
  got=$(printf '%s' "$cmd" | awk -f "$CLASSIFY")
  local verdict="CLEAR"
  [ -n "$got" ] && verdict="LINT"
  if [ "$verdict" != "$want" ]; then
    printf 'FAIL  want=%-5s got=%-5s  %s\n' "$want" "$verdict" "$cmd"
    failures=$((failures + 1))
  else
    printf 'ok    %-5s  %s\n' "$verdict" "${cmd:0:96}"
  fi
}

echo "--- must be recognised as a lint/typecheck run ---"
check LINT 'pnpm lint'
check LINT 'pnpm run lint'
check LINT 'npm run typecheck'
check LINT 'yarn run type-check'
check LINT 'cd web && pnpm format-check'
check LINT 'cd go && go vet ./...'
check LINT 'go vet ./internal/...'
check LINT 'make lint'
check LINT 'make typecheck'
check LINT 'golangci-lint run'
check LINT 'npx eslint src/'
check LINT './node_modules/.bin/tsc --noEmit'
check LINT 'vue-tsc --noEmit'
check LINT 'ruff check .'
check LINT 'mypy app/'
check LINT 'biome check .'
check LINT 'prettier --check src/'
check LINT 'docker run --rm -v "$PWD":/src golang:1.26 golangci-lint run'
check LINT 'sudo -E env FOO=1 eslint .'
check LINT 'sh -c "cd go && go vet ./..."'
check LINT 'CGO_ENABLED=0 go vet ./...'
check LINT 'go build ./... && go vet ./...'
check LINT 'pytest -q; ruff format .'

echo
echo "--- must NOT be treated as a lint run (regressions from a whole-string regex) ---"
# A tool named inside a quoted argument is data, not an invocation.
check CLEAR 'gh issue comment 12 --body "web main is red: the last merge broke the biome format gate"'
check CLEAR 'git commit -m "fix(ci): satisfy golangci-lint on the new route"'
check CLEAR 'gh pr create --title "chore: run eslint in CI" --body "adds pnpm lint"'
check CLEAR 'gh issue close 12 --comment "the tsc typecheck gate is green now"'
# Read-only inspection of source that mentions the tools.
check CLEAR 'grep -rn golangci-lint .github/'
check CLEAR 'rg "pnpm lint" package.json'
check CLEAR 'cat .golangci.yml'
check CLEAR 'cd repo && grep -rn eslint src/'
# Builds and tests are gated by other rules, not by this one.
check CLEAR 'go build ./...'
check CLEAR 'go test -race ./...'
check CLEAR 'cd go && go build ./... && go test ./...'
check CLEAR 'pnpm test'
check CLEAR 'pnpm run build'
check CLEAR 'gofmt -l .'
# A wait-loop that names the tools must never be a lint itself.
check CLEAR 'until ~/.claude/hooks/lint-slot-status.sh --quiet; do sleep 20; done'
check CLEAR 'pgrep -fl "eslint|vue-tsc|golangci-lint|mypy|ruff|pyright"'
check CLEAR 'echo "waiting for golangci-lint to finish"'

echo
echo "--- process detection (synthetic ps table) ---"
# Columns: pid ppid comm args. The 6xxx rows are false positives, and the first
# two of them livelocked every agent on the machine. The 7xxx rows are real runs
# that must never be missed, because letting a second lint start is the failure
# this gate exists to prevent.
ps_fixture=$(mktemp)
cat > "$ps_fixture" <<'PS'
6000 1 /bin/sh /bin/sh -c cd go && go vet ./... && go build ./... && go test -race ./...
6001 1 /bin/zsh /bin/zsh -c until pgrep -fl eslint golangci-lint; do sleep 20; done
6002 1 /System/Library/PrivateFrameworks/BiomeStreams.framework/Support/BiomeAgent /System/Library/PrivateFrameworks/BiomeStreams.framework/Support/BiomeAgent
6003 1 /usr/libexec/biometrickitd /usr/libexec/biometrickitd
6004 1 go go test -race ./...
6005 1 (vet) (vet)
6006 1 node node /repo/node_modules/typescript/lib/tsserver.js --stdio
7000 1 go go vet ./...
7001 1 node node /repo/node_modules/.bin/../eslint/bin/eslint.js .
7002 1 node node /repo/node_modules/typescript/bin/tsc --noEmit
7003 1 /opt/homebrew/bin/golangci-lint golangci-lint run ./...
7004 1 ruff ruff check .
7005 1 /ws/toolchains/go/bin/go.real /ws/toolchains/go/bin/go.real vet ./...
6007 1 /ws/toolchains/go/bin/go.real /ws/toolchains/go/bin/go.real test -ldflags=-w -race ./...
7006 1 /private/tmp/lin /private/tmp/lint-tools/golangci-lint-2.12.2-darwin-arm64/golangci-lint run ./...
7007 1 /Users/dev/.cach /Users/dev/.cache/lint-tools/bin/golangci-lint run --new-from-rev=origin/main ./...
6008 1 /private/tmp/bui /private/tmp/build-tools/go/bin/go test ./...
PS

expect_proc() {
  local want="$1" pid="$2" label="$3" got
  got=$(LINT_SLOT_PS_INPUT="$ps_fixture" "$HOOK_DIR/lint-slot-procs.sh" | awk -v p="$pid" '$1==p')
  local verdict="CLEAR"; [ -n "$got" ] && verdict="LINT"
  if [ "$verdict" != "$want" ]; then
    printf 'FAIL  want=%-5s got=%-5s  pid %s: %s\n' "$want" "$verdict" "$pid" "$label"
    failures=$((failures + 1))
  else
    printf 'ok    %-5s  pid %s: %s\n' "$verdict" "$pid" "$label"
  fi
}

expect_proc CLEAR 6000 'sh -c wrapper whose command line names "go vet"'
expect_proc CLEAR 6001 'another agent parked in a pgrep wait-loop'
expect_proc CLEAR 6002 "Apple's BiomeAgent"
expect_proc CLEAR 6003 'biometrickitd'
expect_proc CLEAR 6004 'go test -race (a test run, not a lint)'
expect_proc CLEAR 6005 "go test's internal (vet) pass"
expect_proc CLEAR 6006 'idle tsserver language server'
expect_proc LINT  7000 'a real go vet'
expect_proc LINT  7001 'node-hosted eslint (eslint.js)'
expect_proc LINT  7002 'node-hosted tsc'
expect_proc LINT  7003 'golangci-lint'
expect_proc LINT  7004 'ruff check'
expect_proc LINT  7005 'go vet behind the go-slot shim (go.real)'
expect_proc CLEAR 6007 'go test behind the go-slot shim (go.real)'
expect_proc LINT  7006 'pinned golangci-lint from /private/tmp (ps truncates comm)'
expect_proc LINT  7007 'pinned golangci-lint from a home-dir cache (ps truncates comm)'
expect_proc CLEAR 6008 'go test from a long toolchain path (ps truncates comm)'
rm -f "$ps_fixture"

echo "--- the lock path: only a live directory lock blocks ---"
# Drives the real pre-hook in a throwaway HOME with no lint running, so the
# only thing that can deny is the lock path itself. An empty regular file at the
# lock path once denied every lint on the machine, twice, while
# lint-slot-status.sh reported CLEAR.
lock_home=$(mktemp -d "${TMPDIR:-/tmp}/lint-slot-lock-selftest.XXXXXX")
empty_ps=$(mktemp "${TMPDIR:-/tmp}/lint-slot-lock-ps.XXXXXX")
lock_path="$lock_home/.claude/locks/lint-typecheck.lock"
run_gate() {
  printf '{"tool_input":{"command":"golangci-lint run"},"session_id":"%s"}' "$1" |
    HOME="$lock_home" LINT_SLOT_PS_INPUT="$empty_ps" "$HOOK_DIR/lint-guard-pre.sh"
}
expect_gate() {
  local want="$1" label="$2" session="$3" out verdict="ALLOW"
  out=$(run_gate "$session")
  printf '%s' "$out" | grep -q '"permissionDecision": *"deny"' && verdict="DENY"
  if [ "$verdict" != "$want" ]; then
    printf 'FAIL  want=%-5s got=%-5s  %s\n' "$want" "$verdict" "$label"
    failures=$((failures + 1))
  elif [ "$want" = ALLOW ] && [ "$(cat "$lock_path/session" 2>/dev/null)" != "$session" ]; then
    printf 'FAIL  allowed but the lock is not a directory owned by %s: %s\n' "$session" "$label"
    failures=$((failures + 1))
  else
    printf 'ok    %-5s  %s\n' "$verdict" "$label"
  fi
}
mkdir -p "$(dirname "$lock_path")"
: > "$lock_path"
expect_gate ALLOW 'an empty regular file at the lock path is cleared and the lock taken' selftest-file
grep -q 'removed a non-directory at the lint lock path' "$lock_home/.claude/logs/lint-guard.log" 2>/dev/null \
  && echo 'ok    LOGGED a cleared stray file is recorded in lint-guard.log' \
  || { echo 'FAIL  a cleared stray file is not recorded in lint-guard.log'; failures=$((failures + 1)); }
rm -rf "$lock_path"
ln -s "$lock_home/nowhere" "$lock_path"
expect_gate ALLOW 'a dangling symlink at the lock path is cleared and the lock taken' selftest-link
rm -rf "$lock_path"
mkdir "$lock_path"; printf 'other-session' > "$lock_path/session"; printf '%s' "$$" > "$lock_path/pid"
expect_gate DENY 'a fresh directory lock of another live session still blocks' selftest-third
rm -rf "$lock_home" "$empty_ps"

echo "--- the lock is released by the call that took it ---"
# The post hook used to re-classify with a narrower regex than the pre hook's,
# so these commands took the lock and never released it. Each one stranded every
# other session for the 15-minute backstop with nothing linting. 'pnpm -s
# typecheck' was seen doing this live more than once.
rel_home=$(mktemp -d "${TMPDIR:-/tmp}/lint-release-selftest.XXXXXX")
rel_ps=$(mktemp "${TMPDIR:-/tmp}/lint-release-ps.XXXXXX")
rel_lock="$rel_home/.claude/locks/lint-typecheck.lock"
hook_input() {  # command session tool_use_id
  jq -cn --arg c "$1" --arg s "$2" --arg id "$3" \
    '{tool_input:{command:$c},session_id:$s} + (if $id == "" then {} else {tool_use_id:$id} end)'
}
pre() { hook_input "$@" | HOME="$rel_home" LINT_SLOT_PS_INPUT="$rel_ps" "$HOOK_DIR/lint-guard-pre.sh" >/dev/null; }
post() { hook_input "$@" | HOME="$rel_home" "$HOOK_DIR/lint-guard-post.sh"; }
expect_lock() {
  local want="$1" label="$2" got="FREE"
  [ -d "$rel_lock" ] && got="HELD"
  if [ "$got" != "$want" ]; then
    printf 'FAIL  want=%-5s got=%-5s  %s\n' "$want" "$got" "$label"
    failures=$((failures + 1))
  else
    printf 'ok    %-5s  %s\n' "$got" "$label"
  fi
}
# The tilde is the literal command text an agent sends, not a path to expand.
# shellcheck disable=SC2088
for cmd in 'pnpm -s typecheck' 'pnpm --silent lint' 'npm run -s typecheck' 'make check' 'just lint' \
           'staticcheck ./...' 'prettier --write src/' 'yarn types' \
           '~/.claude/hooks/lint-slot-status.sh --wait >/dev/null && npx biome check .'; do
  rm -rf "$rel_lock"
  pre "$cmd" sess-a toolu_A
  expect_lock HELD "pre takes the lock: $cmd"
  post "$cmd" sess-a toolu_A
  expect_lock FREE "post releases it on the same tool_use_id: $cmd"
  # A lock taken by an older pre hook carries no id. The fallback must use the
  # pre hook's own classifier, so the same command releases it.
  rm -rf "$rel_lock"; pre "$cmd" sess-a ""
  post "$cmd" sess-a ""
  expect_lock FREE "no id on either side, the classifier fallback releases it: $cmd"
done

rm -rf "$rel_lock"
pre 'pnpm lint' sess-a toolu_A
post 'ls -la' sess-a toolu_B
expect_lock HELD 'a parallel call of the same session finishing first does not release a running lint'
post 'pnpm lint' sess-b toolu_A
expect_lock HELD "another session's post hook never releases the lock"
post 'pnpm lint' sess-a toolu_A
expect_lock FREE 'the call that took the lock releases it'
rm -rf "$rel_lock"
pre 'go vet ./...' sess-a ""
post 'ls -la' sess-a ""
expect_lock HELD 'with no ids, a non-lint command of the same session does not release'
post 'go vet ./...' sess-a ""
expect_lock FREE 'with no ids, the lint command releases'

echo "--- lint-slot-status.sh: the caller's own session's lock does not block it ---"
# In `lint-slot-status.sh --wait && <lint>` the gate takes the lock for the whole
# command before the inner --wait runs, so the wait used to wait on itself until
# the backstop (seen live, with two other sessions parked behind it).
expect_status() {
  local want="$1" sid="$2" label="$3" got="BUSY"
  HOME="$rel_home" LINT_SLOT_PS_INPUT="$rel_ps" CLAUDE_CODE_SESSION_ID="$sid" \
    "$HOOK_DIR/lint-slot-status.sh" --quiet && got="CLEAR"
  if [ "$got" != "$want" ]; then
    printf 'FAIL  want=%-5s got=%-5s  %s\n' "$want" "$got" "$label"
    failures=$((failures + 1))
  else
    printf 'ok    %-5s  %s\n' "$got" "$label"
  fi
}
rm -rf "$rel_lock"; mkdir -p "$rel_lock"
printf 'sess-a' > "$rel_lock/session"; printf '%s' "$$" > "$rel_lock/pid"
expect_status CLEAR sess-a "the lock's own session is not blocked (the gate would clear it)"
expect_status BUSY  sess-b "another session is still blocked by a fresh live lock"
expect_status BUSY  ""     'outside Claude Code (no session id) a fresh live lock still blocks'
rm -rf "$rel_home" "$rel_ps"

echo
if [ "$failures" -eq 0 ]; then
  echo "all lint-slot classifier cases pass"
else
  echo "$failures case(s) FAILED"
fi
exit $([ "$failures" -eq 0 ] && echo 0 || echo 1)
