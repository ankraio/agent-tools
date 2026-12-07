# Example configuration

A filled-in section 0 for a small team: repos in one GitHub org, the
[Claude Code GitHub Action](https://github.com/anthropics/claude-code-action) as
the automated reviewer, Linear as the issue tracker, Postgres migrations under
`db/migrations/`, and a separate GitOps repo where a merge is a production
rollout.

Copy the right-hand column into `SKILL.md`, replacing each `{{PLACEHOLDER}}`
everywhere it appears. Most of them occur more than once.

| Placeholder | Value |
| --- | --- |
| `{{GITHUB_ORG}}` | `acme-inc` |
| `{{REPOS}}` | `api, web, worker, infra-gitops` |
| `{{DEFAULT_BRANCH}}` | `main` |
| `{{MERGE_METHOD}}` | `--squash` |
| `{{AUTO_MERGE}}` | `yes` |
| `{{REVIEW_BOT_LOGIN}}` | `claude[bot]` |
| `{{REVIEW_MARKER}}` | `<!-- claude-review -->` |
| `{{REVIEW_UNAVAILABLE_MARKER}}` | *(none, see below)* |
| `{{CI_DIAGNOSIS_MARKER}}` | *(none, so delete that bullet in step 3)* |
| `{{REVIEW_MENTION}}` | `@claude` |
| `{{REVIEW_WAIT_MINUTES}}` | `10` |
| `{{REVIEWED_COMMIT_FOOTER}}` | `Reviewed commit <sha>` |
| `{{CI_ALERT_CHANNEL}}` | `#eng-ci` |
| `{{MIGRATION_DIRS}}` | `db/migrations/` |
| `{{MIGRATION_MERGE_CMD}}` | `just db-merge-heads` |
| `{{DEPLOY_REPOS}}` | `infra-gitops` |
| `{{SIZE_LIMIT_LINES}}` | `1500` |
| `{{SIZE_LIMIT_FILES}}` | `50` |
| `{{LOCAL_GATE_RULE}}` | *(none, so delete that bullet)* |
| `{{HUMAN_MERGE_LABEL}}` | *(nothing merges by itself, so delete that subsection)* |
| `{{GENERATED_FILES}}` | `openapi\.json$\|schema\.graphql$` |
| `{{CHANGELOG_REPOS}}` | `api, web` |
| `{{CHANGELOG_FILE}}` | `CHANGELOG.md` under `## Unreleased` |
| `{{TRACKER_LINK_CMD}}` | `linear comment <issue-id> "PR: https://github.com/acme-inc/<repo>/pull/<n>"` |
| `{{TRACKER_CITE_RULE}}` | `Fixes:` |

## Notes on the reviewer

**Markers.** The skill matches the review by a hidden HTML comment, because a
login match alone catches the bot's *other* comments too: preview links, CI
diagnoses, replies to humans. If your reviewer posts no marker, add one to its
prompt, a single `<!-- claude-review -->` line at the top of the body, rather
than matching on the header text. Header text changes whenever someone edits the
prompt.

**No give-up marker.** The Claude Code GitHub Action does not post a "review
unavailable" notice. A failed turn just leaves the workflow run red and no
comment, so there is no third terminal state to poll for. Simplify the table in
step 5 to two rows and read the run instead:

```sh
gh run list -R acme-inc/<repo> --branch <headRefName> \
  --workflow claude-review.yml --limit 1 --json conclusion,status
```

A `failure` conclusion with no review comment is the "gave up" state. Say so in
the report, and do not call it a clean review.

**Upserted or not.** The skill assumes one summary comment edited in place,
because polling for a *new* comment after a push then waits forever. If your
reviewer posts a fresh comment per run instead, invert that: take the newest
comment by `created_at` and drop the "re-fetch the same id" paragraph. Check
which one you have before trusting either. It is a one-line difference in the
skill and a wait-forever bug if you get it backwards.

## Notes on the tracker

The two-directional link rule is the part worth keeping whatever tracker you use.
GitHub's own `Fixes #123` closes issues in the same repo for free, so if that is
your whole setup you can delete the block. Anything else, such as Linear, Jira or
a separate issue repo, needs the PR URL recorded on the issue as well, or the
issue parks in "in review" forever while the PR is long merged.
