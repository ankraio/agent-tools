#!/usr/bin/env bash
set -uo pipefail

# Smoke tests for the medium-sync tool. No network, no Chrome, no Medium. This
# only checks the things that would make the skill inert, machine-bound, or
# quietly tied to one particular blog.
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
RIG="${HERE}/rig"
FAILED=0
unset MEDIUM_SYNC_CONFIG BLOG_DIR FIXUP_SPEC

pass() { printf 'ok   %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; FAILED=1; }

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

PH_RE='\{\{[A-Z][A-Z_]*\}\}'

# 1. Frontmatter. A skill missing these loads as an unnamed no-op.
if head -n 1 "${HERE}/SKILL.md" | grep -qx -- '---' \
  && grep -qE '^name: medium-sync$' "${HERE}/SKILL.md" \
  && grep -qE '^description: .' "${HERE}/SKILL.md"; then
  pass "SKILL.md frontmatter"
else
  fail "SKILL.md frontmatter (needs ---, name: medium-sync, description:)"
fi

# 2. Every placeholder SKILL.md uses is in its section 0 table, and the table
# lists nothing the file does not use. A placeholder missing from the table is
# one nobody is told to fill in.
table="$(grep -E '^\| `\{\{' "${HERE}/SKILL.md" | grep -oE "${PH_RE}" | sort -u)"
body="$(grep -vE '^\| `\{\{' "${HERE}/SKILL.md" | grep -oE "${PH_RE}" | sort -u)"
if [[ -n "${table}" && "${table}" == "${body}" ]]; then
  pass "SKILL.md placeholders match its config table"
else
  fail "SKILL.md placeholders and config table differ (< only in table, > only in body)"
  diff <(printf '%s\n' "${table}") <(printf '%s\n' "${body}") | grep '^[<>]'
fi

# 3. Every key in config.example.json is documented in the README table.
if command -v node >/dev/null 2>&1; then
  missing=""
  for key in $(node -e "console.log(Object.keys(require('${RIG}/config.example.json')).join(' '))"); do
    grep -qF "| \`${key}\` |" "${HERE}/README.md" || missing="${missing} ${key}"
  done
  if [[ -z "${missing}" ]]; then
    pass "every rig config key is in the README table"
  else
    fail "rig config keys missing from the README table:${missing}"
  fi
fi

if ! command -v node >/dev/null 2>&1; then
  fail "node not on PATH; the remaining checks need it"
  exit 1
fi

# 4. Every rig script parses. `node --check` cannot resolve puppeteer-core
# without node_modules, so imports are checked separately below.
parse_ok=1
for f in "${RIG}"/*.mjs; do
  if ! node --check "$f" >/dev/null 2>&1; then
    fail "parse $(basename "$f")"
    node --check "$f" 2>&1 | head -3
    parse_ok=0
  fi
done
[[ ${parse_ok} -eq 1 ]] && pass "all rig scripts parse"

# 5. Local imports resolve: every ./x.mjs a script imports exists.
import_ok=1
for f in "${RIG}"/*.mjs; do
  for dep in $(grep -oE 'from "\./[a-z-]+\.mjs"' "$f" | grep -oE '[a-z-]+\.mjs'); do
    if [[ ! -f "${RIG}/${dep}" ]]; then
      fail "$(basename "$f") imports a missing ${dep}"
      import_ok=0
    fi
  done
done
[[ ${import_ok} -eq 1 ]] && pass "local imports resolve"

# 6. Nothing site-specific is hard-coded in the scripts. The CDP endpoint comes
# from config.mjs, and the only host any script names is medium.com.
cdp_ok=1
for f in "${RIG}"/*.mjs; do
  [[ "$(basename "$f")" == "config.mjs" ]] && continue
  if grep -qE '127\.0\.0\.1|localhost|9251' "$f"; then
    fail "$(basename "$f") hard-codes the CDP endpoint instead of using cdpUrl()"
    cdp_ok=0
  fi
  if grep -q 'puppeteer.connect' "$f" && ! grep -q 'browserURL: cdpUrl()' "$f"; then
    fail "$(basename "$f") connects without cdpUrl()"
    cdp_ok=0
  fi
done
[[ ${cdp_ok} -eq 1 ]] && pass "every script reads the CDP endpoint from config"
hosts="$(grep -ohE 'https?://[A-Za-z0-9.-]+' "${RIG}"/*.mjs | sort -u | grep -vxE 'https://medium\.com|http://127\.0\.0\.1')"
if [[ -z "${hosts}" ]]; then
  pass "no hard-coded site host in the rig"
else
  fail "hard-coded host(s) in the rig: ${hosts//$'\n'/ }"
fi

# 7. rig-paths contracts: paths resolve next to the scripts, and BLOG_DIR has
# no silent default (a stale source produces a wrong diff that looks real).
mkdir -p "${TMP}/src"
printf 'x\n' > "${TMP}/src/both.mdx"
printf 'x\n' > "${TMP}/src/both.md"
printf 'x\n' > "${TMP}/src/plain.md"
if node --input-type=module -e "
  import { RIG, rigPath, blogDir, blogFile } from '${RIG}/rig-paths.mjs';
  import { strict as assert } from 'node:assert';
  assert.equal(RIG, '${RIG}');
  assert.equal(rigPath('og', 'x.png'), '${RIG}/og/x.png');
  assert.equal(rigPath('/tmp/abs.png'), '/tmp/abs.png');
  delete process.env.BLOG_DIR;
  assert.throws(blogDir, /BLOG_DIR is not set/);
  process.env.BLOG_DIR = '${TMP}/src';
  assert.equal(blogDir(), '${TMP}/src');
  assert.equal(blogFile('both'), '${TMP}/src/both.mdx');
  assert.equal(blogFile('plain'), '${TMP}/src/plain.md');
  assert.throws(() => blogFile('absent'), /No absent.mdx or absent.md/);
"; then
  pass "rig-paths resolves, BLOG_DIR is required, .mdx wins over .md"
else
  fail "rig-paths contract"
fi

# 8. config contracts.
cat > "${TMP}/filled.json" <<'EOF'
{
  "blogOrigin": "https://blog.example.com/",
  "postPath": "/posts/{slug}/",
  "publicationName": "Example Engineering",
  "publicationSlug": "example-engineering",
  "titleSuffix": " | Example",
  "contactEmail": "hello@example.com",
  "skipLines": ["^Subscribe to"],
  "cdpPort": 9333,
  "postsFile": "registry/posts.json"
}
EOF
mkdir -p "${TMP}/registry"
printf '{"hello-world": {"id": "a1b2c3d4e5f6", "title": "Hello"}}\n' > "${TMP}/registry/posts.json"
if MEDIUM_SYNC_CONFIG="${TMP}/filled.json" node --input-type=module -e "
  import * as c from '${RIG}/config.mjs';
  import { strict as assert } from 'node:assert';
  assert.equal(c.cdpUrl(), 'http://127.0.0.1:9333');
  assert.equal(c.postUrl('hello-world'), 'https://blog.example.com/posts/hello-world/');
  const re = c.titleSuffixRe();
  assert.ok(re.test('A Title | Example'), 'suffix must match a non-breaking space');
  assert.ok(re.test('A Title | Example'));
  assert.ok(!re.test('A Title | Examples'));
  assert.equal('A Title | Example'.replace(re, ''), 'A Title');
  assert.ok(c.inPublicationRe().test('https://medium.com/example-engineering/a-title-a1b2c3d4e5f6'));
  assert.ok(!c.inPublicationRe().test('https://medium.com/p/a1b2c3d4e5f6/edit'));
  assert.equal(c.posts()['hello-world'].id, 'a1b2c3d4e5f6');
  assert.deepEqual(c.problems(), []);
" && MEDIUM_SYNC_CONFIG="${TMP}/none.json" node --input-type=module -e "
  import * as c from '${RIG}/config.mjs';
  import { strict as assert } from 'node:assert';
  assert.equal(c.cdpUrl(), 'http://127.0.0.1:9251');   // drive.mjs works with no config file
  assert.equal(c.titleSuffixRe(), null);
  assert.throws(() => c.need('blogOrigin'), /is not set/);
  assert.throws(() => c.posts(), /No post registry/);
" && ! MEDIUM_SYNC_CONFIG="${RIG}/config.example.json" node "${RIG}/config.mjs" --check >/dev/null 2>&1 \
  && MEDIUM_SYNC_CONFIG="${TMP}/filled.json" node "${RIG}/config.mjs" --check >/dev/null; then
  pass "config: defaults, need(), NBSP-safe suffix, registry path, --check rejects the bare example"
else
  fail "config contract"
fi

# 9. parse-post against a fixture post, run from a scratch copy of the rig so
# its specs/ output lands there. Covers frontmatter stripping, a blank line
# inside a fence, a table between fences (never an anchor), and the
# consecutive-fence rule (anchor on the previous block's last code line).
mkdir -p "${TMP}/rigcopy" "${TMP}/blog"
cp "${RIG}/rig-paths.mjs" "${RIG}/parse-post.mjs" "${TMP}/rigcopy/"
cat > "${TMP}/blog/fixture.mdx" <<'EOF'
---
title: Fixture
---
import Chart from "../components/Chart.astro";

Run the **first** command:

```sh
echo one

echo two
```

| a | b |
|---|---|
| 1 | 2 |

```js
console.log(1)
```
EOF
if BLOG_DIR="${TMP}/blog" node "${TMP}/rigcopy/parse-post.mjs" fixture >/dev/null 2>&1 \
  && node -e "
    const s = require('${TMP}/rigcopy/specs/fixture.json');
    const assert = require('node:assert/strict');
    assert.equal(s.blocks.length, 2);
    assert.equal(s.blocks[0].anchor, 'Run the first command:');
    assert.equal(s.blocks[0].code, 'echo one\n\necho two');
    assert.equal(s.blocks[1].anchor, 'echo two');
    assert.equal(s.blocks[1].code, 'console.log(1)');
  "; then
  pass "parse-post extracts code blocks and anchors from a fixture"
else
  fail "parse-post fixture"
fi

# 10. No machine-specific path may creep back in. That is what made the rig
# unshippable in the first place.
if grep -rnE '/Users/|/home/[a-z]' "${RIG}"/*.mjs "${RIG}"/*.json >/dev/null 2>&1; then
  fail "absolute home-directory path in the rig"
  grep -rnE '/Users/|/home/[a-z]' "${RIG}"/*.mjs "${RIG}"/*.json | head -5
else
  pass "no machine-specific absolute paths"
fi

# 11. Generated working directories stay out of git, and the shipped JSON parses.
ignore_ok=1
for d in node_modules og specs imgs charts; do
  if ! grep -qE "^${d}/?$" "${RIG}/.gitignore"; then
    fail "rig/.gitignore does not cover ${d}/"
    ignore_ok=0
  fi
done
[[ ${ignore_ok} -eq 1 ]] && pass "rig/.gitignore covers the generated dirs"
json_ok=1
for f in "${RIG}"/*.json; do
  node -e "JSON.parse(require('fs').readFileSync('$f', 'utf8'))" 2>/dev/null || { fail "invalid JSON $(basename "$f")"; json_ok=0; }
done
[[ ${json_ok} -eq 1 ]] && pass "shipped JSON parses"

# 12. The installer refuses this unconfigured copy.
if "${HERE}/install.sh" --project "${TMP}" >/dev/null 2>&1; then
  fail "install.sh accepted an unconfigured SKILL.md"
else
  pass "install.sh refuses an unconfigured SKILL.md"
fi

# A copy of the tool with every SKILL.md placeholder filled in.
configured_copy() {
  local dest="$1"
  mkdir -p "${dest}"
  cp -R "${HERE}/." "${dest}/tool"
  rm -rf "${dest}/tool/rig/node_modules" "${dest}/tool/rig/${2:-none}"
  sed -E 's/\{\{[A-Z][A-Z_]*\**\}\}/configured/g' "${HERE}/SKILL.md" > "${dest}/tool/SKILL.md"
}

# 13. ...and refuses a filled-in SKILL.md whose rig config is missing or is
# still the example.
configured_copy "${TMP}/noconf" medium-sync.config.json
if "${TMP}/noconf/tool/install.sh" --project "${TMP}/noconf" >/dev/null 2>&1; then
  fail "install.sh accepted a copy with no rig config"
else
  pass "install.sh refuses a copy with no rig config"
fi
configured_copy "${TMP}/exconf"
cp "${RIG}/config.example.json" "${TMP}/exconf/tool/rig/medium-sync.config.json"
if "${TMP}/exconf/tool/install.sh" --project "${TMP}/exconf" >/dev/null 2>&1; then
  fail "install.sh accepted the example config unfilled"
else
  pass "install.sh refuses the example config unfilled"
fi

# 14. A configured copy installs, lands SKILL.md and the rig, nothing
# generated, and a reinstall never clobbers the installed registry.
configured_copy "${TMP}/good"
cp "${TMP}/filled.json" "${TMP}/good/tool/rig/medium-sync.config.json"
printf '{"from": "source"}\n' > "${TMP}/good/tool/rig/posts.json"
mkdir -p "${TMP}/good/tool/rig/node_modules/x" "${TMP}/good/tool/rig/og"
T="${TMP}/proj/.claude/skills/medium-sync"
mkdir -p "${TMP}/proj"
if "${TMP}/good/tool/install.sh" --project "${TMP}/proj" >/dev/null 2>&1; then
  if [[ -f "${T}/SKILL.md" && -f "${T}/rig/config.mjs" && -f "${T}/rig/publish.mjs" \
     && -f "${T}/rig/package.json" && -f "${T}/rig/README.md" \
     && -f "${T}/rig/medium-sync.config.json" && -f "${T}/rig/posts.example.json" \
     && ! -e "${T}/rig/node_modules" && ! -e "${T}/rig/og" \
     && ! -e "${T}/README.md" && ! -e "${T}/test.sh" ]]; then
    pass "--project install of a configured copy lands SKILL.md + rig"
  else
    fail "--project install produced an unexpected tree"
    find "${T}" | head -30
  fi
  printf '{"from": "installed"}\n' > "${T}/rig/posts.json"
  if "${TMP}/good/tool/install.sh" --project "${TMP}/proj" >/dev/null 2>&1 \
     && grep -q installed "${T}/rig/posts.json"; then
    pass "reinstall keeps the installed posts.json"
  else
    fail "reinstall overwrote the installed posts.json"
  fi
else
  fail "install.sh --project exited non-zero on a configured copy"
  "${TMP}/good/tool/install.sh" --project "${TMP}/proj" 2>&1 | head -5
fi

# 15. The installer refuses a SKILL.md with no frontmatter rather than
# installing a silently inert skill, even with --force.
configured_copy "${TMP}/broken"
printf 'no frontmatter here\n' > "${TMP}/broken/tool/SKILL.md"
if "${TMP}/broken/tool/install.sh" --project "${TMP}/broken" --force >/dev/null 2>&1; then
  fail "install.sh accepted a SKILL.md with no frontmatter"
else
  pass "install.sh refuses a SKILL.md with no frontmatter"
fi

exit "${FAILED}"
