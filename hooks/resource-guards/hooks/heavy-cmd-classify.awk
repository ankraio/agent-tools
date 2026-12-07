# Decide whether a shell command line will INVOKE a heavy build/test workload.
#
# Reads the raw command on stdin, prints "HEAVY" (and the token that decided it)
# when the command would actually run one, prints nothing otherwise.
#
# Adapted from lint-slot-classify.awk. The scanning machinery (command-position
# walk, quote stripping, wrapper/container handling) is deliberately identical,
# because it already encodes the fix for a text-matching bug. A tool NAMED in an
# argument is data. Only a tool in COMMAND POSITION is a run.
#
# Why this is not a regex over the command text. A whole-string match denies
# `gh pr comment 1 --body "ran go test ./..."` and `grep -rn vitest`, which run
# nothing heavy at all.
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

    # Executables that ARE a heavy build/test run whenever they are invoked.
    split("vitest jest playwright pytest cargo gradle mvn webpack rollup esbuild " \
          "turbo nx bazel ninja cmake", tools, " ")
    for (i in tools) HEAVY_EXE[tools[i]] = 1

    # Commands that run another command: keep scanning past them.
    split("sudo doas env command time nice ionice nohup stdbuf xargs exec builtin " \
          "npx bunx pnpx uvx dotenv direnv " \
          "poetry uv pipx hatch rye pdm", wrappers, " ")
    for (i in wrappers) WRAPPER[wrappers[i]] = 1

    # Container runtimes put a subcommand, flags and an image reference between
    # themselves and the command they run, so the command position cannot be
    # tracked positionally. A containerised build costs this machine the same
    # CPU and memory, so scan the whole segment for these.
    split("docker docker-compose podman nerdctl", containers, " ")
    for (i in containers) CONTAINER[containers[i]] = 1

    # Package managers are a heavy run only when the script they run is one.
    split("npm pnpm yarn bun", pkg, " ")
    for (i in pkg) PKG[pkg[i]] = 1

    split("test test:unit test:e2e test:ci tests build build:prod compile " \
          "e2e bench coverage", scripts, " ")
    for (i in scripts) HEAVY_SCRIPT[scripts[i]] = 1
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

        if (base in HEAVY_EXE) { print "HEAVY " base; exit }

        if (base in WRAPPER) continue          # keep scanning this segment

        if (base in CONTAINER) {
            for (j = i + 1; j <= n && token[j] != "\001"; j++) {
                if (token[j] == "" || token[j] ~ /^-/ || index(token[j], "=") > 0) continue
                inner = basename(token[j])
                if (inner in HEAVY_EXE) { print "HEAVY " base " " inner; exit }
                if (inner == "go" && (token[j+1] == "build" || token[j+1] == "test")) { print "HEAVY " base " go " token[j+1]; exit }
            }
            expect_command = 0
            continue
        }

        if (base == "go") {
            # `go build` / `go test` / `go run` are the heavy ones.
            # `go vet` is a lint and belongs to the lint slot, not here.
            for (j = i + 1; j <= n && token[j] != "\001"; j++) {
                if (token[j] == "") continue
                if (token[j] ~ /^-/) continue
                if (token[j] == "build" || token[j] == "test" || token[j] == "run") {
                    print "HEAVY go " token[j]; exit
                }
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
                if (token[j] in HEAVY_SCRIPT) { print "HEAVY " base " " token[j]; exit }
                break
            }
            expect_command = 0
            continue
        }

        # After an unrecognised command, everything is that command's data.
        expect_command = 0
    }
}
