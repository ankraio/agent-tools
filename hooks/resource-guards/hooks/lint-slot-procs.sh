#!/bin/bash
# Print the lint/typecheck processes actually running on this machine, one per
# line as "<pid>  <command line>". Prints nothing when the machine is clear.
#
# It matches the EXECUTABLE, never the command line. `pgrep -fl 'go vet'` used
# to match:
#   * the `/bin/sh -c 'cd go && go vet ./... && go build ./... && go test ...'`
#     wrapper for the entire run, long after the vet phase had finished, and
#   * any other agent parked in a wait-loop that names the tools, so two waiters
#     satisfied each other's predicate forever.
# A shell is not a lint. Only the tool process itself counts, which is also why
# `biome` no longer matches Apple's BiomeAgent or biometrickitd.
#
# Node-hosted tools are the case worth being careful about. eslint runs as
# `node .../node_modules/eslint/bin/eslint.js .`, so the executable is `node`
# and the tool is only visible as the script it was handed. Missing those would
# let two lints run at once, which is the failure this gate exists to prevent,
# so the script argument is resolved to a tool name rather than pattern-matched.
#
# Set LINT_SLOT_PS_INPUT to a file of `pid ppid comm args` rows to test the
# classification without spawning real tools.
set -u

if [ -n "${LINT_SLOT_PS_INPUT:-}" ]; then
    ps_source() { cat "$LINT_SLOT_PS_INPUT"; }
else
    ps_source() { ps -axo pid=,ppid=,comm=,args= 2>/dev/null; }
fi

ps_source | awk -v self="$$" -v parent="${PPID:-0}" '
function basename(path,   n, parts) {
    n = split(path, parts, "/")
    return parts[n]
}
# eslint.js -> eslint, tsc.mjs -> tsc
function tool_name(path,   b) {
    b = basename(path)
    sub(/\.(js|mjs|cjs|py)$/, "", b)
    return b
}
BEGIN {
    split("golangci-lint tsc vue-tsc eslint mypy ruff pyright biome prettier staticcheck revive", t, " ")
    for (i in t) LINT[t[i]] = 1
    split("node bun deno python python3 pypy", h, " ")
    for (i in h) HOST[h[i]] = 1
}
{
    pid = $1; ppid = $2; comm = $3
    if (pid == self || pid == parent || ppid == self) next

    args = $0
    sub(/^[[:space:]]*[0-9]+[[:space:]]+[0-9]+[[:space:]]+[^[:space:]]+[[:space:]]+/, "", args)

    # macOS ps truncates every column but the last to 16 characters, so comm
    # reads "/private/tmp/lin" for a lint run from a long path. The executable
    # in args (argv[0]) is never truncated; comm is only the fallback.
    split(args, argv, /[[:space:]]+/)
    base = basename(argv[1] != "" ? argv[1] : comm)

    # Editor/IDE language servers and lint daemons idle all day; they are not runs.
    if (args ~ /tsserver|langserver|language-server|lsp|eslint_d|dmypy|--watch|Code Helper|Visual Studio/) next

    # `go test` runs a built-in vet pass that surfaces as "(vet)"; that belongs
    # to a test run, which this gate does not cover.
    if (base == "(vet)") next

    hit = 0; why = ""
    if (base in LINT) { hit = 1; why = base }
    # A toolchain with the go-slot shim installed runs as go.real, often via nice.
    else if ((base == "go" || base == "go.real") && args ~ /(^|[\/[:space:]])go(\.real)?[[:space:]]+(-ldflags=-w[[:space:]]+)?vet([[:space:]]|$)/) { hit = 1; why = "go vet" }
    else if (base in HOST) {
        # The tool is the first non-flag argument the interpreter was handed.
        n = split(args, a, /[[:space:]]+/)
        for (i = 2; i <= n; i++) {
            if (a[i] == "" || a[i] ~ /^-/) continue
            candidate = tool_name(a[i])
            if (candidate in LINT) { hit = 1; why = candidate }
            break
        }
    }

    if (hit) printf "%s  [%s] %s\n", pid, why, substr(args, 1, 150)
}'
