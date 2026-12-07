#!/bin/bash
# Install (or re-install after a toolchain upgrade) the go-slot shim into a Go
# toolchain: <bin>/go.real becomes the real binary, <bin>/go a symlink to
# go-slot-shim.sh. Idempotent. --uninstall restores the plain binary.
#
#   go-slot-install.sh [--uninstall] [<toolchain bin dir>]
#
# With no directory it follows `go` on PATH through any symlinks (Homebrew's
# /opt/homebrew/bin/go -> Cellar/.../libexec/bin/go) to the real binary and
# installs beside THAT, so every path that reaches the toolchain is covered.
# Re-run it after `brew upgrade go` or replacing the toolchain. An upgrade drops
# a plain `go` back in place and the limiter silently disappears.
set -eu
HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHIM="$HOOK_DIR/go-slot-shim.sh"
mode=install
[ "${1:-}" = "--uninstall" ] && { mode=uninstall; shift; }

# Walk a symlink chain to the directory holding the real go (or our shim link).
resolve_bin() {
  local p="$1" t
  for _ in 1 2 3 4 5 6 7 8; do
    [ -x "$(dirname "$p")/go.real" ] && { dirname "$p"; return; }
    [ -L "$p" ] || { dirname "$p"; return; }
    t="$(readlink "$p")"
    [ "$t" = "$SHIM" ] && { dirname "$p"; return; }
    case "$t" in /*) p="$t" ;; *) p="$(dirname "$p")/$t" ;; esac
  done
  dirname "$p"
}

if [ -n "${1:-}" ]; then
  BIN="$1"
else
  found="$(command -v go || true)"
  if [ -z "$found" ]; then
    echo "go-slot-install: no go on PATH; pass the toolchain's bin dir, e.g." >&2
    echo "  $0 /path/to/go/bin" >&2
    exit 1
  fi
  BIN="$(resolve_bin "$found")"
fi
BIN="$(cd "$BIN" && pwd -P)"
cd "$BIN"

if [ "$mode" = uninstall ]; then
  [ -x go.real ] || { echo "go-slot shim not installed in $BIN"; exit 0; }
  # Atomic swap back, so nothing ever sees a missing `go`.
  cp -p go.real go.restore && mv -f go.restore go && rm -f go.real
  echo "restored plain go in $BIN"; exit 0
fi

if [ -L go ] && [ "$(readlink go)" = "$SHIM" ] && [ -x go.real ]; then
  echo "go-slot shim already installed in $BIN ($(./go.real version))"; exit 0
fi
if [ ! -f go ] || [ -L go ]; then
  echo "go-slot-install: $BIN/go is not a regular file; pass the directory holding the real go binary" >&2
  exit 1
fi
# A toolchain upgrade leaves a new real `go`; it replaces any old go.real.
ln -f go go.real
ln -sfn "$SHIM" go.shim && mv -f go.shim go
echo "installed go-slot shim in $BIN ($(./go.real version))"
