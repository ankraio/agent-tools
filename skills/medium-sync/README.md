# medium-sync

A Claude Code skill, plus the browser rig it drives, that cross-posts a blog's
articles to a Medium publication and keeps the Medium copies in parity with
the blog.

Invoke it with `/medium-sync`, or just ask to publish a post to Medium, sync
the blog to Medium, or check Medium and blog parity.

It was built for, and is in use on, a company engineering blog. Every fact
about that blog has been replaced with a placeholder or a config key, but the
pipeline and the reasons behind each step are unchanged.
See [Configure it](#configure-it) before first use.

## What it does

Medium issues no new API tokens, so everything runs through a dedicated Chrome
over CDP. The one canonical-safe entry point is Medium's own importer at
`medium.com/p/import`. It sets `rel=canonical` back to your blog and backdates
the story, so the blog stays the SEO original.

The importer also drops a lot on the floor. The pipeline is mostly about
putting it back:

1. **Import** the post from its blog URL as a draft.
2. **Restore the dropped content.** Code blocks (per-line CDP `insertText`,
   verified line by line after a reload), tables (as aligned monospace
   blocks), bullet lists, headings, whole tail sections, markdown images, and
   client-rendered charts (screenshotted off the live post, since HTML/CSS
   figures never import).
3. **Publish** into your publication with topics and one clean preview card,
   replacing any duplicate cards the site template embedded.
4. **Audit** published stories against the current blog source, because blogs
   are edited over time and the Medium copies drift.

## What it will not do

- **Links.** Creating a real hyperlink does not persist under automation.
  Every variant (Cmd+K, the toolbar, the DOM) fails silently. URLs go in as
  visible text, and turning them into links is a human step.
- **Beat the rate limit.** Medium allows roughly 2 story publishes per rolling
  24h. Updates to already-published stories are exempt. The pipeline attempts
  the batch and leaves the rest pending for the next day.
- **Recover a bad permanent URL.** If the leading graf is empty at first
  publish, Medium slugs the first *paragraph* into the permanent URL, and the
  only fix is delete and reimport. The title check before publishing is a
  hard gate, not a nicety.
- **Log in for you.** The dedicated Chrome profile holds a Medium session
  that a person creates by hand, once. No credential is stored anywhere in
  this tool.

## Configure it

There are two halves, and the installer checks both.

**1. `SKILL.md` placeholders.** Open `SKILL.md` and fill in the table in
section 0 (Chrome binary and profile, CDP port, sitemap URL, how to fetch a
post's source, card image URL, chart selector, topic rule). A global replace
is the easiest way, and it rewrites the table's left column too, which is
fine. Then:

```bash
grep -nE '\{\{[A-Z][A-Z_]*\**\}\}' SKILL.md   # must print nothing before you install
```

**2. The rig config.** Copy `rig/config.example.json` to
`rig/medium-sync.config.json` and fill it in. Every script reads its
site-specific values from that one file, or from the file named by the
`MEDIUM_SYNC_CONFIG` environment variable.

| Key | What it is | Default | Example |
| --- | --- | --- | --- |
| `blogOrigin` | **Required.** Scheme and host of the blog | | `https://blog.example.com` |
| `postPath` | Path of a post, with `{slug}` substituted. Origin plus path is what Medium imports and what the canonical link points at | `/blog/{slug}` | `/posts/{slug}/` |
| `publicationName` | **Required.** The publication's name exactly as Medium's "Submit to a publication" picker shows it | | `Example Engineering` |
| `publicationSlug` | **Required.** The path segment of story URLs in the publication (`medium.com/<slug>/...`), used to confirm a publish landed | | `example-engineering` |
| `titleSuffix` | What the site template appends to `<title>`, which the importer keeps. Set `""` if none | `""` | `" \| Example"` |
| `contactEmail` | Replaces Cloudflare's obfuscated `[email protected]` text. `null` skips the fix, and the repair then reports it as unfixed | `null` | `hello@example.com` |
| `skipLines` | Regular expressions for source lines the template renders itself (footers, newsletter blurbs), which are never restored | `[]` | `["^Subscribe to", "^Contact us:"]` |
| `cardAspect` | Width over height of the preview card, used to recognise imported copies of it | `1.905` | `1.905` (1200x630) |
| `cdpPort` | Chrome remote debugging port. Must equal `{{CDP_PORT}}` in `SKILL.md` | `9251` | `9251` |
| `postsFile` | The slug-to-story registry, relative to the config file | `posts.json` | `/home/me/src/blog/medium-posts.json` |

```bash
cd rig && node config.mjs --check   # must print "ok <path>" before you install
```

The registry (`posts.json`) and the repair spec (`fixup-spec.json`) are state
that grows as you publish. This repo ships only `posts.example.json` and
`fixup-spec.example.json`, with the fields explained in
[`rig/README.md`](rig/README.md). The registry is worth keeping somewhere
committed, so point `postsFile` at a path inside a repo you own.

Environment variables the scripts also read: `BLOG_DIR` (required by every
script that reads post source, deliberately without a default), `OG_DIR`
(card images, default `rig/og`), `FIXUP_SPEC` (default `rig/fixup-spec.json`)
and `NO_TITLE_FIX` (keeps `batch-import.mjs` from editing in the import
session, which `SKILL.md` always sets).

## Requirements

- Node 22.12 or newer (puppeteer-core 25 requires it), and `npm install` in
  `rig/` (puppeteer-core only).
- Google Chrome, launched with its own profile by the skill.
- A Medium account that can publish into the publication. Create the
  publication by hand first, because its Create button fails silently under
  automation.
- macOS as written. Editor shortcuts are sent as Cmd chords and images are
  converted with `sips`. Other platforms need both changed, which has not been
  tested.

The rig drives Medium's editor through its DOM (`.graf` paragraphs, the inline
`+` menu, the publish panel's button labels). That worked when this was
written. When Medium changes its editor, expect selectors to need updating,
and use `node rig/drive.mjs '<js>'` to find the new ones.

## Layout

```
SKILL.md   the ordered pipeline, which is what Claude follows
rig/       the scripts, and README.md, the trap ledger learned the hard way
test.sh    offline smoke tests
```

Read `rig/README.md` before changing anything in there. Most of its lines
exist because something failed in a way that was not obvious, and several of
the traps (editing an unhydrated draft, trusting an editor read-back,
publishing before an image reaches the CDN) corrupt a story silently rather
than erroring.

## Install

```bash
./install.sh                  # ~/.claude/skills/medium-sync (all repos)
./install.sh --project [DIR]  # DIR/.claude/skills/medium-sync (committable, default cwd)
```

The installer refuses while `SKILL.md` has placeholders or the rig config is
missing or fails `config.mjs --check`, unless you pass `--force`. It copies
`SKILL.md` and the rig. It overwrites the scripts and the config, but never an
installed `posts.json` or `fixup-spec.json`, because those hold what you have
published since. Then, once per machine:

```bash
cd ~/.claude/skills/medium-sync/rig && npm install
```

and log into Medium by hand in the dedicated Chrome window the skill launches.

## Tests

```bash
./test.sh
```

Offline only, with no Chrome and no network. It checks the frontmatter, that
every placeholder in `SKILL.md` is in its config table, that every rig script
parses and reads the CDP endpoint from the config, the config and path
contracts (no silent `BLOG_DIR` default, placeholder values rejected, the
non-breaking-space title match), `parse-post.mjs` against a fixture post, that
no machine-specific path has crept in, and that the installer refuses an
unconfigured copy and installs a configured one without clobbering the
registry.

What the tests cannot cover is Medium itself. To know it works end to end,
import one post to a draft, run steps 5 to 9 of the pipeline, and read the
`/p/<id>` preview against the blog before publishing anything.
