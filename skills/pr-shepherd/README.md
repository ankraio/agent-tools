# pr-shepherd

A Claude Code skill that drives a just-opened or just-updated pull request all
the way to merged, without a human babysitting the tab.

Invoke it right after `gh pr create`, or after pushing new commits to an open PR,
with `/pr-shepherd` (optionally `/pr-shepherd <number-or-url>`, and with no
argument it resolves the PR for the current branch).

The skill has been in daily use on a team of mixed human and agent contributors
for several months. Every team-specific fact has been replaced with a
`{{PLACEHOLDER}}`, but the behaviour and the reasons behind it are unchanged. See
[Configure it](#configure-it) before first use.

## What it does

The skill runs a loop that does not stop until all of these hold **for the
latest pushed commit**:

1. **No conflicts.** Resolved by merging the default branch (merge, never rebase,
   because force-push is banned), including the two-migration-heads case and
   generated files. After any merge of the default branch it runs the tests the
   merge brought in before pushing.
2. **CI green.** Watches `gh pr checks` and acts on the first failed check
   instead of waiting for the slowest one, reads failing job logs, never reports
   a new head as "pending" without the previous run's failures, and checks
   whether the plain default branch already reproduces a failure before blaming
   the PR.
3. **Un-drafted.** `gh pr ready`, done early rather than last, because automated
   reviewers skip draft pull requests and the draft-to-ready transition is what
   starts a review.
4. **Every review finding addressed.** Each finding ends as a pushed fix or a
   reply explaining why not, and nothing dangles. The skill bounds its wait for
   the review, reads the reviewed-commit footer rather than waiting for a comment
   that is edited in place, distrusts the reviewer's check row, and reports
   plainly when no review posted at all. Then it resolves every answered thread,
   because a reply does not resolve one.
5. **Changelog settled.** In the repos you name, the PR body carries a
   `Changelog:` line that points at the entry or says why there is none.

Before a PR opens, it keeps stacks at most two levels deep, records every
prerequisite PR on a `Depends-on:` line, and checks whether other open PRs of the
same feature touch the same files.

Then it merges by default (through the merge queue when the repo has one, and
never around it), watches the default branch's own CI on the merge commit, and
reports the outcome: check status, merge decision, conflicts resolved, and a
finding-by-finding table.

## What it will not do

Hard limits baked into the skill: never push to the default branch directly,
never force-push, never close a PR, and never work around branch protection.

Risky PRs stop at ready-for-review for a human to merge, and the report names the
exact criterion that held them back: DB schema migrations, deploy and config
rollouts, ingress config, deploy surfaces, auth and security, machine-to-machine
contract changes, destructive infrastructure paths, new cross-service dispatch,
merge and deploy gates, anything explicitly flagged for a person to merge, anything with a
pending human signal, and very large diffs. Where something merges green PRs by
itself, those PRs get a label at creation so the automation leaves them alone. "It feels big-ish" is not a
criterion. Either a PR matches a bullet or it merges.

If you would rather it never merged on its own, set `{{AUTO_MERGE}}` to `no`.
Every other step still applies.

## Configure it

Open `SKILL.md`, fill in the table in section 0, then:

```bash
grep -nE '\{\{[A-Z][A-Z_]*\**\}\}' SKILL.md   # must print nothing before you install
```

`install.sh` runs the same check and refuses unless you pass `--force`. A skill
with live placeholders sends the agent chasing comment markers and commands that
do not exist, which is worse than no skill.

These sections are optional and should be **deleted, not guessed at**, if they
do not apply to you:

- **Step 5, the automated review.** Delete it if no bot reviews your PRs. Do not
  leave a plausible-looking reviewer in place, because an agent that invents a
  review is worse than one that has none.
- **"Before merging: record the PR on the issue".** Delete it if you have no
  issue tracker, or swap the commands for yours. The lesson generalises even
  where the tooling does not. Automatic issue closing needs the PR-to-issue and
  issue-to-PR links to *both* exist, and in practice only one of them ever gets
  done.
- **"A PR a person merges carries the label from its first second".** Delete it
  if nothing in your setup merges a green PR by itself.
- **"Before merging: the changelog line".** Delete it, with its step 7 bullet,
  if you keep no changelog.

[`EXAMPLE-CONFIG.md`](EXAMPLE-CONFIG.md) shows a filled-in configuration for a
small team using the Claude Code GitHub Action as the reviewer and Linear as the
tracker.

### The things most worth keeping

Most of this skill is ordinary `gh` plumbing. These parts came from being burned,
and they are the reason it exists in this shape:

1. **Un-draft before waiting for the review, not after.** The review skips drafts
   and is triggered by the draft-to-ready transition, so a shepherd that
   un-drafts last waits forever for a review that never starts.
2. **Bound the review wait, and poll for the reviewer's give-up marker as well as
   its review marker.** "No comment yet" is not the same as "no findings".
   Reviewers with a retry path can land a verdict 15 minutes or more after an
   apparent failure. Ours once landed on a PR the shepherd had already merged.
3. **The default branch is yours until it is green.** Two individually green PRs
   can break the default branch together. Whoever merged last owns that red
   build, and this skill makes the agent watch for it instead of walking away at
   merge time.
4. **A reply is not a resolve.** Answering a review finding leaves its thread
   open, and anything that requires conversation resolution keeps the PR from
   merging. We once found nearly every open PR in a repo held green that way.
5. **When a merge queue turns a PR away, answer with a push.** Re-running the PR's
   own old CI replays the old base, so it passes, the PR goes back in, and the
   queue fails it again. One PR went round that loop six times in a day.

## Install

```bash
./install.sh              # ~/.claude/skills/pr-shepherd (all repos)
./install.sh --project    # <cwd>/.claude/skills/pr-shepherd (committable)
```

`SKILL.md` is the whole tool. The installer only copies it into place after
checking its frontmatter and its placeholders, so you can also just drop the file
in yourself.

Project scope is usually the right answer for a team. The file is committed next
to the repos it describes, so the configuration lives with the code it matches
instead of in one person's home directory.
