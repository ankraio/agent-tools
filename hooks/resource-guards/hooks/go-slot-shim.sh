#!/bin/bash
# `go` shim: a machine-wide slot limiter for whole-module Go runs.
#
# Installed by go-slot-install.sh as <toolchain>/bin/go (a symlink to this file)
# with the real binary beside it as <toolchain>/bin/go.real. Every `go` on PATH
# resolves to it, so this is the one choke point that sees agents' direct runs,
# `make` targets and pre-push gates alike. The PreToolUse guards only ever see
# the Bash command TEXT, and `git push` names no tool.
#
# Why: five sessions once pushed to the same large Go monorepo within minutes.
# Each pre-push gate ran `go vet/build/test -race ./...` with 12 compile workers,
# so ~60 workers fought over 12 cores (load 53), every gate took 5x longer, and
# macOS popped a "Verifying <pkg>.test" dialog because it could not scan new
# binaries fast enough. Queueing finishes the FIRST gate sooner and the last one
# no later.
#
# What it does:
#   * Whole-module runs (`go build|test|vet|install` with a `...` pattern) take one
#     of $GO_SLOTS machine-wide slots (default 2) and wait FIFO when all
#     are busy. Targeted runs (`go test ./internal/foo -run X`) never wait, so
#     fast iteration is never stuck behind a 20-minute gate.
#   * A slot is owned by a PID. This script `exec`s the real go (same PID), so the
#     slot frees itself the moment that process dies. Nothing to clean up, and a
#     SIGKILLed run cannot leak a slot.
#   * Nested go calls (a test that shells out to `go build`) inherit the parent's
#     slot via $GO_SLOT_HELD instead of queueing behind it (which would deadlock).
#   * build/test/run get `-ldflags=-w` unless the caller set ldflags or asked for
#     a debuggable binary (-c / -o). Without DWARF the macOS linker skips
#     dsymutil. A -race test binary for one large package linked in 5 s
#     instead of 21 s.
#   * Heavy runs are niced so the UI, browser and Claude sessions stay responsive.
#
# Overrides (process env, so a prefix works here):
#   GO_SLOTS=N            slot count (or put N in ~/.claude/locks/go-slots.conf)
#   GO_SLOTS_DISABLE=1    bypass the queue entirely
#   GO_SLOT_KEEP_DWARF=1  do not add -ldflags=-w
#   GO_SLOT_NICE=N        nice level for heavy runs (default 10, 0 = off)
# Status / wait: ~/.claude/hooks/go-slot-status.sh [--wait]

# Find go.real beside whichever link in the chain the installer replaced. PATH
# may reach us through more than one symlink (Homebrew: /opt/homebrew/bin/go ->
# Cellar/go/<v>/libexec/bin/go -> this file), so walk the chain.
REAL=""
p="${BASH_SOURCE[0]}"
for _ in 1 2 3 4 5 6 7 8; do
  if [ -x "$(dirname "$p")/go.real" ]; then REAL="$(dirname "$p")/go.real"; break; fi
  [ -L "$p" ] || break
  t="$(readlink "$p")"
  case "$t" in /*) p="$t" ;; *) p="$(dirname "$p")/$t" ;; esac
done
if [ -z "$REAL" ]; then
  echo "go-slot shim: no go.real beside ${BASH_SOURCE[0]}; re-run ~/.claude/hooks/go-slot-install.sh" >&2
  exit 127
fi

# ---- classify: subcommand and whether this is a whole-module run ----
sub=""; heavy=0; wants_debug=0; has_ldflags=0
skip_next=0
for a in "$@"; do
  if [ "$skip_next" = 1 ]; then skip_next=0; continue; fi
  if [ -z "$sub" ]; then
    case "$a" in
      -C) skip_next=1; continue ;;
      -*) continue ;;
      *) sub="$a"; continue ;;
    esac
  fi
  case "$a" in
    -c|-o|-o=*) wants_debug=1 ;;
    -ldflags|-ldflags=*|--ldflags|--ldflags=*) has_ldflags=1 ;;
    -*) ;;
    *...*) heavy=1 ;;
  esac
done
case "$sub" in build|test|vet|install) ;; *) heavy=0 ;; esac
case "${GOFLAGS:-}" in *ldflags*) has_ldflags=1 ;; esac

# ---- -ldflags=-w for build/test/run (no dsymutil pass on macOS) ----
args=("$@")
if [ "${GO_SLOT_KEEP_DWARF:-0}" != 1 ] && [ "$has_ldflags" = 0 ] && [ "$wants_debug" = 0 ]; then
  case "$sub" in
    build|test|run)
      # Insert right after the subcommand, before any `--` / test-binary args.
      new=(); done_ins=0
      for a in "$@"; do
        new+=("$a")
        if [ "$done_ins" = 0 ] && [ "$a" = "$sub" ]; then new+=("-ldflags=-w"); done_ins=1; fi
      done
      args=("${new[@]}")
      ;;
  esac
fi

run_real() {
  local n="${GO_SLOT_NICE:-10}"
  if [ "$heavy" = 1 ] && [ "$n" != 0 ]; then
    exec /usr/bin/nice -n "$n" "$REAL" "${args[@]}"
  fi
  exec "$REAL" "${args[@]}"
}

# Pass-through: not heavy, disabled, or already inside a slot holder.
if [ "$heavy" = 0 ] || [ "${GO_SLOTS_DISABLE:-0}" = 1 ] || [ -n "${GO_SLOT_HELD:-}" ]; then
  run_real
fi

# ---- acquire a slot ----
BASE="$HOME/.claude/locks/go-slots"
QUEUE="$BASE/queue"
mkdir -p "$QUEUE" 2>/dev/null
slots="${GO_SLOTS:-}"
[ -z "$slots" ] && [ -r "$HOME/.claude/locks/go-slots.conf" ] && slots=$(tr -dc '0-9' <"$HOME/.claude/locks/go-slots.conf")
case "$slots" in ''|*[!0-9]*|0) slots=2 ;; esac

# A holder is alive while its PID runs a go binary (guards against PID reuse).
holder_alive() {
  local pid comm
  pid=$(cat "$1/pid" 2>/dev/null) || return 1
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || return 1
  comm=$(ps -o comm= -p "$pid" 2>/dev/null)
  case "${comm##*/}" in go|go.real|nice|go-slot-shim.sh|bash) return 0 ;; esac
  return 1
}

ticket="$QUEUE/$(date +%s)$(printf '%06d' $((RANDOM * 30 + RANDOM % 30))).$$"
printf '%s\n' "$$" >"$ticket"
trap 'rm -f "$ticket"' EXIT INT TERM HUP

announced=0; last_note=0; started=$(date +%s)
while :; do
  # Reap dead holders and dead waiters.
  free=()
  for i in $(seq 1 "$slots"); do
    s="$BASE/slot-$i"
    if [ -d "$s" ] && ! holder_alive "$s"; then rm -rf "$s"; fi
    [ -d "$s" ] || free+=("$s")
  done
  for t in "$QUEUE"/*; do
    [ -e "$t" ] || continue
    p="${t##*.}"
    kill -0 "$p" 2>/dev/null || rm -f "$t"
  done

  # FIFO: only the oldest <free-count> waiters may take a slot.
  rank=0
  for t in $(ls "$QUEUE" 2>/dev/null | sort); do
    [ "$QUEUE/$t" = "$ticket" ] && break
    rank=$((rank + 1))
  done
  if [ "$rank" -lt "${#free[@]}" ]; then
    for s in "${free[@]}"; do
      if mkdir "$s" 2>/dev/null; then
        printf '%s\n' "$$" >"$s/pid"
        printf '%s\n' "$PWD" >"$s/cwd"
        printf '%s\n' "go ${*}" | cut -c1-200 >"$s/cmd"
        date +%s >"$s/since"
        rm -f "$ticket"; trap - EXIT INT TERM HUP
        now=$(date +%s)
        [ "$announced" = 1 ] && echo "go-slot: got $(basename "$s") after $((now - started))s" >&2
        export GO_SLOT_HELD="$(basename "$s")"
        run_real
      fi
    done
  fi

  now=$(date +%s)
  if [ "$announced" = 0 ] || [ $((now - last_note)) -ge 120 ]; then
    {
      echo "go-slot: all $slots heavy Go slots busy, queued (position $((rank + 1))), waiting $((now - started))s. Holders:"
      for i in $(seq 1 "$slots"); do
        s="$BASE/slot-$i"
        [ -d "$s" ] && echo "  slot-$i pid $(cat "$s/pid" 2>/dev/null) for $((now - $(cat "$s/since" 2>/dev/null || echo "$now")))s in $(cat "$s/cwd" 2>/dev/null): $(cat "$s/cmd" 2>/dev/null)"
      done
      echo "  (this is expected: queueing beats running every gate at once. Bypass: GO_SLOTS_DISABLE=1)"
    } >&2
    announced=1; last_note=$now
  fi
  sleep 2
done
