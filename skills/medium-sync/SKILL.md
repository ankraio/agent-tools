---
name: medium-sync
description: Cross-post {{BLOG_NAME}} articles to the Medium publication at {{MEDIUM_PUBLICATION_URL}} and keep the Medium copies in parity with the blog. Imports new posts through Medium's canonical-safe importer, restores what the importer drops (code blocks, tables, lists, images, charts), publishes with topics and one clean preview card, and audits existing stories against the current blog source. Use when asked to publish or cross-post a blog article to Medium, sync the blog to Medium, fix a Medium story, or check Medium and blog parity.
---

# medium-sync: cross-post blog articles to Medium

> **Configure before first use.** Every `{{...}}` token below is a fact about
> your blog or your machine. Fill them in, then run
> `grep -nE '\{\{[A-Z][A-Z_]*\**\}\}' SKILL.md` and confirm nothing is left.
> The rig has its own config file as well (see below). The installer checks
> both and refuses an unconfigured copy.

## 0. Configuration

Placeholders in this file:

| Placeholder | What it is | Example |
| --- | --- | --- |
| `{{BLOG_NAME}}` | How you refer to the blog, for the trigger description | `the Example Engineering blog` |
| `{{MEDIUM_PUBLICATION_URL}}` | The Medium publication the posts go to | `https://medium.com/example-engineering` |
| `{{CHROME_BIN}}` | The Chrome executable to launch | `/Applications/Google Chrome.app/Contents/MacOS/Google Chrome` |
| `{{CHROME_PROFILE_DIR}}` | A dedicated Chrome profile that holds the Medium login | `$HOME/.cache/medium-sync-chrome-profile` |
| `{{CDP_PORT}}` | Remote debugging port. Must equal `cdpPort` in the rig config | `9251` |
| `{{SITEMAP_URL}}` | The live sitemap, the server truth for which posts exist | `https://blog.example.com/sitemap.xml` |
| `{{BLOG_SOURCE_CMD}}` | A command that prints the deployed source of one post to stdout (see the contract in step 1) | `git -C ~/src/blog show "origin/main:content/blog/<slug>.mdx"` |
| `{{CARD_IMAGE_URL}}` | URL of a post's preview card image | `https://blog.example.com/blog/<slug>/og.png` |
| `{{CHART_SELECTOR}}` | CSS selector matching client-rendered charts on a live post | `article figure` |
| `{{TOPIC_RULE}}` | How to pick a post's Medium topics | `the frontmatter tags, minus "Announcements"` |

The rig reads everything else from `rig/medium-sync.config.json`: blog origin,
post path, publication name and URL slug, the title suffix the site appends,
the contact address, footer lines to skip, the preview card's aspect ratio, the
CDP port and where the post registry lives. Start from
`rig/config.example.json`. The table is in this skill's README. Run
`node config.mjs` in the rig to print what it resolved.

---

The rig is the `rig/` directory next to this SKILL.md. Read its `README.md`
first. It is the authoritative trap list, and this file is the process. All
commands below run from that directory. The scripts drive a dedicated Chrome
over CDP. Medium has no usable API (it issues no new integration tokens), and
the importer at `medium.com/p/import` is the only canonical-safe route, because
it sets `rel=canonical` back to the blog and backdates the story.

## Setup (every session)

0. `cd` into the rig, the `rig/` directory beside this SKILL.md
   (`~/.claude/skills/medium-sync/rig` for a user-scope install,
   `<repo>/.claude/skills/medium-sync/rig` for a project one). The scripts
   resolve their own `og/`, `specs/`, `imgs/` and `charts/` relative to
   themselves, so they also work from any cwd, but every command below assumes
   you are in the rig. Then run `node config.mjs --check`. If it fails, stop
   and report what it printed.

1. Dedicated Chrome. Its profile holds the Medium login. Do not use the user's
   main Chrome, a browser extension or an MCP browser, because those are
   single-session and shared with other work.

   ```sh
   curl -s --max-time 5 http://127.0.0.1:{{CDP_PORT}}/json/version >/dev/null || {
     nohup "{{CHROME_BIN}}" \
       --user-data-dir="{{CHROME_PROFILE_DIR}}" \
       --remote-debugging-port={{CDP_PORT}} --no-first-run --no-default-browser-check \
       "about:blank" >/dev/null 2>&1 & sleep 8; }
   curl -s -X PUT "http://127.0.0.1:{{CDP_PORT}}/json/new?about:blank" >/dev/null
   ```

   On the first run on a new machine the profile has no Medium session yet.
   Ask the user to open medium.com in that window and log in by hand, with an
   account that can publish into the publication. Never type credentials
   yourself.

2. `npm install --no-audit --no-fund` if `node_modules/` is missing.
3. If any script hangs with `Runtime.callFunctionOn timed out`, the renderer
   is wedged. Quit that Chrome only
   (`pkill -f -- "--user-data-dir={{CHROME_PROFILE_DIR}}"`), relaunch as
   above, and re-verify (with a reload) whatever edit was in flight. A wedged
   session can silently revert an unsaved edit.
4. Ad-hoc probing: `node drive.mjs '<js body>'` (`{browser, page, pages}` in
   scope, dialog auto-accept already wired).

## Publishing a NEW post (full pipeline, in this order)

1. **Discover and source.** `{{SITEMAP_URL}}` is the server truth for which
   posts exist. A local checkout of the blog is often stale. Write each post's
   source into a scratch directory without touching any shared working tree:

   ```sh
   mkdir -p /tmp/blog-src && {{BLOG_SOURCE_CMD}} > /tmp/blog-src/<slug>.mdx
   ```

   The scripts expect one file per post, named `<slug>.mdx` or `<slug>.md`,
   with YAML frontmatter between `---` lines and then a Markdown body (fenced
   code, pipe tables, `-`/`*`/`1.` lists, `#` headings, `>` quotes,
   `![alt](path)` images). Lines that start with `<` or `import` are skipped.
   It must be the version the blog actually deploys, so fetch first if the
   command reads a git remote. Export `BLOG_DIR=/tmp/blog-src` for every
   parse, patch and audit command below. Those scripts have no default and
   refuse to run without it, deliberately, because a stale source silently
   produces a wrong diff.
2. **Card.** `mkdir -p og && curl -sL -o og/<slug>.png "{{CARD_IMAGE_URL}}"`
   (with the slug substituted).
3. **Import.** `NO_TITLE_FIX=1 node batch-import.mjs <slug>`. It imports from
   `blogOrigin` + `postPath`. Never edit in the import session. Get the draft
   id from `medium.com/me/stories/drafts` (row labels may show body text
   instead of the title, which is cosmetic).
4. **Verify server truth** at `medium.com/p/<id>` (the PREVIEW, not the
   editor). Check the full length is there, then register the post in the
   posts registry (the `postsFile` from the config):
   `"<slug>": {"id": "<id>", "title": "<frontmatter title>"}`.
5. **Restore text content.** `BLOG_DIR=... node patch-content.mjs <slug>`
   restores tables (as aligned monospace code blocks), bullet lists, headings,
   paragraphs and quote samples, and replaces a Cloudflare-obfuscated
   `[email protected]` with `contactEmail` when that is set. It verifies itself
   against the source.
6. **Restore code blocks.** `BLOG_DIR=... node parse-post.mjs <slug>`, then
   `node insert-code.mjs https://medium.com/p/<id>/edit specs/<slug>.json`
   (per-line CDP `insertText` and a strict reload-verified comparison).
7. **Charts.** Client-rendered charts (HTML/CSS figures in the source) never
   import. Screenshot each one from the LIVE post:

   ```sh
   mkdir -p charts && node drive.mjs 'await page.goto("<post url>", { waitUntil: "networkidle2" });
     const figs = await page.$$("{{CHART_SELECTOR}}");
     for (const [i, f] of figs.entries()) await f.screenshot({ path: `charts/<slug>-${i}.png` });
     return figs.length'
   ```

   Then insert them as image segments at their preceding-paragraph anchors
   with `fixup.mjs` (step 8 shows how).
8. **Images.** Compare the source's `![...]` count against the draft's
   figures. For missing ones, add image segments to `fixup-spec.json`
   (`rig/fixup-spec.example.json` shows every field). The anchor is the
   preceding text line, and `file` is relative to the rig, e.g.
   `imgs/<name>.png`. Download images from `blogOrigin` + the path in the
   source, convert webp to png (`sips -s format png` on macOS), and run
   `node fixup.mjs <spec-key>`.
9. **Title check (CRITICAL).** Read the leading graf in the editor. If it is
   EMPTY, retype the frontmatter title (Selection-API focus, then type). An
   empty title makes Medium slug the first paragraph into the PERMANENT URL,
   and the only fix after publishing is delete and reimport. The import's
   title readback lies, so check the editor directly.
   `node audit-titles.mjs <slug>` compares the leading graf with the
   registered title, retypes an empty one and strips `titleSuffix`. Run it a
   second time after it changes anything, because a read right after the edit
   is stale. Medium stores the suffix's space as a non-breaking space, so
   never match it literally.
10. **Publish.** `node publish.mjs "<slug>:<id>:Topic1,Topic2,..."`. Topics
    are {{TOPIC_RULE}}, at most 5. It removes every imported card copy (a
    site template can embed the card more than once), re-adds one clean card
    at the bottom (it waits for Medium's CDN `src`, because a still-uploading
    blob is silently dropped), fills the topics, attaches the publication
    (`publicationName`) and clicks Approve and publish.
11. **Featured image.** If the story has body images or charts above the
    bottom card, Medium previews the FIRST image. Set the card explicitly via
    the editor's post-actions popover, then "Change featured image", pick the
    card thumbnail, Done, and Save and publish.
12. **Verify published.** The canonical link is the post's URL on the blog,
    the title is right, every figure loads (`naturalWidth > 0`), and text
    parity holds via `BLOG_DIR=... node audit-content.mjs <slug>` once the
    published URL is in the registry entry as `"url"`. Expect the publish
    date backdated to the original.

## Auditing and repairing EXISTING stories

Blogs edit old posts over time, so re-audit on request or after a site
redesign. Run `BLOG_DIR=<fresh source> node audit-content.mjs` for text. Its
table probe lacks pipe normalization, so `tableRows` counts on already-patched
posts are false positives, and patch-content's own verification is the one to
trust. Add a figure sweep comparing the source's image and figure counts to
each story. Repair via `fixup-spec.json` and `fixup.mjs` (segment types image,
para and code, with probe strings that make reruns idempotent), which
republishes the story when it changed anything. A blank grey preview is usually
a lazy-load hero placeholder imported as a real tiny image right after the
title. Delete it.

## Hard constraints

- **Rate limit.** Roughly 2 story publishes per rolling 24h. It arms after a
  burst and resets after a clear day, so attempt the batch, keep failures
  pending (`PENDING.txt`), and retry the next day. UPDATES to published
  stories ("Save and publish") are exempt.
- **Links NEVER persist under automation.** Cmd+K, the toolbar and every other
  variant fail silently. Insert URLs as visible text. Real links are a human
  step, so list them in the report.
- **Never edit an unhydrated draft.** Scroll until the "Originally published
  at" trailer renders, or until the graf count is stable at the bottom.
  Editing a partially loaded doc SAVES the truncation server-side.
- Editor reads right after edits can be STALE. Re-verify after a reload
  before trusting or republishing anything.
- Creating a publication is membership-gated, and its Create button fails
  silently on validation errors under automation. Publication names also
  collide with usernames. Create the publication by hand.
- Keyboard-extended selections (Shift+Arrow) run away in this editor. Only
  ever select via explicit DOM Ranges.
- The posts registry is the slug-to-story map every audit reads. Add each new
  post to it as part of publishing, or the next audit silently skips it.
