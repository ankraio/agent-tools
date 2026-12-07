#!/usr/bin/env bash
# Install the resource guards: copy the hook scripts into ~/.claude/hooks,
# register them in ~/.claude/settings.json, put the go-slot shim in front of the
# Go toolchain, and add the rules block to ~/.claude/CLAUDE.md. It is idempotent, so run
# it again after pulling to upgrade. See README.md.
set -euo pipefail

SOURCE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
HOOKS_DIR="${HOME}/.claude/hooks"
SETTINGS="${HOME}/.claude/settings.json"
CLAUDE_MD="${HOME}/.claude/CLAUDE.md"
STAMP="$(date +%Y%m%dT%H%M%S)"

GO_BIN=""
DO_GO=true
DO_SETTINGS=true
DO_CLAUDE_MD=true
MODE=install

usage() {
  cat <<'EOF'
Usage: ./install.sh [options]
  --go-bin DIR     install the go-slot shim into this Go toolchain bin dir
                   (default: follow `go` on PATH to the real binary)
  --no-go-shim     do not touch any Go toolchain
  --no-settings    do not register hooks in ~/.claude/settings.json
  --no-claude-md   do not add the rules block to ~/.claude/CLAUDE.md
  --uninstall      remove hook registrations, the CLAUDE.md block and the go
                   shim (pass --go-bin if the toolchain is not on PATH); the
                   scripts in ~/.claude/hooks are left in place
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --go-bin) GO_BIN="${2:?--go-bin needs a directory}"; shift ;;
    --go-bin=*) GO_BIN="${1#--go-bin=}" ;;
    --no-go-shim) DO_GO=false ;;
    --no-settings) DO_SETTINGS=false ;;
    --no-claude-md) DO_CLAUDE_MD=false ;;
    --uninstall) MODE=uninstall ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 1 ;;
  esac
  shift
done

if [ "$(uname -s)" != "Darwin" ]; then
  echo "resource-guards reads macOS memory/CPU signals (sysctl, vm_stat); it requires macOS." >&2
  exit 1
fi
for dep in jq awk; do
  command -v "$dep" >/dev/null 2>&1 || { echo "Install $dep first (brew install $dep)." >&2; exit 1; }
done

# Hook registrations: event, script, timeout, status message.
REGISTRATIONS=(
  "PreToolUse|lint-guard-pre.sh|15|Checking machine-wide lint/typecheck lock"
  "PreToolUse|mem-pressure-guard.sh|15|Checking machine memory pressure"
  "PostToolUse|lint-guard-post.sh|10|"
  "PostToolUseFailure|lint-guard-post.sh|10|"
)

write_json() {  # write_json <file> <jq program> [jq args...]; backs up on change
  local file="$1" prog="$2"; shift 2
  local tmp="${file}.tmp.$$"
  jq "$@" "$prog" "$file" >"$tmp"
  if cmp -s "$tmp" "$file"; then rm -f "$tmp"; return 1; fi
  cp -p "$file" "${file}.bak-resource-guards-${STAMP}"
  mv -f "$tmp" "$file"
}

# ------------------------------------------------------------------ uninstall
if [ "$MODE" = uninstall ]; then
  if [ "$DO_SETTINGS" = true ] && [ -f "$SETTINGS" ]; then
    names='["lint-guard-pre.sh","mem-pressure-guard.sh","lint-guard-post.sh"]'
    if write_json "$SETTINGS" '
      .hooks |= (if . == null then null else with_entries(.value |= (
        map(.hooks |= map(select((.command // "") as $c | ($names | any(. as $n | $c | contains($n))) | not)))
        | map(select((.hooks | length) > 0))
      )) end)' --argjson names "$names"; then
      echo "Removed resource-guards hooks from $SETTINGS (backup beside it)."
    else
      echo "No resource-guards hooks registered in $SETTINGS."
    fi
  fi
  if [ "$DO_CLAUDE_MD" = true ] && [ -f "$CLAUDE_MD" ] && grep -q 'resource-guards:begin' "$CLAUDE_MD"; then
    cp -p "$CLAUDE_MD" "${CLAUDE_MD}.bak-resource-guards-${STAMP}"
    awk '/resource-guards:begin/{skip=1} !skip{print} /resource-guards:end/{skip=0}' "$CLAUDE_MD" >"${CLAUDE_MD}.tmp.$$"
    mv -f "${CLAUDE_MD}.tmp.$$" "$CLAUDE_MD"
    echo "Removed the resource-guards block from $CLAUDE_MD."
  fi
  if [ "$DO_GO" = true ] && [ -x "$HOOKS_DIR/go-slot-install.sh" ]; then
    if [ -n "$GO_BIN" ]; then "$HOOKS_DIR/go-slot-install.sh" --uninstall "$GO_BIN"
    elif command -v go >/dev/null 2>&1; then "$HOOKS_DIR/go-slot-install.sh" --uninstall
    else echo "No go on PATH; pass --go-bin to remove the go-slot shim."; fi
  fi
  echo "Uninstalled. Scripts remain in $HOOKS_DIR."
  exit 0
fi

# ------------------------------------------------------------------ gate
if [ "${RESOURCE_GUARDS_SKIP_TESTS:-0}" != 1 ]; then
  echo "Running tests..."
  if ! test_output="$("$SOURCE_DIR/test.sh" 2>&1)"; then
    echo "$test_output" >&2
    echo "Tests failed; nothing was installed." >&2
    exit 1
  fi
  echo "$test_output" | tail -1
fi

# ------------------------------------------------------------------ scripts
mkdir -p "$HOOKS_DIR" "${HOME}/.claude/locks" "${HOME}/.claude/logs"
# Keep a copy of a locally modified script before overwriting it.
preserve_previous() {
  local dest="$HOOKS_DIR/$(basename "$1")"
  if [ -f "$dest" ] && ! cmp -s "$SOURCE_DIR/$1" "$dest"; then
    cp -p "$dest" "${dest}.bak-${STAMP}"
    echo "  replaced $(basename "$1") (previous copy: $(basename "$1").bak-${STAMP})"
  fi
}
mode_for() { case "$1" in *.awk) echo 0644 ;; *) echo 0755 ;; esac; }
# Listed explicitly (not globbed), so a stray file in hooks/ is never installed.
for file in hooks/lint-guard-pre.sh hooks/lint-guard-post.sh hooks/lint-slot-classify.awk \
    hooks/lint-slot-procs.sh hooks/lint-slot-status.sh hooks/lint-slot-selftest.sh \
    hooks/mem-pressure-guard.sh hooks/mem-pressure-status.sh hooks/mem-pressure-verdict.sh \
    hooks/heavy-cmd-classify.awk \
    hooks/go-slot-shim.sh hooks/go-slot-status.sh hooks/go-slot-install.sh
do
  preserve_previous "${file}"; /usr/bin/install -m "$(mode_for "${file}")" "${SOURCE_DIR}/${file}" "${HOOKS_DIR}/$(basename "${file}")"
done
echo "Scripts installed in $HOOKS_DIR."

# ------------------------------------------------------------------ settings
if [ "$DO_SETTINGS" = true ]; then
  [ -f "$SETTINGS" ] || echo '{}' >"$SETTINGS"
  jq -e . "$SETTINGS" >/dev/null || { echo "$SETTINGS is not valid JSON; fix it first." >&2; exit 1; }
  added=0
  for reg in "${REGISTRATIONS[@]}"; do
    IFS='|' read -r event script timeout status <<<"$reg"
    if write_json "$SETTINGS" '
      if ([.hooks[$ev][]?.hooks[]?.command // empty] | any(contains($script))) then .
      else .hooks[$ev] = ((.hooks[$ev] // []) + [{
        matcher: "Bash",
        hooks: [({type: "command", command: ("\"$HOME\"/.claude/hooks/" + $script), timeout: ($timeout | tonumber)}
                 + (if $status == "" then {} else {statusMessage: $status} end))]
      }]) end' --arg ev "$event" --arg script "$script" --arg timeout "$timeout" --arg status "$status"; then
      echo "  registered $script on $event"
      added=$((added + 1))
    fi
  done
  [ "$added" -eq 0 ] && echo "Hooks already registered in $SETTINGS." || echo "Hooks registered in $SETTINGS (backup beside it)."
fi

# ------------------------------------------------------------------ CLAUDE.md
if [ "$DO_CLAUDE_MD" = true ]; then
  touch "$CLAUDE_MD"
  snippet="$SOURCE_DIR/CLAUDE-snippet.md"
  tmp="${CLAUDE_MD}.tmp.$$"
  if grep -q 'resource-guards:begin' "$CLAUDE_MD"; then
    awk -v f="$snippet" '
      /resource-guards:begin/ { while ((getline line < f) > 0) print line; skip = 1; next }
      /resource-guards:end/   { skip = 0; next }
      !skip { print }' "$CLAUDE_MD" >"$tmp"
  else
    { cat "$CLAUDE_MD"; [ -s "$CLAUDE_MD" ] && echo; cat "$snippet"; } >"$tmp"
  fi
  if cmp -s "$tmp" "$CLAUDE_MD"; then
    rm -f "$tmp"; echo "CLAUDE.md rules block already current."
  else
    cp -p "$CLAUDE_MD" "${CLAUDE_MD}.bak-resource-guards-${STAMP}"
    mv -f "$tmp" "$CLAUDE_MD"; echo "Rules block written to $CLAUDE_MD."
  fi
fi

# ------------------------------------------------------------------ go shim
if [ "$DO_GO" = true ]; then
  if [ -n "$GO_BIN" ]; then
    "$HOOKS_DIR/go-slot-install.sh" "$GO_BIN"
  elif command -v go >/dev/null 2>&1; then
    "$HOOKS_DIR/go-slot-install.sh"
  else
    echo "No go on PATH, so no go-slot shim installed. Re-run with --go-bin <toolchain>/bin."
  fi
fi

# ------------------------------------------------------------------ verify
"$HOOKS_DIR/lint-slot-selftest.sh" >/dev/null || { echo "Installed lint-slot self-test FAILED." >&2; exit 1; }
cat <<EOF

resource-guards installed. Status at any time:
  ~/.claude/hooks/lint-slot-status.sh
  ~/.claude/hooks/mem-pressure-status.sh
  ~/.claude/hooks/go-slot-status.sh
Restart running Claude sessions so they load the new hooks.
Also add your terminal app under System Settings > Privacy & Security > Developer Tools
(see README), so macOS stops scanning every freshly built test binary.
EOF
