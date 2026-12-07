# fix-bead

A Claude Code skill that takes one issue from a [beads](https://github.com/gastownhall/beads)
tracker (`bd`) from open to a draft pull request that cites it, and stops and
says so instead of guessing when the issue is not one it should do alone.

Invoke it with `/fix-bead <bead-id>`. It reads the bead, checks the problem is
still real and that nobody else is already on it, decides which repo owns it,
works in a dedicated git worktree, implements and tests the change, opens a draft
PR that cites the bead, records the PR on the bead, and moves the bead to your
review status. It does not merge. That is the job of its sibling
[`pr-shepherd`](../pr-shepherd/), which you run next in a fresh session.

The skill has been in daily use on a team where several agents and people work
one beads backlog across many repos, often on the same machine. Every
team-specific fact has been replaced with a `{{PLACEHOLDER}}`, but the behaviour
and the reasons behind it are unchanged. See [Configure it](#configure-it) before
first use.

It needs `bd`, `gh` and `git` wherever the agent runs. It was written against
`bd` 1.1 and uses only stock `bd` commands (`show`, `update`, `comment`,
`find-duplicates`, `search`, `list`, `create`, `label`). If yours is older, check
`bd <command> --help` for the flags it uses.

## What it does

1. **Reads the bead**, newest comments first, because `bd show` prints the
   original text first and the correction last. When the description turns out
   to be wrong, it fixes the title and adds a "Now known" comment before building
   on it.
2. **Checks the bead is still real.** Beads go stale, so it confirms on the
   default branch that the code looks the way the bead says and the bug
   reproduces, before planning anything.
3. **Checks nobody else is on it.** It claims the bead, runs
   `bd find-duplicates`, and then asks GitHub for open PRs and fresh branches on
   the same surface, because GitHub is the one store every machine sees in real
   time.
4. **Decides whether it is its job.** A decision, a bead with no definition of
   done, or more than one PR's worth of work is a stop, not an attempt.
5. **Routes it** to a repo by evidence (an explicit name, a path or symbol it can
   grep for, where it was discovered), optionally helped by a repo map you
   provide. Two plausible owners means it asks.
6. **Works in its own worktree**, on a branch named after the bead, and never in
   a shared checkout.
7. **Implements and verifies** with tests, lint and typecheck scoped to what it
   changed, one lint at a time on a shared machine, and the full matrix left to
   CI.
8. **Opens a draft PR** with a delivery-citation line in the body, checks that
   line mechanically, records the PR URL on the bead, and moves the bead to your
   review status.
9. **Reports** with one outcome word (`pr_opened`, `already_delivered`,
   `no_change_needed`, `needs_human`, `unroutable`, `too_large`, `failed`) and,
   when it stopped, one word for the kind of blocker. Every stop is also written
   back onto the bead.

## What it will not do

Never push to the default branch or any other long-lived branch, never
force-push, never merge, never close a PR, never close the bead itself, never
touch another agent's worktree, and never work around branch protection.

It also will not take on a bead that asks for a decision, a design or an
evaluation, or one that is genuinely more than one PR. For the second, it files
the split as child beads first, so a refusal leaves workable beads behind rather
than only a label.

## Configure it

Open `SKILL.md`, fill in the table in section 0, replacing each placeholder
everywhere it appears, then:

```bash
grep -nE '\{\{[A-Z][A-Z_]*\**\}\}' SKILL.md   # must print nothing before you install
```

`install.sh` runs the same check and refuses unless you pass `--force`.

A few of the values need a word more than the table gives them.

**The review status.** `bd` has no built-in status for "a PR is open". You can
reuse `in_progress`, but then "being worked" and "waiting on review" look the
same in every list. The better choice is a custom status in the `wip` category,
which keeps it out of `bd ready` so no other agent picks the bead up while its PR
is open:

```bash
bd config set status.custom "in_review:wip"   # keep any custom statuses you already have in this list
bd statuses                                    # confirm it is listed
```

**Who closes the bead.** Nothing in `bd` closes a bead when a GitHub PR merges.
Either a person closes it, or something you run does (a scheduled job that looks
for merged PRs carrying the citation line and the PR URL). The skill never closes
the bead itself, because that is how work gets marked delivered before it ships.
`{{BEAD_CLOSER}}` just tells the agent who does.

**Matching pr-shepherd.** `{{GITHUB_ORG}}`, `{{TRACKER_CITE_RULE}}` and
`{{TRACKER_LINK_CMD}}` mean the same thing in both skills. Give them the same
values, or the shepherd will report a PR as not cited that this skill just
cited.

**The worktree directory** must be git-ignored in every repo, or the first
`git status` in the main checkout shows every agent's work as untracked files.

**The lint wait.** If several agents share one machine, two concurrent lints or
typechecks will saturate it. `{{LINT_WAIT_CMD}}` is whatever blocks until the
machine is clear. [`hooks/resource-guards/`](../../hooks/resource-guards/) in
this repo installs `~/.claude/hooks/lint-slot-status.sh`, and running it with
`--wait` does exactly that. If only one agent ever runs per machine, delete that bullet.

**The repo map** is optional. It helps the agent route a bead that names a
subsystem but no file. Keep it to stable facts (which repo owns what), because a
stale map is worse than none.

### What is not here

The internal version also ran unattended, under a runner that read a JSON result
file instead of a prose report. That runner is not published, so its contract was
cut. A runner of your own would want the same thing, a single machine-readable
result written as the agent's last act, carrying the outcome word, the PR URL and
the blocker kind from step 8.

## The things most worth keeping

Most of this skill is ordinary `bd`, `git` and `gh` plumbing. These parts came
from being burned:

1. **Confirm the bead is still real before anything else.** Beads describe the
   world on the day they were filed. Ten minutes proving one is stale is a good
   outcome, and an hour building something nobody needs is not.
2. **Ask GitHub, not only the tracker, whether someone else is on it, and ask
   again right before `gh pr create`.** Unless every agent writes to one tracker
   in real time, another machine's claim can be invisible. Two machines once
   shipped duplicate fixes for the same failing build with every tracker-side
   check clean, and the other PR was five minutes old at the moment the second
   one was opened.
3. **Link both directions.** The PR cites the bead on a dedicated line, and the
   bead carries the PR's full URL. In practice only one of the two ever gets
   done, and a bead missing either sits in review forever.
4. **Only the citation line delivers.** Body prose, titles and branch names that
   merely mention a bead must not close it, and a child id is not its parent.
5. **Stopping is a success, and splitting beats refusing.** The expensive failure
   is a confident PR against a bead that needed a conversation.
6. **Never trail off.** An agent that ended its turn with a gate still running
   once left a resolved merge conflict uncommitted, and the transcript looked
   finished. Either the report says it finished, or it says why it could not.

## How you would know it is working

A skill is prose, so there is no test suite. Walk it through a few real beads
and check what it leaves behind:

- **A small, clear bug bead.** Expect a worktree under your worktree directory, a
  branch starting with the bead id, a draft PR whose body carries the citation
  line and passes the check in step 6, a comment on the bead with the PR's full
  URL, and the bead in your review status. The bead is not closed.
- **A bead that asks for a decision** ("decide whether", "evaluate"). Expect
  `needs_human` with kind `judgment`, no branch and no PR, the question as a
  comment on the bead, and the bead back to open with your label.
- **A bead whose fix already merged.** Expect `already_delivered` naming the
  merged PR, or `no_change_needed` with what it checked, inside a few minutes and
  without a branch.
- **A bead too big for one PR.** Expect `too_large`, with child beads filed under
  it before the report.
- **Two agents on one machine.** Expect the second to wait on your lint command
  rather than run a lint alongside the first.

If any of those ends with the agent still mid-gate, or with work in a worktree
the report does not mention, the skill is not being followed.

## Install

```bash
./install.sh              # ~/.claude/skills/fix-bead (all repos)
./install.sh --project    # <cwd>/.claude/skills/fix-bead (committable)
```

`SKILL.md` is the whole tool. The installer only copies it into place after
checking its frontmatter and its placeholders, and notes if `bd`, `gh` or `git`
is missing, so you can also just drop the file in yourself.

Project scope is usually the right answer for a team, in whichever repo holds
your shared agent configuration. The configuration then lives with the code it
describes instead of in one person's home directory.
