#!/usr/bin/env bash
set -uo pipefail

# Smoke tests for the linkedin-post tool. No network, no LinkedIn: this only
# checks the things that would make the skill inert (bad frontmatter), name a
# script that is not there, install an unconfigured copy, or let a mechanically
# broken post through.
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
SKILL="${HERE}/SKILL.md"
LINT="${HERE}/checks/lint-post.py"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
FAILED=0

pass() { printf 'ok   %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; FAILED=1; }

# A skill missing frontmatter loads as an unnamed no-op, and one whose name does
# not match its directory installs under a name nobody can invoke.
if head -n 1 "${SKILL}" | grep -qx -- '---' \
  && grep -qx 'name: linkedin-post' "${SKILL}" \
  && grep -qE '^description: .' "${SKILL}"; then
  pass "SKILL.md frontmatter (name: linkedin-post)"
else
  fail "SKILL.md frontmatter (needs ---, name: linkedin-post, description:)"
fi

[[ -x "${LINT}" ]] && pass "checks/lint-post.py is executable" \
  || fail "checks/lint-post.py missing or not executable"

python3 -c "import ast,sys; ast.parse(open(sys.argv[1]).read())" "${LINT}" 2>/dev/null \
  && pass "lint-post.py parses" || fail "lint-post.py has a syntax error"

bash -n "${HERE}/install.sh" 2>/dev/null \
  && pass "install.sh parses" || fail "install.sh has a syntax error"

# SKILL.md must not name a check or a reference that did not ship.
if grep -q 'checks/lint-post.py' "${SKILL}"; then
  pass "SKILL.md points at the linter that exists"
else
  fail "SKILL.md does not reference checks/lint-post.py"
fi
missing_refs=""
for ref in $(grep -oE 'reference/[A-Za-z0-9._-]+' "${SKILL}" "${HERE}/README.md" | cut -d: -f2 | sort -u); do
  [[ -f "${HERE}/${ref}" ]] || missing_refs="${missing_refs} ${ref}"
done
[[ -z "${missing_refs}" ]] && pass "every reference/ file SKILL.md and README name exists" \
  || fail "named but missing:${missing_refs}"

# Every placeholder the skill uses must be explained in its configuration table,
# or a reader has no way to know what to put there.
untabled=""
for p in $(grep -oE '\{\{[A-Z][A-Z_]*\}\}' "${SKILL}" | sort -u); do
  grep -qF "| \`${p}\` |" "${SKILL}" || untabled="${untabled} ${p}"
done
[[ -z "${untabled}" ]] && pass "every placeholder has a row in the configuration table" \
  || fail "placeholders missing from the table:${untabled}"

run_lint() { python3 "${LINT}" "$@" >"${TMP}/out" 2>&1; echo $?; }

# A clean post: short blocks, contractions, a payload, no links, no em dashes.
cat > "${TMP}/clean.txt" <<'POST'
A lot of production clusters still pull images tagged latest.

No judgement. It's the default in half the tutorials out there.

It just means a restart can quietly change what's running.

So don't audit by hand. Start with this:

kubectl get pods -A -o jsonpath='{..image}' | tr ' ' '\n' | grep ':latest' | sort | uniq -c

Ten seconds and you've got your list. The top few rows are usually most of it.

What's at the top of yours?
POST
[[ "$(run_lint "${TMP}/clean.txt")" == "0" ]] \
  && pass "clean draft exits 0" || { fail "clean draft should exit 0"; cat "${TMP}/out"; }

# House rule: no em dashes, all three spellings, spaced or not.
for d in '—' '–' ' -- ' '--'; do
  printf 'A line with an%sdash in it.\n' "$d" > "${TMP}/dash.txt"
  if [[ "$(run_lint "${TMP}/dash.txt")" == "1" ]] && grep -q 'em dash' "${TMP}/out"; then
    pass "em dash rejected ('${d}')"
  else
    fail "em dash not rejected ('${d}')"
  fi
done

# A command-line long option is not a dash. Engineers' posts are full of them.
printf 'Run this.\n\nkubectl get pods --all-namespaces --field-selector=status.phase!=Running\n' > "${TMP}/flag.txt"
run_lint "${TMP}/flag.txt" >/dev/null
if grep -q 'em dash' "${TMP}/out"; then
  fail "long option --all-namespaces mistaken for an em dash"
else
  pass "long options are not em dashes"
fi

# Links belong in the first comment; an in-body link cuts reach hard.
printf 'Read the guide at https://example.com/blog/thing for more.\n' > "${TMP}/link.txt"
if [[ "$(run_lint "${TMP}/link.txt")" == "1" ]] && grep -q 'link in the body' "${TMP}/out"; then
  pass "in-body link rejected"
else
  fail "in-body link not rejected"
fi

# The 3000 character cap is hard.
python3 -c "print('word ' * 700)" > "${TMP}/long.txt"
if [[ "$(run_lint "${TMP}/long.txt")" == "1" ]] && grep -q 'over LinkedIn' "${TMP}/out"; then
  pass "over-cap draft rejected"
else
  fail "over-cap draft not rejected"
fi

# The check that matters most: never invent the author's experience.
printf "I ran this migration myself last spring.\n\nIt broke twice.\n" > "${TMP}/claim.txt"
run_lint "${TMP}/claim.txt" >/dev/null
if grep -q 'first-person claim' "${TMP}/out"; then
  pass "first-person claims flagged for confirmation"
else
  fail "first-person claims not flagged"
fi

# An attached image truncates the preview harder, so the hook budget shrinks.
printf 'This opening line is deliberately just over one hundred characters long so it trips the image fold check.\n\nBody.\n' > "${TMP}/hook.txt"
run_lint "${TMP}/hook.txt" --image >/dev/null
if grep -q 'fold with an image' "${TMP}/out"; then
  pass "--image tightens the hook budget"
else
  fail "--image did not tighten the hook budget"
fi

# Missing draft should report, not traceback.
if [[ "$(run_lint "${TMP}/nope.txt")" == "1" ]] && grep -q 'cannot read' "${TMP}/out"; then
  pass "missing draft reports cleanly"
else
  fail "missing draft should report cleanly"
fi

# The skill's own prose must obey the rule it enforces. SKILL.md is exempt
# because it has to quote the characters it bans.
if [[ -z "$(grep -n '—\|–' "${HERE}/README.md" "${HERE}/reference"/*.md || true)" ]]; then
  pass "README and reference are em-dash free"
else
  fail "em dash found in README or reference"
fi

# The installer. HOME points into the temp dir so no test can write to the real
# one, and every run names its --project target explicitly.
export HOME="${TMP}/home"
mkdir -p "${HOME}" "${TMP}/proj-raw" "${TMP}/proj-ok"

if "${HERE}/install.sh" --project "${TMP}/proj-raw" >"${TMP}/out" 2>&1; then
  fail "install.sh installed an unconfigured copy"
elif [[ -e "${TMP}/proj-raw/.claude" ]]; then
  fail "install.sh refused but still wrote files"
else
  pass "install.sh refuses an unconfigured copy"
fi

# A fully configured copy must install cleanly. A guard the skill's own prose
# trips over would refuse it forever.
cp -R "${HERE}" "${TMP}/src"
python3 - "${TMP}/src/SKILL.md" <<'PY'
import re, sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
open(path, "w", encoding="utf-8").write(re.sub(r"\{\{[A-Z][A-Z_]*\}\}", "Example Co", text))
PY
if "${TMP}/src/install.sh" --project "${TMP}/proj-ok" >"${TMP}/out" 2>&1 \
  && [[ -f "${TMP}/proj-ok/.claude/skills/linkedin-post/SKILL.md" ]] \
  && [[ -x "${TMP}/proj-ok/.claude/skills/linkedin-post/checks/lint-post.py" ]] \
  && [[ -f "${TMP}/proj-ok/.claude/skills/linkedin-post/reference/worked-example.md" ]]; then
  pass "a configured copy installs SKILL.md, checks/ and reference/"
else
  fail "a configured copy did not install cleanly"
  cat "${TMP}/out"
fi
[[ -z "$(ls -A "${HOME}")" ]] && pass "installer tests left HOME untouched" \
  || fail "installer tests wrote under HOME"

exit "${FAILED}"
