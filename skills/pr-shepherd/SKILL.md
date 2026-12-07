---
name: pr-shepherd
description: Drive a just-created or just-updated PR to ready-for-review, and merge it when it is safe to. Use IMMEDIATELY after creating a PR (gh pr create) or after pushing new commits to an open PR in any {{GITHUB_ORG}} repo ({{REPOS}}). Watches CI to green (acting on the first failed check), resolves merge conflicts (running the tests a merge of the default branch brought in before pushing it), addresses every finding from the automated reviewer ({{REVIEW_BOT_LOGIN}}) by fixing it or replying why not and then resolves each answered thread, un-drafts the PR early (because the reviewer skips drafts), settles the PR's changelog line, and merges by default once everything is green, through the merge queue on a repository that has one. Only genuinely risky PRs (schema migrations, deploy and config rollouts, ingress, auth and security, destructive infrastructure paths, merge and deploy gates, very large diffs) stop at ready-for-review for a human. Also use when asked to "babysit", "shepherd", or "get the PR green / ready / merged", when a PR left the merge queue without merging, and BEFORE opening a PR on top of another open PR's branch, because stacks are capped at two levels and every PR a change needs first goes on a `Depends-on:` line.
---

# PR shepherd

> **Configure before first use.** Every placeholder below (an upper-case name in
> double braces) is a decision for your team. Fill them in, delete the sections
> that do not apply (there is a per-section note where a whole step is
> optional), then run
> `grep -nE '\{\{[A-Z][A-Z_]*\**\}\}' SKILL.md` and confirm nothing is left. The
> installer runs the same check. A skill with live placeholders sends the agent
> chasing comment markers and commands that do not exist.

## 0. Configuration

| Placeholder | What it is | Example |
| --- | --- | --- |
| `{{GITHUB_ORG}}` | GitHub org or user that owns the repos | `acme-inc` |
| `{{REPOS}}` | Repos this skill covers, for the description line | `api, web, infra` |
| `{{DEFAULT_BRANCH}}` | Branch PRs merge into | `main` |
| `{{MERGE_METHOD}}` | `--squash`, `--merge` or `--rebase` | `--squash` |
| `{{AUTO_MERGE}}` | `yes` to merge by default, `no` to always stop at ready-for-review | `yes` |
| `{{REVIEW_BOT_LOGIN}}` | Login of the automated reviewer, exactly as GitHub reports it | `claude[bot]` |
| `{{REVIEW_MARKER}}` | Hidden HTML marker in the review comment body, if it has one | `<!-- my-reviewer:summary -->` |
| `{{REVIEW_UNAVAILABLE_MARKER}}` | Marker the reviewer posts when it gave up, if it has one | `<!-- my-reviewer:gave-up -->` |
| `{{CI_DIAGNOSIS_MARKER}}` | Marker for an automated failed-workflow diagnosis, if you have one | `<!-- my-reviewer:ci-diagnosis -->` |
| `{{REVIEW_MENTION}}` | Mention keyword that makes the reviewer answer a reply | `@claude` |
| `{{REVIEW_WAIT_MINUTES}}` | How long to wait for a review before proceeding without one | `20` |
| `{{REVIEWED_COMMIT_FOOTER}}` | The line in the review that names the commit it read | `Reviewed at <sha>` |
| `{{CI_ALERT_CHANNEL}}` | Where default-branch CI failures are announced | `#ci-alerts` |
| `{{MIGRATION_DIRS}}` | Paths that hold DB migrations | `db/migrations/`, `alembic/` |
| `{{MIGRATION_MERGE_CMD}}` | How your migration tool resolves two heads, if it can | `alembic merge -m "..." <head> <head>` |
| `{{DEPLOY_REPOS}}` | Repos where a merge is itself a production rollout | `infra-values`, `gitops` |
| `{{SIZE_LIMIT_LINES}}` / `{{SIZE_LIMIT_FILES}}` | Diff size above which a human looks | `1500` / `50` |
| `{{LOCAL_GATE_RULE}}` | Any machine-local constraint on running lint or tests | *(delete if none)* |
| `{{HUMAN_MERGE_LABEL}}` | Label your merge automation reads as "a person merges this" | `needs-human` |
| `{{GENERATED_FILES}}` | Generated files many PRs touch, as a regex alternation | `openapi\.json$\|schema\.graphql$` |
| `{{CHANGELOG_REPOS}}` | Repos whose PRs carry a `Changelog:` line | `api, web, cli` |
| `{{CHANGELOG_FILE}}` | Where an entry lives when it ships in the same PR | `CHANGELOG.md` under `## Unreleased` |
| `{{TRACKER_LINK_CMD}}` | Command that records the PR URL on the issue (step 6). Delete that block if you have no tracker. | `linear comment <issue-id> "PR: <url>"` |
| `{{TRACKER_CITE_RULE}}` | Label of the PR body line that cites the issue (step 6) | `Fixes:` |

If you have **no automated reviewer**, delete step 5 and the fourth exit
condition. If you have **no issue tracker link step**, delete "Before merging:
record the PR on the issue". If **nothing merges a green PR by itself** (no
auto-merge bot, no queue that admits pull requests on its own), delete "A PR a
person merges carries the label from its first second" in "Before opening". If you keep
**no changelog**, delete "Before merging: the changelog line", the changelog
bullet in step 7 and the fifth exit condition. Everything else is
tracker-agnostic and reviewer-agnostic.

**Waiting is where the tokens go.** A shepherd spends most of its life waiting
on CI and on the reviewer. Measured over two weeks on one busy machine, more than
half of the Claude Code spend was re-writing whole conversations into the prompt
cache after it had expired, and the largest single cause was shepherds polling
from a subagent whose cache had lapsed between polls. Three rules follow:

- Keep every gap between two requests shorter than your prompt cache lives (5
  minutes by default, longer only where your setup grants it). A `--watch` or
  `sleep` that returns inside that window and is re-run is fine, and so is ending
  the turn to wait for a background task's notification. One gap past the
  lifetime re-writes the whole context.
- Never shepherd from a large context. An implementation session that has pushed
  stops at "PR open" and hands this skill to a fresh agent whose brief is the
  repo, the PR number and the head SHA. A smaller, cheaper model is enough for
  shepherding.
- Polling is the one place where fewer requests matter. One
  `gh pr checks --watch` call that waits is cheaper than ten that return at once.

---

Given a PR (argument: number or URL, otherwise the PR for the current branch via
`gh pr view --json number,url,isDraft`), do not stop until ALL of these hold
**for the latest pushed commit**:

1. **No conflicts.** `mergeable` is `MERGEABLE`
2. **CI green.** Every check concluded SUCCESS, SKIPPED or NEUTRAL
3. **Un-drafted.** `gh pr ready` executed (skip if it was never a draft)
4. **Every review finding addressed.** Code updated and pushed, or a reply
   explaining why not, and every answered thread resolved
5. **The changelog is settled.** In a repo listed in `{{CHANGELOG_REPOS}}`, the
   body's `Changelog:` line names the entry or says why there is none (step 6)

Then merge (if `{{AUTO_MERGE}}` is `yes` and the PR misses step 6's risk list),
through the merge queue on a repo that has one (step 6), watch the default
branch's own CI on the merge commit (step 7), and report (step 8). Hard limits: never push to `{{DEFAULT_BRANCH}}` directly, never
force-push, never close the PR, and never merge a PR on the risk list. Those stop
at ready-for-review for a human to merge.

**Un-draft comes before the review, not after.** Most automated reviewers decline
draft pull requests, and the draft-to-ready transition is one of the events that
starts a review. A shepherd that saves `gh pr ready` for last waits for a review
that by construction never runs. This skill used to do exactly that.

Run `gh` from the PR's worktree, or pass `-R {{GITHUB_ORG}}/<repo>` explicitly. A
checkout whose `origin` points somewhere other than GitHub will otherwise send
every command to the wrong place.

## Before opening: the base branch and what it depends on

### Stack depth: two levels, then land

**Base a PR on the default branch.** When it truly needs another open PR first,
no PR may sit more than two levels deep. A PR whose base is another open PR's
head branch counts one level, recursively, and a PR on the default branch is
level 0. So A (0) <- B (1) <- C (2) is the deepest stack allowed, and new work on
C's branch waits.

The reason is that a stack lands one level per round. The parent merges, the child retargets,
needs a fresh CI run, and then its own merge. We once let one agent stack 29 PRs
on each other while merging was broken. Landing them took about two days of
serial merging, and that one stack was nearly a quarter of the repo's open PRs.

Check it **before** `gh pr create --base <branch>`, with the branch you mean to
base on:

```sh
gh pr list -R {{GITHUB_ORG}}/<repo> --state open --limit 300 \
    --json number,headRefName,baseRefName,isCrossRepository \
  | jq -r --arg b "<base-branch>" '
      (map(select(.isCrossRepository != true)
           | {key: .headRefName, value: {n: .number, base: .baseRefName}})
       | from_entries) as $up
      | def chain($x; $seen):
          if $up[$x] == null or ($seen | any(.[]; . == $x)) then []
          else [$up[$x].n] + chain($up[$x].base; $seen + [$x]) end;
        chain($b; []) | "level \(length): \(map("#\(.)") | join(" <- "))"'
```

It prints the level the new PR would have and the open PRs under it, top to
bottom (`level 3: #103 <- #102 <- #101`). Fork PRs are left out, because a fork's
head names a branch in the fork. If `gh` fails, or the listing comes back with
300 rows, you do not know the level, so base on the default branch.

- **Level 2 or less.** Open it there.
- **Over 2.** Do not open it there. Land the lower PRs first, from the bottom up
  (the last number printed), or collapse the stack into one PR, then base the
  work on what remains. When shepherding an existing PR that already sits deeper,
  put nothing new on top of it and shepherd the bottom of its stack first, since
  nothing above can merge before it.
- **Exempt.** Incident fixes. Any other exception is written down where your
  team will see it (the issue, the PR body) before the PR opens.

### Depends-on lines, not prose

A PR body carries an explicit `Depends-on: {{GITHUB_ORG}}/<repo>#<n>` line for
**every** PR it needs merged (and deployed) first, one per line, cross-repo
included. A stacked PR's parent goes on one too, because the base branch alone is
not the line. Prose ("needs the API change first", "after #42") is not enough.
Step 6 reads these lines before merging, and so can any automation you put in
front of the merge, but neither can read prose.

```
Depends-on: {{GITHUB_ORG}}/api#42
Depends-on: {{GITHUB_ORG}}/worker#17
```

Add a missing one by editing the body:
`gh pr view <n> --json body --jq .body > /tmp/body.md`, append the line, then
`gh pr edit <n> --body-file /tmp/body.md`.

### One feature's PRs land one after another, not side by side

Merge conflicts cluster by feature. In one measured two-day window, a third of a
busy repo's queue evictions were conflicts, and most of those came from a single
feature whose PRs two agents had open side by side, nine of them opened within
twenty minutes and most changing the same few files. Each one that merged made
the next one conflict, and with a merge queue a conflict found late restarts
every entry behind it.

Before `gh pr create` for one part of a larger piece of work, list that work's
other open PRs and the files they share with yours:

```sh
git diff --name-only origin/<base>...HEAD \
  | grep -vE '{{GENERATED_FILES}}' \
  | sort > /tmp/mine.txt
gh pr list -R {{GITHUB_ORG}}/<repo> --state open --search "<feature or issue id>" --json number,headRefName,files \
  --jq '.[] | "\(.number)\t\(.headRefName)\t\([.files[].path] | join(" "))"' \
  | while IFS=$'\t' read -r n branch files; do
      both=$(printf '%s' "$files" | tr ' ' '\n' | sort | comm -12 - /tmp/mine.txt | tr '\n' ' ')
      [ -n "$both" ] && echo "#$n ($branch): $both"
    done
```

`--search` matches the id in a title, a body or a branch name. `tr` splits the
file list because zsh does not split an unquoted variable. Write
`{{GENERATED_FILES}}` here as a regex alternation (`openapi\.json$|schema\.graphql$`).
When the loop prints a PR, put your change into that one, or open yours with a
`Depends-on:` line naming it and merge `origin/<base>` once it lands. Shared
generated files do not count. Almost every API PR changes them, so holding on
them would hold the whole repo, and a conflict there is mechanical (step 2).

### A PR a person merges carries the label from its first second

*(Delete this subsection if nothing in your setup merges a green PR by itself.)*

If anything merges green PRs on its own (an auto-merge bot, a merge queue that
admits pull requests by itself, a rule that enables auto-merge on open), then
your decision to stop at ready-for-review (step 6) does not reach it, and neither
does a body that says so. Automation cannot read prose. Put the stop where the
automation reads it, the label `{{HUMAN_MERGE_LABEL}}`, and configure the
automation to leave labelled PRs to a person.

And put it on **in the same `gh pr create` call**, never as a follow-up edit. A
label added a minute later is too late once automation has already taken the PR.
We once had a schema migration on the risk list admitted and merged with no
person involved, because the agent that opened it added no label. Replaying a
month of PRs afterwards found dozens more that were on the risk list and marked
only by their body text.

```sh
gh pr create --base <base> --title "<title>" --body-file /tmp/body.md --label {{HUMAN_MERGE_LABEL}}
```

- **Which PRs.** Every one on step 6's risk list, and every one whose body says
  a person merges it. Check the diff before opening
  (`git diff --name-only origin/<base>...HEAD`, `git diff --shortstat origin/<base>...HEAD`).
- **The label does not exist yet.** `gh pr create` refuses with
  `could not add label`. Check with `gh pr list --head <branch>` that nothing
  opened, open it as a draft instead, and report the missing label so a person
  creates it. Do not create repo labels yourself.
- **Adopting an open PR** (one you did not open, or your own after a push). At
  step 1, if it qualifies and lacks the label, add it before anything else
  (`gh pr edit <n> --add-label {{HUMAN_MERGE_LABEL}}`). If automation has
  already taken it, the label does not take it back out. Tell a person at once.
- A push that puts the PR on the list (a migration added, the diff grown past the
  size bound) carries the label first. Add it before you push.

## 1. Snapshot

```sh
gh pr view <n> --json number,url,isDraft,mergeable,mergeStateStatus,headRefName,baseRefName,statusCheckRollup
```

A `baseRefName` other than `{{DEFAULT_BRANCH}}` means the PR is stacked, so run
the stack-depth check from "Before opening" on it.

Order matters. Check conflicts **before** interpreting checks. A PR with **zero
check suites at all** almost always means `mergeable: CONFLICTING`. GitHub cannot
build the merge ref, so Actions never starts. Fix the conflict (step 2), do not
conclude "CI is broken", and do not re-create the branch.

## 2. Conflicts

If `mergeable` is `CONFLICTING` (poll a few times if `UNKNOWN`, since GitHub
computes it lazily):

- In the PR's worktree, run `git fetch origin && git merge origin/{{DEFAULT_BRANCH}}`,
  resolve the conflicts, commit the merge, and push. **Merge, never rebase.**
  Force-push is banned and rebase requires it.
- **Migrations.** If both sides added a migration under `{{MIGRATION_DIRS}}` you
  now have two heads. Resolve with a no-op merge revision
  (`{{MIGRATION_MERGE_CMD}}`) rather than renumbering either side, and expect any
  schema-golden or snapshot tests to need regenerating.
- **Generated files** (those matching `{{GENERATED_FILES}}`). Take the base
  branch's side and run again whatever produced them in this PR, rather than
  hand-merging their hunks. In one measured window they were most of a busy
  repo's conflicts.
- On a repo with a merge queue, a PR that conflicts is turned away before it is
  tested, so resolve it as soon as `mergeable` turns `CONFLICTING` instead of
  waiting for the queue to say so.
- A push resets the checks, so go back to step 1 after any push.

### After any merge of the base branch: run what it brought, before you push

This applies to every merge of `origin/<base>` into the branch, whether for a
conflict, for a queue eviction, or just to catch up. A merge brings in tests this
branch has never run, and some of them read the whole tree, so they fail on this
branch's own code. We once merged the default branch into a PR and pushed. The
merge brought in a new guard test that rejects a source pattern the PR's own code
used, 1 of about 22,000 tests failed, and the head was rejected about 40 minutes
later. Running that one file takes seconds.

So, after the merge commit and before `git push`:

```sh
# test files the merge added or changed, which this branch never ran
git diff --name-only --diff-filter=AM HEAD^1 HEAD | grep -E '(\.test\.[cm]?[jt]sx?|_test\.go|test_[^/]*\.py)$'
```

- Run those files, then the tests of the files this branch changed. With vitest
  that is `vitest run <those files>` and then
  `vitest related --run $(git diff --name-only origin/<base>...HEAD -- '*.ts' '*.tsx')`.
  With Go it is `go test` on the packages those files sit in plus the packages
  this branch changed.
- A guard test that reads files from disk instead of importing them is never
  picked up by "related" test selection. Run those by name, all of them.
- Lint and typecheck still obey any machine-local rule (step 3).

A failure here is fixed in the same push as the merge. Never push the merge "to
see what CI says". That costs a full run, and on a queue an eviction, to learn
what a local run says in seconds.

## 3. CI to green

Watch until every check concludes:

```sh
gh pr checks <n> --watch --fail-fast --interval 30
```

Run it with a large timeout (10 minutes) and re-run while checks are still
pending. It exits non-zero when something failed. Back-to-back re-runs keep the
prompt cache warm. What costs is one long gap between two requests, or running
this from a huge implementation context instead of a fresh shepherd (see "Waiting
is where the tokens go" in section 0).

**Act on the first failed check, not on the last one to finish.** A failed check
cannot turn green again on that head, while e2e suites and scans next to it can
keep running for tens of minutes. `--fail-fast` returns at the first failure.
Read it, fix it, and push at once. The push supersedes the run, and the checks
still running on the old head would only have told you about that head.

**A pending run on a new head does not clear the last run's failures.** Before
reporting a PR's state as "CI pending", read how its previous run on an earlier
head ended (`gh run list --branch <headRefName> --limit 10`). If that run failed,
say so, name the failed tests, and check that the new head addresses each one.
Reproduce the failing test locally rather than assuming the fix commit covers it.
A shepherd that answers "pending" while the last finished run is red tells a
person something less true than what they can see on the PR page.

On failure:

- Get the failing job's log with `gh run view <run-id> --log-failed`. Find the run
  id in the check's detail URL or via `gh run list --branch <headRefName>`.
- If you have an automated failure diagnosis, read it first. It is a separate
  comment per failed run, not a finding you have to answer, so it is a free first
  read:

  ```sh
  gh api repos/{{GITHUB_ORG}}/<repo>/issues/<n>/comments \
    --jq '.[] | select(.body | contains("{{CI_DIAGNOSIS_MARKER}}")) | {id, created_at, body}'
  ```

- **PR checks build the merge of the branch with `{{DEFAULT_BRANCH}}`.** Before
  blaming the PR, check whether plain `origin/{{DEFAULT_BRANCH}}` reproduces the
  failure, because a parallel PR may have landed a semantic conflict. If the
  default branch is red, fix forward only if the fix belongs in this PR.
  Otherwise report that it is broken and stop the loop there. Do not grind a PR
  against a red default branch.
- {{LOCAL_GATE_RULE}} *(for example: "only one lint or typecheck process may run
  on this machine at a time, so run `~/.claude/hooks/lint-slot-status.sh --wait`
  in its own call before starting, run sequentially, never run it in the
  background, and never create anything at the lock path yourself". That script
  comes from `hooks/resource-guards/` in this repo. Delete this bullet if you
  have no such rule.)*
- Fix, commit, push, then go back to step 1.

## 4. Un-draft

Do this as soon as the branch is pushed and free of conflicts, not at the end. It
is what starts the review (step 5), and it lets the review run against the same
head commit CI is already testing instead of serially after it:

```sh
gh pr ready <n>
```

Skip it if the PR was never a draft. If CI then goes red and you push a fix, the
push re-reviews on its own, so nothing is lost by having gone ready early.

## 5. Automated review

*(Delete this whole step if you have no automated reviewer. Do not replace it
with a guess. An agent that invents a review is worse than one that has none.)*

`{{REVIEW_BOT_LOGIN}}` posts the review as an issue comment carrying the hidden
marker `{{REVIEW_MARKER}}`. The review is **advisory**. It never submits
CHANGES_REQUESTED and never blocks CI, which is what makes bounding the wait
safe. If it also posts a check run, that row is informational. See "The check
row is not the signal" below for what it can and cannot tell you.

### Three terminal states, and "still running" is not one of them

A failed review turn is often retried, and some reviewers keep the intent owed
and re-drive it minutes later. So there are **three** states to poll for, not
two:

| What you see | What it means |
| --- | --- |
| `{{REVIEW_MARKER}}` comment | Reviewed. Answer the findings. |
| `{{REVIEW_UNAVAILABLE_MARKER}}` comment | The reviewer gave up and said so. Record it, nothing to answer. |
| Neither, yet | **Still in flight**, possibly waiting on a retry. |

**Bound the wait, and know what your reviewer's slow path costs.** In one
measured case the review turn failed when the backing service rolled
mid-request, a sweep re-drove it 15 minutes later, and the verdict landed 16
minutes after the failure, onto a PR this skill had already merged on a "~10
minutes at the outside" rule. A clean PR was merged unreviewed and the review
arrived on a closed PR. So wait up to
**~{{REVIEW_WAIT_MINUTES}} minutes from the last push**, checking for *both*
markers each poll. If you proceed without either, say exactly that in the report
("no review and no unavailable notice after N minutes, may still be in flight"),
never "the review came back clean".

### When it runs

- **PR opened** (not a draft), **draft to ready**, and **every push** to the
  branch, **until the PR's automatic-review budget is spent**, if your reviewer
  has one. Many cap the automatic reviews per PR. Later pushes then get no review
  and often no comment either, so a long-lived PR with several fix rounds waits
  for a review that is never coming. Learn how your reviewer says "budget
  reached" (a check run title, a comment) and ask for a review explicitly when it
  does (see the mention paragraph under "Handling findings").
- **Drafts are declined.** Step 4 is the trigger for a draft-opened PR.
- **Head-SHA dedup.** A commit already reviewed is not reviewed twice. Marking an
  already-public PR ready without pushing produces no second review, and that is
  correct, because the existing review covers that commit.

### Which repos have it

If the reviewer is bound per-repo (a GitHub App installation) rather than by a
workflow file in the repo, it is a per-repo fact that changes as repos are
connected. **Probe, do not keep a list.** An unreviewed PR and an unbound repo
look identical from a single PR:

```sh
for pr in $(gh pr list -R {{GITHUB_ORG}}/<repo> --state all --limit 5 --json number --jq '.[].number'); do
  hits=$(gh api repos/{{GITHUB_ORG}}/<repo>/issues/$pr/comments \
    --jq '[.[] | select(.user.login=="{{REVIEW_BOT_LOGIN}}") | select(.body | contains("{{REVIEW_MARKER}}"))] | length')
  echo "<repo>#$pr reviewed=$hits"
done
```

The version of this skill that carried a hardcoded list of reviewed repos had it
wrong within two weeks, and a shepherd that trusted the list skipped waiting for
a review that was on its way.

When a repo genuinely has no reviewer, say so in the report ("no automated review
posted for this PR") rather than reporting a clean review. Never invent a review
that did not happen.

### The check row is not the signal

If your reviewer posts a check run, there is a row for it in `gh pr checks`. **Do
not read it to decide whether a review ran.** It can report `skipping` or
`NEUTRAL` while a round has genuinely posted, and it is right often enough to be
trusted, which is what makes it dangerous. In one audit of eight PRs, a third
review round posted a medium and a low finding while the row said `skipping`. The
agent that had just shipped the PR read the row, concluded "the re-run was
skipped", and stopped with both findings unanswered. Two other agents in the same
batch made the same reading and happened to be right.

So the comments are the signal, and the row is not.

- **A round can post after you stop watching.** The last thing you do before
  declaring the review handled is re-read the comments, not the row.
- **A finding answered by a commit looks unanswered.** A finding fixed in code
  with no reply trips any "last bot round has no reply after it" heuristic. Check
  the diff before concluding a finding was dropped.
- **A finding-free run may post a verdict with no inline comments at all.** That
  is zero findings, not a missing review, which is the distinction the three
  terminal states above draw.
- **The one thing only the row may tell you is a budget skip.** When the reviewed
  commit footer stays on an older commit after a push, read the check run's title
  on the head commit
  (`gh api "repos/{{GITHUB_ORG}}/<repo>/commits/<head sha>/check-runs" --jq '.check_runs[] | {name, conclusion, title: .output.title}'`).

**A filter that fails closed looks exactly like a clean review.** Two shapes cost
real time:

- `gh pr view <n> --json comments` returns the **summary** comments, not the
  inline findings. If the severities live inline, this reads as "no findings" on
  a PR carrying six.
- A GitHub App's login carries the **`[bot]` suffix**. A `--jq` filter that
  matches the login without it returns nothing, which also reads as "no
  findings". Match on a substring, or spell the suffix.

When a query says a PR has no findings, prove it the other way before believing
it. A run that genuinely found nothing usually still posts a verdict, so "no
comments at all" more often means the query is wrong than that the PR is clean.

To audit a batch of PRs at once, list every review and comment from
`{{REVIEW_BOT_LOGIN}}` with timestamps, compare against the last non-bot reply,
and flag any PR whose last bot round has nothing after it. Then check each flagged
one by hand for the false-positive shapes above. Include `pulls/<n>/comments` on
the reply side too, not only `issues/<n>/comments`. Agents answer findings as
inline replies, so an audit that misses those reports a false "no reply" on
every PR that was handled properly.

### Collecting it

Two surfaces. The summary comment always exists, inline findings are anchored to
their lines, and the second query simply returns nothing where there are none:

```sh
# summary comment (one per PR, upserted in place)
gh api repos/{{GITHUB_ORG}}/<repo>/issues/<n>/comments \
  --jq '.[] | select(.user.login=="{{REVIEW_BOT_LOGIN}}") | select(.body | contains("{{REVIEW_MARKER}}")) | {id, updated_at, body}'
# inline findings pinned to lines
gh api repos/{{GITHUB_ORG}}/<repo>/pulls/<n>/comments \
  --jq '.[] | select(.user.login=="{{REVIEW_BOT_LOGIN}}") | {id, path, line, body}'
```

**The summary comment is edited in place, not reposted.** There is exactly one
per PR and a re-review PATCHes it, so polling for a *new* comment after a push
waits forever. Re-fetch the same id and read the footer:

```
{{REVIEWED_COMMIT_FOOTER}}
```

That SHA is the gate. It must match the latest pushed commit
(`git rev-parse --short=12 HEAD`) before the findings can be called addressed. If
the footer still names an older commit after {{REVIEW_WAIT_MINUTES}} minutes,
note it in the report and proceed.

Poll for **both** markers, so a reviewer that gave up is not mistaken for one
still working:

```sh
gh api repos/{{GITHUB_ORG}}/<repo>/issues/<n>/comments \
  --jq '.[] | select(.user.login=="{{REVIEW_BOT_LOGIN}}")
        | select(.body | test("{{REVIEW_MARKER}}|{{REVIEW_UNAVAILABLE_MARKER}}"))
        | {id, updated_at, unavailable: (.body | contains("{{REVIEW_UNAVAILABLE_MARKER}}"))}'
```

Inline comments are **not** upserted. If your reviewer dedups them by a
fingerprint of (path, title), a finding already pinned is not restated on the
next push, so an inline comment created two commits ago is live rather than
stale, and still needs an answer.

Do not mistake the same bot's other comment types for a review, such as
preview-environment cards, the failed-workflow diagnosis from step 3, or the bot
answering someone's question. Match on the marker, not just the login.

### Reading the verdict

Read the findings, not the adjective in the header. The verdict line is usually
derived from the findings rather than written independently. Expect severities
(`high`, `medium`, `low`) and a cap on how many findings one turn reports. When
the reviewer's output fails to parse, the comment body may be a raw JSON blob
instead of markdown. Every finding is still there under the same keys, so read
them out of the JSON rather than treating the comment as unreadable.

### Handling findings

For **each** finding, decide on the merits. The review is often right and
sometimes not:

- **Valid.** Fix it, commit, push (checks restart, so back to step 1). The push
  re-reviews automatically, so there is nothing to ask for.
- **Not valid, or intentional.** Reply with the concrete reason, pointing at the
  code or the frozen contract that makes it intentional, in the finding's own
  thread where it has one:

```sh
# inline finding, threaded reply
gh api repos/{{GITHUB_ORG}}/<repo>/pulls/<n>/comments/<comment-id>/replies -X POST -F body=@/tmp/reply.md
# summary finding, normal PR comment
gh pr comment <n> --body-file /tmp/reply.md
```

Use `--body-file` or `-F body=@file` rather than inline body text. Long bodies on
the command line get mangled by quoting, and any hook that inspects command text
sees the whole review reply.

Mentioning `{{REVIEW_MENTION}}` in a reply gets the bot to answer you. A plain
question is a conversation, not a review, so it does not produce a fresh review.
Only a push does, or, where your reviewer supports it, a mention that asks for one
explicitly (for example a comment whose first line is `{{REVIEW_MENTION}} review`).
Use that when the per-PR budget is spent, then check that the reviewed-commit
footer names the head.

**Spell the mention exactly.** A near-miss handle can be a real GitHub user who
has nothing to do with your reviewer. Mentioning it notifies a stranger and does
nothing for the bot. And mentions are often matched even inside backticks, so do
not quote the mention in prose you post to a PR unless you mean to spend a review
turn.

No finding may be left dangling. Every one ends as either a pushed fix or a
posted reply. Keep a checklist of finding to FIXED or REPLIED.

### Then resolve the thread, because a reply is not a resolve

**Answering a finding does not release it.** A reply never changes a review
thread's `isResolved`. Branch protection's "require conversation resolution
before merging" counts unresolved threads, and so does any merge automation that
looks at them. So a PR whose every finding is fixed or answered can sit green and
unmerged until someone clicks resolve. We once found 28 of 30 open, non-draft PRs
in one repo held exactly that way, and another three sat green with every finding
answered for ten hours.

After the checklist is complete, **resolve every thread you FIXED and every low
or medium finding you REPLIED to on its merits**, outdated threads included. A
superseded head leaves them `isOutdated` with a null line, and they still count.

```sh
# list the open threads, with ids
gh api graphql -f query='query{repository(owner:"{{GITHUB_ORG}}",name:"<repo>"){pullRequest(number:<n>){reviewThreads(first:100){nodes{id isResolved isOutdated path comments(first:1){nodes{author{login} body}}}}}}}' \
  --jq '.data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved==false) | "\(.id) \(.path) \(.comments.nodes[0].body[0:80])"'
# resolve one
gh api graphql -f query='mutation{resolveReviewThread(input:{threadId:"<thread-id>"}){thread{isResolved}}}' --jq '.data.resolveReviewThread.thread.isResolved'
```

**The deliberate exception.** A high finding, or any finding under a "changes
requested" verdict, that you replied away rather than fixed stays
**unresolved**. That is the human hold in step 6 ("Human signal pending"), and
where conversation resolution is required the open thread is what keeps the PR
from merging until a person agrees with the reply. Never resolve a thread whose
finding is a real, unfixed bug.

Before reporting the review as handled, re-run the list query. It must print
nothing except the deliberate exceptions.

## 6. Merge (default, and only the risky stuff waits for a human)

Once the review is addressed, merge the PR yourself **by default** (when
`{{AUTO_MERGE}}` is `yes`). Leave it ready-for-review ONLY if it hits the risk
list below, and name the exact criterion in the report. "It feels big-ish" is not
a criterion. Either it matches a bullet or it merges.

Risk list, where a human merges (and where something merges green PRs by itself,
each one carries `{{HUMAN_MERGE_LABEL}}` from `gh pr create` on, see "Before
opening"):

- **Deploy and config repos**, `{{DEPLOY_REPOS}}`. A merge there is a production
  or staging rollout, not a code change.
- **DB schema migrations.** Any changed file under `{{MIGRATION_DIRS}}`,
  including merge-revision-only PRs.
- **Ingress and edge proxy config.** Controller config, annotations, proxy or
  buffer settings, anywhere.
- **Deploy and rollout surfaces.** Charts, `deploy/` manifests, and workflows
  that deploy, release or publish. Plain CI workflow tweaks (lint, test and build
  jobs that run on the PR itself) are NOT risky, and Dockerfiles are NOT risky
  when CI builds the image.
- **Auth and security surfaces.** Authn and authz, RBAC, session and CSRF
  handling, secrets or credential storage and rotation, token formats.
- **Public or machine-to-machine contracts.** Removing or renaming endpoints or
  fields that a deployed client depends on. Additive changes and routine golden
  or fixture updates do not count.
- **Destructive infrastructure paths.** Any change that can reach a stop,
  teardown or deprovision, a cloud provider delete (servers, networks, load
  balancers, volumes, buckets, DNS records), a cluster reset or data wipe, or
  namespace and volume deletion, and any change to the guards in front of those
  (delete protection, confirmation gates, circuit breakers). A change that looks
  routine, such as a backup job, can still reach one of those paths.
- **New cross-service dispatch.** A PR that adds a new job kind, trigger, mode or
  payload field that one service sends and another executes. These need a stated
  rollout order. The runner ships and is fully rolled out before the sender is
  switched on, in a later deploy. Ship both halves at once and the old runner
  may read the new trigger as something else entirely, a stop for instance.
- **Merge and deploy gates.** Whatever decides whether or when a change merges or
  deploys: merge queue settings and exclusions, branch protection and required
  checks, deploy readiness gates, and the rules in this skill that decide what
  merges by itself. A mistake here merges or ships other people's changes
  unreviewed.
- **Explicitly flagged for a human.** The PR body or the issue says a person
  must merge it, or it needs sign-off for this specific change (legal copy, pricing, retention
  numbers).
- **Human signal pending.** A CHANGES_REQUESTED review, pending requested
  reviewers, or unresolved non-bot comments. Also a review finding you
  replied-away rather than fixed, when it was `high` severity or the verdict was
  "changes requested". Let a human confirm the reply. A finding you actually
  fixed does not hold the PR, and neither does a low or medium one you argued
  down on its merits.
- **Very large.** `additions + deletions > {{SIZE_LIMIT_LINES}}` or
  `changedFiles > {{SIZE_LIMIT_FILES}}`
  (`gh pr view <n> --json additions,deletions,changedFiles,files`), not counting
  lockfiles, generated code, or golden and fixture churn. Big refactors and
  renames get a human eye even when green.

And as always, steps 1 to 5 must hold for the latest commit (checks green
**after** the final push, and the review footer naming that same commit) before
merging anything.

### Before merging: every Depends-on PR is in

Read the body's `Depends-on:` lines ("Before opening") and check each one with
`gh pr view <n> -R {{GITHUB_ORG}}/<repo> --json state,mergedAt`. A PR whose
dependency is not `MERGED` does not merge yet, and neither does one whose
dependency must be deployed first while that deploy has not finished. Report it
as waiting on the named PR rather than merging around it. A dependency you find
only in prose gets its line added first.

### Before merging: record the PR on the issue

*(Delete this block if you have no issue tracker, or replace the commands with
your tracker's. The lesson generalises even where the tooling does not.)*

**Required gate, not a nicety.** Automatic issue closing on merge needs the link
to exist in **both directions**, and in practice exactly one of them gets done. A
sweep of our tracker once found **a few hundred issues** parked in "in review" whose
delivering PRs had merged, some of them months earlier, all for want of
direction 1.

**1. The issue must reference the PR**, as a **full URL**:

```sh
{{TRACKER_LINK_CMD}}   # e.g. tracker comment <issue-id> "PR: https://github.com/{{GITHUB_ORG}}/<repo>/pull/<n>"
```

A short `<repo>#<n>` reference resolves only if your tooling already knows that
repo, which makes issue closure depend on each person's local setup. Use the URL.

**2. The PR must cite the issue** in the **title**, the **branch name**, or a
dedicated `{{TRACKER_CITE_RULE}}` line in the body. Body prose should *not*
count. That is deliberate, because PR bodies routinely list follow-up issues they *filed*, and
counting prose closes unfinished work. Verify rather than assume:

```sh
gh pr view <n> --json title,headRefName,body \
  --jq '[.title, .headRefName, (.body|split("\n")[]|select(test("^\\s*{{TRACKER_CITE_RULE}}")))] | join(" ")' \
  | grep -q "<issue-id>" || echo "NOT DELIVERY-CITED"
```

If it is not cited, the cheapest fix on an open PR is adding that line to the
body, since the branch name is fixed and retitling churns the log:

```sh
gh pr view <n> --json body --jq .body > /tmp/body.md
printf '\n{{TRACKER_CITE_RULE}} <issue-id>\n' >> /tmp/body.md
gh pr edit <n> --body-file /tmp/body.md
```

### Before merging: the changelog line

*(Delete this block if you keep no changelog.)*

**Required gate.** Changelog entries that get written get published. The gap is
the ones nobody writes, because no step of any PR asks for one. We once counted
a handful of changelog entries in a week in which dozens of feature PRs merged,
and several whole features shipped with no entry at all. This step asks.

It applies to a PR in a repo listed in `{{CHANGELOG_REPOS}}`. Read the line. It
counts only at the start of a body line:

```sh
gh pr view <n> -R {{GITHUB_ORG}}/<repo> --json body --jq .body | grep -m1 '^Changelog:' || echo "NO CHANGELOG LINE"
```

It has three forms:

```
Changelog: <URL of the docs PR that carries the entry>
Changelog: {{CHANGELOG_FILE}}
Changelog: none (<why>)
```

The first form points at a separate docs PR, wherever your docs live. The second form means the
entry ships in this PR, and the diff must touch that file
(`gh pr view <n> --json files`). `none` always gives the reason: nothing a user
can see, a feature flag that is still off (name the flag), or one step of a
feature whose last PR carries the entry (name that PR or issue).

**A missing line is yours to settle, not to hand back.** Read the title and what
the diff changes for a user: a command, flag, page, API route or field, limit,
price, default or notification, or a fix to something they could hit. Then add
`Changelog: none (<why>)` when nothing a user sees changed, or write the entry in
`{{CHANGELOG_FILE}}` in this PR and add the matching line. Add it the way any
body line is added (`gh pr view <n> --json body --jq .body > /tmp/body.md`,
append, `gh pr edit <n> --body-file /tmp/body.md`).

When the entry lives in a separate docs PR, that PR is published after this one
merges, once the change is live (step 7), not before.

### Merge, through the merge queue when the repo has one

First ask whether the default branch has a merge queue:

```sh
gh api graphql -f query='{repository(owner:"{{GITHUB_ORG}}",name:"<repo>"){mergeQueue(branch:"{{DEFAULT_BRANCH}}"){url}}}' \
  --jq '.data.repository.mergeQueue.url // "no merge queue"'
```

**Without a queue:**

```sh
gh pr merge <n> {{MERGE_METHOD}} --delete-branch
```

**With a queue, never merge around it.** `gh pr merge <n>` adds the PR to the
queue once its required checks pass (and turns on auto-merge until then). Never
pass `--admin`, which bypasses the queue. A merge around the queue moves the base
branch under every entry, makes the queue rebuild all of them, and lands a tree
nobody tested as merged. In one measured case two direct merges cost the queued
PRs two full rebuilds in under an hour.

- **A PR enters on a green run of its own at the head being merged, never
  before.** An early add is never a head start. "It will be green by the time its
  turn comes" is the reasoning behind two separate breaks of a default branch we
  watched, each red for hours.
- **While it is in the queue, do not push to it.** A push takes it out and
  restarts every entry behind it. Push only a change that has to land with this
  PR. A low review finding that arrives after it entered is a reply now and a
  follow-up PR later.
- **When the queue turns it away, answer with a push, not a re-run and a re-add
  at the same head.** The queue tested the PR merged onto the base branch as it
  stands now. Re-running the PR's own old run replays the base it was created on,
  so it passes again, the PR goes back in, and the queue fails it again. We
  watched one PR leave a queue six times at the same head in fourteen hours that
  way, a dozen CI runs for nothing. Merge `origin/<base>`, run what the merge
  brought (step 2), read the queue run's failed step, fix it, and push. Re-adding
  the same head is fair only when you can name why the cause went away without a
  push (the failing test was red on the base branch then and is green now, or the
  entry it conflicted with left the queue). Put that reason in the report.
- Watch the queue entry until it merges
  (`gh api graphql -f query='{repository(owner:"{{GITHUB_ORG}}",name:"<repo>"){mergeQueue(branch:"{{DEFAULT_BRANCH}}"){entries(first:50){nodes{state position pullRequest{number}}}}}}'`),
  then go on to step 7 with the merge commit.

If the merge is refused by branch protection (required approvals), report it as
blocked and do not work around it. Remember that merging to
`{{DEFAULT_BRANCH}}` may kick a deploy pipeline, so a merged PR can be live
shortly after. That is fine for ordinary features and fixes. If for this
particular PR the thought makes you hesitate, check whether the hesitation maps
to a risk-list bullet. If it does, leave it for a human. If it does not, merge.

## 7. Post-merge: the default branch is yours until it is green

Merging is not the end of the loop. The merge commit runs CI on
`{{DEFAULT_BRANCH}}` (and any deploy pipeline), and that run can fail even though
the PR was green. Two green PRs can conflict semantically, the canonical case
being two migration-bearing PRs merged back to back, which left the default
branch with two migration heads and failed preflight plus three test suites at
once. A deploy-only job never exercised on the PR can break, or a required suite
can flake. A shepherd that walks away at merge time leaves that red for whoever
looks next.

After each merge:

- **Watch the merge commit's runs** until they conclude:

  ```sh
  gh run list -R {{GITHUB_ORG}}/<repo> --branch {{DEFAULT_BRANCH}} --limit 5 \
    --json databaseId,conclusion,status,workflowName,displayTitle
  ```

  `{{CI_ALERT_CHANNEL}}` is the human-visible surface for these failures, and
  `gh run list` is the same signal at its source. Read the channel too where you
  can, because a teammate may already be discussing the failure there.

- **Publish the changelog entry** (if you kept that gate). When the `Changelog:`
  line names a docs PR, that PR merges once the build carrying this change is
  serving users, dated that day. Merged earlier, it tells users about something
  they do not have yet. Left open, nobody publishes it. We once had an entry sit
  as an open draft for eight days after its feature was live. Check what
  production actually runs (the deployed version or image tag, and whether its
  commit contains your merge, for example with
  `git merge-base --is-ancestor <merge sha> <deployed sha>`) before you merge it.

- **Batch rule.** When merging several PRs into one repo back to back, wait for
  the previous merge's default-branch run before the next merge whenever the PRs
  share a risk surface. **Always** wait when more than one carries a DB migration
  (each chains from the head its branch was cut at, so merging two in one window
  is precisely the two-head fork), and generally for generated-code, golden or
  deploy-surface pairs. Disjoint UI and backend pairs can merge without the wait.

- **On a red default-branch run**, before anything else:
  1. **Check whether it is already claimed.** A red default branch summons every
     watcher at once. Search open PRs and recently pushed branches on GitHub
     first, because GitHub is the one store every machine sees in real time,
     whereas an issue tracker that syncs at session boundaries cannot referee
     that race. Two of our machines once shipped duplicate fixes for the same red
     build with every tracker-side duplicate check green. Then check the tracker
     and `{{CI_ALERT_CHANNEL}}`. Joining someone's PR beats filing a twin.
  2. **No existing issue, so file one** (high priority, naming the failing check,
     the run id and the merge commit) and claim it.
  3. **Announce that you are working on it**, in `{{CI_ALERT_CHANNEL}}` and on
     the issue, so the claim is visible both ways.
  4. **Fix forward** through this same skill. Push the fix branch and open the
     **draft PR citing the issue before implementing**, because the draft PR is
     the claim every machine can see, then implement, shepherd to green and
     merge. Further merges into that repo pause until its default branch is green
     again. Shepherding more PRs onto a red default branch just buries the
     signal.

If the failure is not yours to fix, such as a parallel merge's breakage someone
else already claimed, say so in the report and hand the watch over instead of
looping.

## 8. Report

End with the PR URL, the final check status, **whether it merged (directly or
through the merge queue, naming which) or was left ready-for-review (with the
qualifying or disqualifying criterion and, where automation merges green PRs,
whether it carries `{{HUMAN_MERGE_LABEL}}` and since when)**, every time it left
the merge queue without merging (the reason, and the push that answered it), any
same-head re-add with the reason, conflict resolutions made if any, the
`Changelog:` line's answer (the docs PR and whether it is published, the entry in
this PR, or the reason there is none), any review threads left unresolved on
purpose, and a table of every review finding and how it was handled (fixed in
`<sha>`, or replied with a reason), naming the commit the review footer covers. If no review posted, say that plainly instead of implying
one came back clean. If blocked, whether by a red default branch, a check that
needs human re-run permissions, branch protection refusing the merge, or a
finding you cannot judge, say exactly what is blocking and stop the loop there
rather than looping forever. Three consecutive fix-push cycles that fail the same
check means stop and report.
