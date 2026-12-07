# linkedin-post

A Claude Code skill for a company's technical LinkedIn posts. It covers writing
them, reviewing them, answering the comments, and working out afterwards why the
reach was what it was. It comes with `checks/lint-post.py`, a linter for the
part of that a machine can judge.

Mostly it is a record of how a good technical post gets quietly wasted. It was
written for an audience of platform engineers, the kind who will correct a
wrong term in public and take the thread with them, so it spends more effort on
truth and shape than on persuasion. Invoke it with `/linkedin-post`.

Every company-specific fact has been replaced with a `{{PLACEHOLDER}}`, but the
advice and the reach findings behind it are unchanged. See
[Configure it](#configure-it) before first use.

## What it does

`SKILL.md` runs a post through a fixed pipeline:

```
draft  ->  checks/lint-post.py  ->  truth pass  ->  publish  ->  work the thread  ->  diagnose
```

1. **Payload first.** If the reader cannot take something away without clicking
   (a command, a number nobody publishes, a named failure mode), there is no
   post yet.
2. **Shape and voice.** Line count over word count, the fold, block length,
   contractions, uneven sentence rhythm, no writerly scaffolding.
3. **The truth pass.** Never invent the poster's experience, verify every date,
   CVE and version, and use terms exactly.
4. **Publishing and the thread.** Link in the first comment, no edits after
   publishing, no orchestrated comment bursts, and fast replies that carry the
   detail only the author has.
5. **Reach diagnosis.** Three ratios read in order, with the out-of-network
   share as the expansion signal, and a measured reading that shows why a low
   impression count at three hours is usually not a content failure.

## The mechanical half

`checks/lint-post.py` is the part that does not depend on anyone remembering:

```sh
python3 checks/lint-post.py draft.txt --image --strict
```

**Fails on:** the 3,000 character cap, em dashes in all three spellings, and any
link in the post body (links belong in the first comment). The em dash rule is
a house rule the skill ships with. If your style allows them, delete that check.
A double hyphen that starts a command-line option, such as `--all-namespaces`,
is not treated as a dash.

**Warns on:** a hook that overruns the fold, blocks over 45 words, numbered
items packed into one block, too few contractions, monotone sentence rhythm,
corporate phrasing, a post with no runnable payload, and too many hashtags.

**And prints every first-person sentence for the author to confirm.** This is
the check that matters most. A model must never invent the poster's experience,
and the linter is what turns that rule into something you cannot skip.

The payload check recognises a line as a command when it starts with a common
CLI (`kubectl`, `helm`, `git`, `curl`, `jq` and so on). Add your own product's
CLI to `CMD_START` in the script if your posts use it.

## Why two of the checks exist

**`--image`.** In one measured case, real effort went into a 136-character hook
on a post with an image attached. With an image the preview truncates far
harder, so most of that hook sat behind "see more" and the image had to stop the
scroll on its own. Nobody noticed in review. The linter would have.

**The first-person list.** In the same case, a humanising first-person line was
drafted, flagged for the author and never confirmed. A colleague then turned it
into a public claim of first-hand experience in the comments. The gap between a
drafted hedge and a public claim is exactly what the truth pass exists to close.

## What it will not do

Judge voice, verify a claim, or decide whether the post is worth publishing.
Sections 2 to 4 of `SKILL.md` are a human read. The linter only guarantees the
post is not mechanically broken.

## Configure it

Open `SKILL.md`, fill in the table under "Configuration", then:

```bash
grep -nE '\{\{[A-Z][A-Z_]*\**\}\}' SKILL.md   # must print nothing before you install
```

| Placeholder | What it is |
| --- | --- |
| `{{COMPANY}}` | The company the posts are for |
| `{{PRODUCT}}` | The product a post may mention once, often the same as the company |
| `{{AUDIENCE}}` | Who reads the posts. The example is the audience the skill was written for. |
| `{{POSITIONS}}` | Where your standing technical positions are written down. Delete its row and its one sentence if you have none. |

`install.sh` runs the same check and refuses unless you pass `--force`. A skill
with live placeholders writes posts for a company that does not exist.

The advice is not audience-neutral, and `SKILL.md` says so. If your readers do
not run commands, rewrite the archetype table in section 0 rather than keeping
advice that does not fit them.

## Worked example

[`reference/worked-example.md`](reference/worked-example.md) runs the linter on
an invented draft, explains each warning, and lints the fixed version. The draft
is made up. The lint output is real.

## Install

```bash
./install.sh              # ~/.claude/skills/linkedin-post (all repos)
./install.sh --project    # <cwd>/.claude/skills/linkedin-post (committable)
```

The installer copies `SKILL.md`, `checks/` and `reference/` together, because a
skill that names a linter which did not install is worse than one that never
mentioned it. Then `/linkedin-post` in a new Claude Code session.

## Tests

```bash
./test.sh
```

No network and no LinkedIn. It checks the frontmatter, that every placeholder
has a table row, every linter rule against a small fixture, that the installer
refuses an unconfigured copy, and that a configured copy installs cleanly into a
temp directory.
