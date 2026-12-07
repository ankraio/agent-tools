# resource-guards

Machine-wide CPU and memory guards for a Mac that runs several Claude Code
sessions at once. Without them, parallel agents each start a full lint, build or
test run, and the machine spends its time context-switching and paging instead
of finishing any of them.

There are three guards. Each one works on its own.

1. **Lint slot.** Only one lint or typecheck runs on the machine at a time.
2. **Pressure guard.** No new heavy build or test starts while the machine is
   already thrashing on memory or pinned on CPU.
3. **Go slots.** A `go` shim queues whole-module Go runs into a small number of
   machine-wide FIFO slots, whoever starts them.

Requires macOS, `bash`, `jq` and `awk`. The pressure guard reads macOS-only
signals (`sysctl`, `vm_stat`, `top -l`), so the installer refuses to run
anywhere else.

## Why

Five background sessions once pushed to the same large Go monorepo within a few
minutes. Each pre-push gate ran `go vet ./... && go build ./... && go test -race ./...`
with 12 compile workers, so about 60 workers fought over 12 cores (load 53).
Every gate took about 5x longer than it would have alone, and macOS kept popping
a "Verifying `<pkg>.test`..." dialog, because Gatekeeper's first-run scan of each
freshly linked test binary was starved of CPU.

The `PreToolUse` guards never saw it coming. They read the Bash command text,
and `git push` names no build tool. The fix had to sit where every Go run
passes, whoever starts it, which is why the Go slots are a shim in the toolchain
and not another hook.

Another time a 12-core, 32 GB Mac sat at load 114 with 0.28% idle, but 71% of
that was system time. RAM was exhausted, 16 GB sat in the compressor and swap
was full, so the kernel was shuffling pages instead of running anyone's build.
Starting one more `go test` at that point makes every running job slower and
none of them finish sooner. That is the pressure guard.

The lint slot has the oldest scar. Agents told to "wait until no lint is
running" each wrote a `pgrep -f 'eslint|golangci-lint|...'` loop. `pgrep -f`
matches whole command lines, so every waiting loop matched every other waiting
loop, and two agents waited for each other forever while nothing was linting.
That is why the guards ship their own status scripts and match executables
rather than text.

## Configure it

There are no placeholders to fill in. Every knob has a working default and is
read from the environment, so you only set the ones you want to change.

Where you set a variable matters. The hooks run in the environment Claude Code
starts with, so a hook knob goes there (export it in the shell you launch Claude
Code from). A prefix on a single Bash command never reaches a hook. The go-slot
shim is the `go` process itself, so a prefix on one command does work for the
`GO_SLOT*` knobs.

| Variable | Read by | Default | Effect |
| --- | --- | --- | --- |
| `GO_SLOTS` | go shim, `go-slot-status.sh` | `2` | Number of machine-wide slots. You can also put the number in `~/.claude/locks/go-slots.conf`. |
| `GO_SLOTS_DISABLE` | go shim | unset | `1` bypasses the queue. Emergencies only. |
| `GO_SLOT_KEEP_DWARF` | go shim | unset | `1` stops the shim adding `-ldflags=-w`. |
| `GO_SLOT_NICE` | go shim | `10` | Nice level for heavy runs. `0` turns niceness off. |
| `GO_SLOT_HELD` | go shim | set by the shim | The slot a parent `go` holds, inherited by nested calls. Do not set it by hand, because any value bypasses the queue. |
| `MEMGUARD_DISABLE` | pressure hook | unset | `1` turns the pressure guard off. |
| `MEMGUARD_LEVEL` | pressure verdict | `2` | Refuse at this kernel pressure level or above (1 normal, 2 warn, 4 critical). |
| `MEMGUARD_SWAPIN_RATE` | pressure verdict | `300` | Refuse above this many swap-ins per second. |
| `MEMGUARD_SWAP_WINDOW` | pressure verdict | `60` | Seconds a stored swap sample stays current. Older samples are replaced by a fresh one-second sample. |
| `MEMGUARD_LOAD_FACTOR` | pressure verdict | `15` | In tenths. Only measure CPU idle once load is above this multiple of the core count (15 means 1.5x). |
| `MEMGUARD_IDLE_PCT` | pressure verdict | `8` | Refuse when measured CPU idle is below this percentage. |
| `MEMGUARD_STATE` | pressure verdict | `~/.claude/locks/mem-pressure.sample` | Where the last swap sample is kept. |
| `MEMGUARD_WAIT_TIMEOUT` | `mem-pressure-status.sh --wait` | `1800` | Seconds to wait before giving up. |
| `LINT_SLOT_WAIT_TIMEOUT` | `lint-slot-status.sh --wait` | `1800` | Seconds to wait before giving up. |
| `RESOURCE_GUARDS_SKIP_TESTS` | `install.sh` | unset | `1` skips the test run the installer does first. |

Two things are not variables.

- **Which tools count.** The lint tools and lint script names are the `split(...)`
  lists at the top of `hooks/lint-slot-classify.awk`. Live process detection has
  its own list in `hooks/lint-slot-procs.sh`, and the two should name the same
  tools, except long-running daemons such as `dmypy`, which detection skips on
  purpose. Heavy builds and tests are listed in `hooks/heavy-cmd-classify.awk`. Add
  a case to `hooks/lint-slot-selftest.sh` or `test.sh` for anything you add.
- **The stale-lock backstop.** A lint lock older than 15 minutes is treated as
  abandoned. `LOCK_MAX_AGE_MIN` sets it in both `hooks/lint-guard-pre.sh` and
  `hooks/lint-slot-status.sh`, and the two must match. A waiter that is stricter
  than the gate waits for a lock the gate would already have cleared.

## What it installs

The scripts land in `~/.claude/hooks/`.

| Guard | Scripts | What it does |
| --- | --- | --- |
| **Lint slot** | `lint-guard-pre.sh`, `lint-guard-post.sh`, `lint-slot-classify.awk`, `lint-slot-procs.sh`, `lint-slot-status.sh`, `lint-slot-selftest.sh` | A `PreToolUse` hook that lets only ONE lint or typecheck (`eslint`, `tsc`, `golangci-lint`, `go vet`, `ruff`, ...) run on the machine at a time. It classifies by command position, not text, so a tool named in a commit message is not a run. It detects live runs by executable, not `pgrep -f`, so a waiting shell is never mistaken for a lint. The lock is released by the tool call that took it, because the post hook matches the `tool_use_id` the pre hook recorded. `lint-slot-status.sh` does not count the caller's own session's lock as busy, so `lint-slot-status.sh --wait && <lint>` cannot wait on itself. |
| **Pressure guard** | `mem-pressure-guard.sh`, `mem-pressure-status.sh`, `mem-pressure-verdict.sh`, `heavy-cmd-classify.awk` | A `PreToolUse` hook that refuses to START a heavy build or test while the kernel reports memory pressure, while the machine is swapping (measured over the last minute at most), or while the CPU is pinned (sampled idle below 8%, checked only once load is high). It fails open on any error. The verdict is one function both scripts source, so `mem-pressure-status.sh --wait` returns only once the hook would let the command through. |
| **Go slots** | `go-slot-shim.sh`, `go-slot-status.sh`, `go-slot-install.sh` | Replaces the toolchain's `go` with a shim. Whole-module runs (`go build/test/vet/install` with a `...` pattern) take one of 2 machine-wide slots, in FIFO order. Targeted runs never wait. It also adds `-ldflags=-w` and `nice`. |

State lives in `~/.claude/locks/` (`lint-typecheck.lock/`, `go-slots/`,
`mem-pressure.sample`). Two logs go to `~/.claude/logs/`. `mem-pressure-guard.log`
records every refusal, and `lint-guard.log` records any stray file the lint
hook had to clear from its lock path.

### The go-slot shim in detail

- **Choke point.** `<toolchain>/bin/go` becomes a symlink to the shim, and the
  real binary is kept beside it as `go.real`. Pre-push gates, `make` targets and
  agents' own runs all go through it, whatever their command text.
- **Slots are owned by a PID.** The shim `exec`s the real go (same PID), so a
  slot frees itself the moment that process exits, even under SIGKILL. A holder
  only counts while its PID still runs a `go`-like binary, which guards against
  PID reuse.
- **Nested calls inherit.** A test that shells out to `go build` inherits the
  parent's slot through `GO_SLOT_HELD` instead of deadlocking behind it.
- **`-ldflags=-w`** is added to build, test and run unless the caller set
  ldflags (on the command line or in `GOFLAGS`) or asked for a debuggable binary
  (`-c`/`-o`). Without DWARF the macOS linker skips `dsymutil`. In one measured
  case a `-race` test binary linked in **5 s instead of 21 s** and was 41 MB
  smaller. Race reports keep file and line, because they use the pclntab, not
  DWARF.
- **Queue messages** go to stderr, such as
  `go-slot: all 2 heavy Go slots busy, queued (position 1) ...`, and name the
  holders. That is the queue working, not a hang. The message repeats every two
  minutes while it waits.

## Install

From a checkout of this repo:

```bash
cd hooks/resource-guards
./install.sh                         # go shim goes in front of `go` on PATH
./install.sh --go-bin ~/sdk/go/bin   # or name the toolchain explicitly
```

The installer does five things.

1. It runs `./test.sh` and installs nothing if a test fails.
2. It copies the scripts into `~/.claude/hooks/`, keeping a `.bak-<stamp>` copy
   of any script you had changed locally.
3. It registers the hooks in `~/.claude/settings.json` on the `Bash` matcher,
   skipping any already there and backing the file up before it changes it.
   `lint-guard-pre.sh` and `mem-pressure-guard.sh` go on `PreToolUse`, and
   `lint-guard-post.sh` goes on both `PostToolUse` and `PostToolUseFailure`.
4. It writes [`CLAUDE-snippet.md`](CLAUDE-snippet.md) into `~/.claude/CLAUDE.md`
   between `resource-guards:begin/end` markers, so agents know how to work with
   the guards instead of around them. Re-running it replaces the block in place.
5. It installs the go-slot shim. With no `--go-bin` it follows `go` on PATH
   through any symlinks (Homebrew's `/opt/homebrew/bin/go` points into the
   Cellar) to the real binary.

Skip parts with `--no-go-shim`, `--no-settings` or `--no-claude-md`.
`./install.sh --uninstall` removes the hook registrations, the CLAUDE.md block
and the shim, and leaves the scripts in place.

The installer copies files out of the checkout, so pulling this repo does not
update what you installed. Re-run the installer to upgrade. Restart running
Claude sessions afterwards so they load the hooks.

### One manual step: Developer Tools

macOS scans every new executable the first time it runs. Go test runs create
hundreds of new binaries, so give your terminal the developer exemption. Open
**System Settings > Privacy & Security > Developer Tools**, add your terminal
app and switch it on, then restart the terminal. Processes it starts, including
every Claude session and their test binaries, then skip the scan. This cannot be
scripted, because the setting is protected by TCC.

### After a Go toolchain upgrade

`brew upgrade go`, or unpacking a new toolchain, puts a plain `go` back and the
limiter silently disappears. Re-run `~/.claude/hooks/go-slot-install.sh` (or
this installer) after every upgrade.

## Day to day

```bash
~/.claude/hooks/lint-slot-status.sh [--wait]     # is a lint/typecheck running?
~/.claude/hooks/mem-pressure-status.sh [--wait]  # memory pressure, swap, CPU idle
~/.claude/hooks/go-slot-status.sh [--wait]       # who holds the Go slots, queue length
```

Point agents and prompts at these scripts. Never paste a hand-written wait-loop
into a prompt, because that is how the livelock above kept coming back.

## What it does not do

- **It does not serialise builds.** The pressure guard only refuses to start new
  heavy work while the machine is already saturated. Go is the one toolchain
  whose runs are queued, through the shim.
- **It does not stop runs outside Claude Code.** A lint you start from a
  terminal is not blocked, but the lint slot sees it running and makes every
  Claude session wait for it.
- **It has no per-command override for the pressure guard.** That is
  deliberate. Turning it off is a person's decision, made in the environment
  Claude Code starts with, and the refusal message says so rather than offering
  agents a prefix that would not work anyway.
- **It does not know about remote execution.** If some of your commands run on
  another machine, they cost this Mac nothing, and the place to let them through
  is right after the classifier verdict in `lint-guard-pre.sh` and
  `mem-pressure-guard.sh`. That check is yours to write.

## Tests

```bash
./test.sh
```

It covers:

- the lint-slot classifier's 40-odd command cases, the process detector against
  a synthetic `ps` table, the lock path, and lock release (all in
  `hooks/lint-slot-selftest.sh`, which also runs on its own);
- the heavy-command classifier;
- the shim against a fake `go.real`, covering flag injection, the 2-slot limit
  under 4 concurrent runs, FIFO announcements, nested inheritance, reclaiming
  dead holders and symlink chains;
- `go-slot-install.sh` install, idempotency and uninstall against a fake
  toolchain;
- the pressure verdict with every system reader replaced, and the hook and
  `--wait` agreeing on it;
- `install.sh` end to end against a scratch `HOME` with an existing
  `settings.json` and `CLAUDE.md`, which must survive intact.

Every case runs with `HOME` pointed at a temp directory, and the shim tests use
a fake toolchain, so nothing outside a temp dir is touched. Set
`LINT_SLOT_PS_INPUT` to a file of `pid ppid comm args` rows to try the process
detector against your own table.

Once installed, you can tell it is working when `lint-slot-status.sh` prints
`lint slot: CLEAR`, `go-slot-status.sh` lists the slots, and a second lint
started while one runs is refused with a message that names the first.
