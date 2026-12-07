# Medium import rig

> The process entry point is the `medium-sync` skill (`../SKILL.md`), which
> holds the ordered pipeline. This README is the trap ledger and the script
> reference.

Imports blog posts into Medium as drafts through Medium's import tool
(`medium.com/p/import`), which sets `rel=canonical` back to the blog
automatically, then repairs what the importer drops and publishes into a
publication.

## Why not the API or a browser extension

- Medium's API issues no new integration tokens, and the RSS auto-syndication
  services that used to fill the gap are gone.
- Browser extensions and MCP browser servers are typically single-session and
  shared with other work. This rig runs its own Chrome profile so it never
  clashes with them.

## Configuration

Everything site-specific is read from one file, `medium-sync.config.json` in
this directory (or the file named by `MEDIUM_SYNC_CONFIG`). Start from
`config.example.json`. The key table is in `../README.md`.

```sh
node config.mjs           # print the resolved configuration
node config.mjs --check   # exit non-zero unless it is usable
```

Two more files hold state that grows as you publish. Neither ships in this
repo, only an example of each:

- **`posts.json`**, the slug-to-story registry (path set by `postsFile`).
  `patch-content`, `audit-content` and `audit-titles` read it. An entry is
  `{"id": "<12-hex story id>", "title": "<canonical title>", "url": "<published
  story URL>"}`, and `url` is present only once the story is published. A
  story with a `url` is treated as public, so the repair scripts republish it
  after editing. See `posts.example.json`.
- **`fixup-spec.json`**, the repair segments `fixup.mjs` applies (path
  overridable with `FIXUP_SPEC`). See `fixup-spec.example.json`. Each key is a
  free name, usually the slug, with a `-round2` style suffix for a second pass
  on the same story. Segment fields:
  - `type`: `image`, `para` or `code`
  - `anchor`: the start of the text line the segment goes after (first 50
    characters are matched, quotes and whitespace normalized)
  - `file` (image): path relative to this directory, e.g. `imgs/x.png`
  - `text` (para) or `code` (code): what to insert
  - `probe` (para, code): text whose presence means "already applied"
  - `afterFigures` (image): insert after any figures already following the
    anchor, for consecutive images
  - `force` (image): insert even if a figure already sits right after the
    anchor

## Usage

1. Launch the dedicated Chrome (its profile keeps the Medium login) on the
   port in `cdpPort`. SKILL.md has the exact command.
2. `npm install` in this directory (puppeteer-core only), then:

   ```sh
   NO_TITLE_FIX=1 node batch-import.mjs <slug> [slug...]
   node drive.mjs '<js body>'          # ad-hoc: {browser, page, pages} in scope
   node audit-titles.mjs [slug...]     # verify/repair titles against the registry
   node delete-drafts.mjs <id> [id...] # recovery: delete a bad draft, then reimport
   ```

| Script | What it does |
| --- | --- |
| `batch-import.mjs` | Imports posts as drafts through `medium.com/p/import`. |
| `patch-content.mjs` | Restores dropped tables, lists, headings, paragraphs and quotes from the source, and fixes the obfuscated contact address. Verifies itself. |
| `parse-post.mjs` | Writes `specs/<slug>.json`, the code blocks of a post and the text they follow. |
| `insert-code.mjs` | Types those code blocks into the draft and verifies them after a reload. |
| `fixup.mjs` | Applies `fixup-spec.json` segments (images, charts, paragraphs, code). |
| `bold-leads.mjs` | Re-applies bold lead-ins on reconstructed bullets. |
| `publish.mjs` | Replaces imported card copies with one bottom card, adds topics, attaches the publication and publishes. |
| `audit-content.mjs` | Diffs each post's source prose against its Medium copy. |
| `audit-titles.mjs` | Checks each registered story's title, retypes empty ones, strips the suffix. |
| `delete-drafts.mjs` | Deletes drafts by id from the drafts list. |
| `drive.mjs` | Runs an ad-hoc snippet against the dedicated Chrome. |
| `config.mjs`, `rig-paths.mjs` | Configuration and path resolution. |

## What is and is not in git

The scripts, `package.json`/`package-lock.json` and the `*.example.json` files
are checked in. The four working directories are not, because the blog is a
moving target and a committed copy of any of them goes stale silently:

    og/      the post's preview card, downloaded per SKILL.md
    specs/   BLOG_DIR=... node parse-post.mjs <slug>
    imgs/    downloaded from the blog origin + the path in the source (webp -> png)
    charts/  element.screenshot of each client-rendered chart on the live post

`BLOG_DIR` has no default, and the scripts that read post source
(`parse-post`, `patch-content`, `audit-content`, `bold-leads`) refuse to run
without it, for the same reason. A local checkout of the blog is routinely
behind what is deployed, and a stale source produces a wrong diff that looks
like a real one. Extract the deployed version per SKILL.md step 1. Everything
else the scripts read or write resolves relative to this directory, so they
work from any cwd.

## Traps (learned the hard way)

- If the site template appends a brand suffix to `<title>` (`titleSuffix`),
  imported titles end in it, and the space before the brand name is a
  NON-BREAKING space. A literal match never fires. The rig matches every space
  in the suffix as `\s+`.
- The editor pre-selects the whole title on load, so a Backspace can wipe it,
  and reading the title right after edits returns STALE text. The wipe only
  shows after a reload. Always re-audit titles in a second pass
  (`audit-titles.mjs`).
- The first-run "select text to format" drawer steals keyboard focus. Click
  `button.button--close[data-action="toggle-drawer"]` before editing.
- Empty heading grafs (an import artifact, often a dozen or more per post)
  resist programmatic deletion. They are cosmetic, so leave them for the human
  publish pass.
- Creating a publication requires a paid Medium membership. Drafts are added
  to a publication at publish time, so import order does not depend on it.
- The new-publication Create button fails SILENTLY on validation errors under
  automation (only a telemetry POST fires). The error toast only surfaced on a
  human click. Publication names also collide with usernames, so a name that
  matches an existing `@username` is rejected and you may need a variant.
- The importer DROPS code blocks, tables, bullet lists and, for some posts,
  whole tail sections. Always diff the imported draft against the source.
  `parse-post.mjs` and `insert-code.mjs` restore code, and `patch-content.mjs`
  reconstructs the rest.
- NEVER edit a draft before it is fully rendered. Editing an unhydrated doc
  SAVES the truncation. Hydrate by scrolling until the trailer renders or the
  graf count is stable at the bottom. Verify server truth via the `/p/<id>`
  preview, not the editor.
- Type code via CDP `Input.insertText` per line, with a real Enter between
  lines. `keyboard.type` corrupts complex code, and newlines inside a single
  `insertText` do not survive save. Blank lines inside a code block are
  dropped on save, so insert a single space instead. Verify strictly line by
  line AFTER a reload.
- The editor's `beforeunload` dialog wedges CDP. Always attach a
  `page.on("dialog")` auto-accept handler, and use `domcontentloaded`, because
  `networkidle2` never settles on editor pages.
- Wait for uploaded images to reach Medium's CDN (`src` matches
  `miro|cdn-images`) before publishing. A still-uploading blob is silently
  dropped.
- Medium rate-limits publishing to about 2 stories per rolling 24h, armed
  after a burst of rapid publishes. Updates to already-published stories are
  exempt.
- Publishing flow per story: remove the imported card figures, append
  `og/<slug>.png` at the bottom (the feed preview picks it up), add topics via
  atomic `insertText`, Submit, pick the publication, Approve and publish.
- In the publish panel, topics go in one atomic `insertText` per topic, never
  typed key by key. If a topic chip comes out wrong, the fix that worked was
  to read the input value back before pressing Enter and retype on a mismatch
  (`publish.mjs` does not do that check). At five topics Medium removes the
  topic input entirely, so a missing input can mean "full", not "not loaded
  yet".
- The publication picker after Submit loads flakily. If `publish.mjs` reports
  `ok: false` without reaching the publication, rerun it. It removes every
  card figure before adding one, so a rerun does not stack cards.
- `PENDING.txt` (ignored by git) is a local list of stories still waiting on
  a publish slot. Publishing is idempotent, since an already-published story
  fails harmlessly on the Publish click.
- For content repair, `audit-content.mjs` diffs each post's source prose
  against its Medium copy, and `patch-content.mjs` restores dropped tables (as
  aligned monospace code blocks), bullets, headings and paragraphs, fixes a
  Cloudflare-obfuscated `[email protected]` contact line, and republishes.
  `bold-leads.mjs` re-applies bold lead-ins on reconstructed bullets (Cmd+B on
  a Range selection works, and so do heading toggles). Creating LINKS does NOT
  persist under automation (Cmd+K, the toolbar, every variant), so links are a
  HUMAN step. Run `audit-content.mjs` after importing any new post.
- Site templates can embed the preview card more than once per page (ours did
  three times after a redesign), so imports arrive with duplicate card
  figures. `publish.mjs` removes ALL figures with the card's aspect ratio
  (`cardAspect`, about 1.905 for a 1200x630 card) and re-adds one clean card
  at the bottom.
- Import title READBACK is unreliable. ALWAYS verify the leading graf is
  non-empty before the first publish. An empty title makes Medium slug the
  first paragraph into the permanent URL, and delete plus reimport is the
  only fix.
- Empty trailing grafs swallow clicks. Target the last NON-EMPTY graf when
  appending.
- Discover posts from the live sitemap (server truth), not a local checkout,
  and read source from what is deployed. Never mutate a shared working tree
  to get it.
- A blank grey feed preview usually means the template lazy-loads its hero
  image and the importer took the placeholder (a few KB, grey) as a real image
  right after the title, which Medium then picks as the preview. Detect it by
  size (well under 15KB), delete it, and make sure the card remains. ALWAYS
  reload-verify a figure deletion before republishing, because a wedged
  session can silently revert it.
- Client-rendered charts (HTML/CSS figures in the source) never import, and
  the text pipeline skips raw HTML lines. Screenshot each chart element from
  the LIVE post (`element.screenshot`, saved under `charts/`) and insert them
  as image segments at their preceding-paragraph anchors with `fixup.mjs`.
- A full parity pass found three kinds of drift: markdown images dropped at
  import (restored via `fixup.mjs`, webp converted to png first), quote and
  sample blocks missing, and NEW lines added to old posts by later site edits.
  The blog is a moving target, so re-audit periodically.
- After adding body images, set the feed preview explicitly via the story's
  "Change featured image" popover (pick the card thumbnail). Otherwise Medium
  uses the FIRST body image.
- `audit-content.mjs`'s table probe lacks the pipe normalization
  `patch-content.mjs` has, so its table counts on patched posts are false
  positives.

## Platform

Written and run on macOS. Editor shortcuts are sent as Cmd (`Meta`) chords and
the image conversion uses `sips`. On another OS both need changing, and that
has not been tested.
