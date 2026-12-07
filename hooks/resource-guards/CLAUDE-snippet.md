<!-- resource-guards:begin (managed by resource-guards/install.sh, edits here are overwritten) -->
## Machine resource guards

Several Claude sessions share this machine's CPU and memory. Three guards keep them from starving each other. Work with them, never around them.

**One lint or typecheck at a time.** A `PreToolUse` hook denies a lint or typecheck (`eslint`, `tsc`/`vue-tsc`, `golangci-lint`, `go vet`, `ruff`, `mypy`, `biome`, `prettier --check`, `npm run lint`...) while another one runs anywhere on the machine. Run them sequentially, never with `&`, parallel tool calls or concurrent subagents. Check or wait with the shared checker below. Never hand-roll a `pgrep -f` wait-loop, because two such loops match each other and wait forever.
```sh
~/.claude/hooks/lint-slot-status.sh          # what is running right now
~/.claude/hooks/lint-slot-status.sh --wait   # block until the machine is clear
```
The hook denies the WHOLE Bash command, so keep edits and the gated command in separate calls.

**No new heavy builds or tests under pressure.** A `PreToolUse` hook refuses to start a heavy build or test (`go test`, `go build`, `vitest`, `pnpm build`...) while memory pressure is high or the CPU is pinned. Wait with `~/.claude/hooks/mem-pressure-status.sh --wait`, then retry the same command. Do not background it or split it into parallel jobs.

**Whole-module Go runs queue for a slot.** When the Go toolchain carries the go-slot shim (`go` -> `~/.claude/hooks/go-slot-shim.sh`, real binary `go.real`), any `go build|test|vet|install` with a `...` pattern (a `make check` target or a pre-push gate, for example) takes one of the machine-wide slots (2 by default) and waits in FIFO order when they are all busy. Targeted runs (`go test ./internal/foo -run X`) never wait. It also adds `-ldflags=-w` to build/test/run (no DWARF, so macOS skips `dsymutil` and a `-race` test binary links about 4x faster) and nices heavy runs.
- A `go-slot: all N heavy Go slots busy, queued ...` line is the queue working, not a hang. Do not kill it, and do not bypass it to go faster.
- Check or wait with `~/.claude/hooks/go-slot-status.sh [--wait]`. The emergency bypass is `GO_SLOTS_DISABLE=1`. For a debugger that needs DWARF, build with `-c`/`-o` (those keep it) or set `GO_SLOT_KEEP_DWARF=1`.
- After upgrading or replacing the Go toolchain, re-run `~/.claude/hooks/go-slot-install.sh` or the limiter silently disappears.
<!-- resource-guards:end -->
