# Decide whether a shell command line will INVOKE a lint/typecheck tool.
#
# Reads the raw command on stdin, prints "LINT" (and the token that decided it)
# when the command would actually run one, prints nothing otherwise.
#
# Why this is not a regex over the command text. The previous gate matched the
# whole string, so `gh issue comment 12 --body "... the biome format gate ..."`
# and `grep -rn golangci-lint` were classified as lint runs and denied. A tool
# named inside an argument is data. Only a tool in COMMAND POSITION is an
# invocation.
#
# The scan therefore walks each `;`/`&&`/`||`/`|`-separated segment, skips
# leading environment assignments, flags and transparent wrappers (sudo, env,
# xargs, docker, npx, ...), and looks at the first real command word. An
# unrecognised command stops that segment, because its arguments are data.
#
# Quoted spans are dropped before the walk, because quoting marks data. The
# exceptions are a command that contains a shell-eval construct (`sh -c`,
# `eval`, ...), where quoted text is turned back into code, and a span that
# itself contains a command substitution.

function basename(path,   n, parts) {
    n = split(path, parts, "/")
    return parts[n]
}

# Drop quoted spans, keeping any span that embeds a command substitution.
function strip_quotes(s,   out, i, c, quote, span) {
    out = ""
    span = ""
    quote = ""
    for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (quote == "") {
            if (c == "'" || c == "\"") { quote = c; span = "" }
            else out = out c
        } else if (c == quote) {
            # A span that builds a command keeps its contents; plain data does not.
            if (index(span, "$(") > 0 || index(span, "`") > 0) out = out " " span " "
            else out = out " "
            quote = ""
        } else {
            span = span c
        }
    }
    # An unterminated quote means we cannot tell data from code, so keep it all.
    if (quote != "") out = out " " span
    return out
}

BEGIN {
    RS = "\004"   # slurp stdin whole; command lines legitimately contain newlines

    # Executables that ARE a lint/typecheck run whenever they are invoked.
    split("golangci-lint tsc vue-tsc eslint mypy dmypy ruff pyright biome prettier staticcheck revive", tools, " ")
    for (i in tools) LINT_EXE[tools[i]] = 1

    # Commands that run another command: keep scanning past them.
    split("sudo doas env command time nice ionice nohup stdbuf xargs exec builtin " \
          "npx bunx pnpx uvx dotenv direnv " \
          "poetry uv pipx hatch rye pdm", wrappers, " ")
    for (i in wrappers) WRAPPER[wrappers[i]] = 1

    # Container runtimes put a subcommand, flags and an image reference between
    # themselves and the command they run, so the command position cannot be
    # tracked positionally. A containerised lint counts as the machine's one
    # running lint, so scan the whole segment for these.
    split("docker docker-compose podman nerdctl", containers, " ")
    for (i in containers) CONTAINER[containers[i]] = 1

    # Package managers: a lint run only when the script they run is a lint script.
    split("npm pnpm yarn bun", pkg, " ")
    for (i in pkg) PKG[pkg[i]] = 1

    split("lint lint:fix lint:ci typecheck type-check types check format-check " \
          "format:check lint-staged tsc vet", scripts, " ")
    for (i in scripts) LINT_SCRIPT[scripts[i]] = 1
}

{
    command = $0
}

END {
    # `sh -c '...'` and `eval` promote quoted text back to code, so leave quotes
    # in place for those and accept the coarser (deny-leaning) match.
    evalish = (command ~ /(^|[^A-Za-z0-9_.\/-])(sh|bash|zsh|dash|ksh|fish)([[:space:]]+-[A-Za-z]*)*[[:space:]]+-[A-Za-z]*c([[:space:]]|$)/) \
           || (command ~ /(^|[^A-Za-z0-9_.-])eval([[:space:]]|$)/)

    scan = evalish ? command : strip_quotes(command)

    # Segment separators become spaces around a sentinel so tokenising is trivial.
    gsub(/\|\||&&|;|\||\n|&/, " \001 ", scan)

    n = split(scan, token, /[[:space:]]+/)
    expect_command = 1          # at a command position?
    for (i = 1; i <= n; i++) {
        t = token[i]
        if (t == "") continue
        if (t == "\001") { expect_command = 1; continue }
        if (!expect_command) continue

        # Environment assignments and flags precede the command word.
        if (t ~ /^[A-Za-z_][A-Za-z0-9_]*=/) continue
        if (t ~ /^-/) continue
        # Redirections and their targets are not commands.
        if (t ~ /^[0-9]*[<>]/) continue

        base = basename(t)

        if (base in LINT_EXE) { print "LINT " base; exit }

        if (base in WRAPPER) continue          # keep scanning this segment

        if (base in CONTAINER) {
            for (j = i + 1; j <= n && token[j] != "\001"; j++) {
                if (token[j] == "" || token[j] ~ /^-/ || index(token[j], "=") > 0) continue
                inner = basename(token[j])
                if (inner in LINT_EXE) { print "LINT " base " " inner; exit }
                if (inner == "go" && token[j + 1] == "vet") { print "LINT " base " go vet"; exit }
            }
            expect_command = 0
            continue
        }

        if (base == "go") {
            # `go vet` is a lint; `go build` / `go test` / `go run` are not.
            for (j = i + 1; j <= n && token[j] != "\001"; j++) {
                if (token[j] == "") continue
                if (token[j] ~ /^-/) continue
                if (token[j] == "vet") { print "LINT go vet"; exit }
                break
            }
            expect_command = 0
            continue
        }

        if (base in PKG || base == "make" || base == "just" || base == "task") {
            for (j = i + 1; j <= n && token[j] != "\001"; j++) {
                if (token[j] == "") continue
                if (token[j] ~ /^-/) continue
                if (token[j] == "run" || token[j] == "exec" || token[j] == "dlx") continue
                if (token[j] in LINT_SCRIPT) { print "LINT " base " " token[j]; exit }
                break
            }
            expect_command = 0
            continue
        }

        # After an unrecognised command, everything is that command's data.
        expect_command = 0
    }
}
