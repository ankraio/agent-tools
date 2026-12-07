# agent-tools

Tooling we use to run coding agents day to day, packaged so anyone can use it.

Everything here started as something we built for ourselves and then stripped of
anything specific to us. Where a tool needs to know your org, your CI, your
reviewer or your issue tracker, it asks for it as a `{{PLACEHOLDER}}` you fill in
rather than assuming ours.

## What is in here

| Tool | What it does |
| --- | --- |
| [`skills/pr-shepherd/`](skills/pr-shepherd/) | A Claude Code skill that drives a fresh pull request to merged: resolves conflicts, watches CI to green, un-drafts, answers every finding from your automated reviewer and resolves the threads, and merges, through the merge queue when the repo has one. Risky PRs (migrations, deploy rollouts, ingress, auth, destructive infrastructure, very large diffs) stop at ready-for-review for a human, and the report names the criterion that held them back. |
| [`skills/fix-bead/`](skills/fix-bead/) | A Claude Code skill that takes one [beads](https://github.com/gastownhall/beads) issue from open to a draft PR that cites it. It checks the bead is still real and not already being worked, works in its own worktree, and records the PR on the bead. When the bead needs a decision or has no clear owner repo, it stops and says why instead of guessing. Merging is left to `pr-shepherd`. |
| [`skills/linkedin-post/`](skills/linkedin-post/) | A Claude Code skill for a company's technical LinkedIn posts: payload first, shape and voice, a truth pass that refuses to invent the poster's experience, and reading reach afterwards. Ships with a linter that enforces the 3,000 character cap, bans em dashes and in-body links, and lists every first-person claim for the author to confirm. |
| [`skills/medium-sync/`](skills/medium-sync/) | A Claude Code skill plus a Chrome browser rig that cross-posts a blog's articles to a Medium publication through Medium's canonical-safe importer, then restores what the importer drops (code blocks, tables, lists, images, charts) and publishes with topics and one clean preview card. It also checks existing Medium stories against the blog source and repairs drift. |
| [`skills/perf-suite/`](skills/perf-suite/) | A Claude Code skill and a plain kubectl script that benchmark any Kubernetes cluster from inside it: k6 HTTP load against a podinfo target with SLO thresholds, iperf3 cross-node throughput, and fio and sysbench on every node, one phase at a time. It exits non-zero on an SLO breach so CI can gate on it. |
| [`hooks/resource-guards/`](hooks/resource-guards/) | Machine-wide CPU and memory guards for a Mac running several Claude Code sessions: one lint or typecheck at a time, no new heavy builds or tests while the machine is thrashing, and a `go` shim that queues whole-module Go runs into FIFO slots. Ships with an installer and a test suite that runs against a temp `HOME`. |

More will land here over time. The layout has room for `scripts/`
alongside `skills/` and `hooks/`, and that directory appears when the first
script does.

## Using a tool

Each tool is self-contained: a README, whatever the tool is, and an `install.sh`
that copies it into place. Read the tool's README first, because most of them
need configuring before they do anything useful. Skills that need your facts
carry placeholders and refuse to install until they are filled in. Tools that
need none (`perf-suite`, `resource-guards`) install as they are.

```bash
git clone https://github.com/ankraio/agent-tools.git
cd agent-tools/skills/pr-shepherd
# fill in the placeholders in SKILL.md first
./install.sh --project /path/to/your/repo
```

Installers **copy** files out of the checkout, so installing does not leave your
tools pointing at a clone that might move or change under them. The flip side is
that pulling this repo does not update anything you already installed. To see
what changed in a tool since you installed it, run
`git log --oneline <commit you installed from>..origin/main -- <tool dir>`,
carry your configuration over, and re-run the installer.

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
