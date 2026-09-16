# agent-tools

Tooling we use to run coding agents day to day, packaged so anyone can use it.

Everything here started as something we built for ourselves and then stripped of
anything specific to us. Where a tool needs to know your org, your CI, your
reviewer or your issue tracker, it asks for it as a `{{PLACEHOLDER}}` you fill in
rather than assuming ours.

## What is in here

| Tool | What it does |
| --- | --- |
| [`skills/pr-shepherd/`](skills/pr-shepherd/) | A Claude Code skill that drives a fresh pull request to merged: resolves conflicts, watches CI to green, un-drafts, answers every finding from your automated reviewer, and merges. Risky PRs (migrations, deploy rollouts, ingress, auth, very large diffs) stop at ready-for-review for a human, and the report names the criterion that held them back. |

More will land here as we de-brand it. The layout has room for `hooks/` and
`scripts/` alongside `skills/`, and those directories appear when the first one
does.

## Using a tool

Each tool is self-contained: a README, whatever the tool is, and an `install.sh`
that copies it into place. Read the tool's README first, because most of them
need configuring before they do anything useful.

```bash
git clone https://github.com/ankraio/agent-tools.git
cd agent-tools/skills/pr-shepherd
# fill in the placeholders in SKILL.md first
./install.sh --project /path/to/your/repo
```

Installers **copy** files out of the checkout, so installing does not leave your
tools pointing at a clone that might move or change under them. The flip side is
that pulling this repo does not update anything you already installed. Re-run the
installer.

## What belongs here

Anything that helps an agent do real work in a real repo, and that a stranger can
use without knowing anything about us: skills, hooks, prompts, small scripts.

What does not belong here: anything naming our org, repos, clusters, tracker,
Slack channels, customers or staff, and anything whose value depends on our
internal setup. The point of this repo is that the tools work somewhere else.

That rule is enforced by reading, not by tooling, so see
[CONTRIBUTING.md](CONTRIBUTING.md) for the checklist we use before a tool lands
here.

## Support

None promised. These are our working tools, published because they were useful to
us and might be useful to you. Issues and pull requests are welcome, and we read
them, but this is not a product and nothing here carries a support commitment.

The war stories in these files are real, and they are the most useful part.
Where a rule looks oddly specific, it is usually because the obvious alternative
broke something for us.

## License

MIT. See [LICENSE](LICENSE).
