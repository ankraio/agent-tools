#!/usr/bin/env python3
"""Mechanical lint for a LinkedIn post draft.

Checks only what a machine can judge. Voice, truth and positioning still need a
human read (SKILL.md sections 2 to 4). Pass the draft as plain text, exactly as
it will be pasted into LinkedIn.

    python3 lint-post.py draft.txt [--image] [--strict]

    --image   a photo or graphic is attached, so the text preview truncates
              much harder and the hook budget shrinks
    --strict  warnings exit non-zero too

Exit 0 clean, 1 on any FAIL (or any WARN under --strict).
"""
import argparse
import re
import sys

CAP = 3000
TIGHT = 2600
HOOK_TEXT = 140
HOOK_IMAGE = 100
BLOCK_WORDS = 45

# Phrases that mark a post as written by a committee rather than a person.
CORPORATE = [
    "excited to announce", "excited to share", "thrilled to", "delighted to",
    "game-changer", "game changer", "leverage", "delve", "in today's",
    "in conclusion", "let's dive in", "dive deep", "it's worth noting",
    "at the end of the day", "move the needle", "best-in-class", "synergy",
    "unlock the power", "revolutionize", "seamless", "cutting-edge",
    "we are proud", "i am humbled", "humbled to",
]

# A line starting with one of these counts as a runnable payload. Add your own
# product's CLI to the list if your posts use it.
CMD_START = re.compile(
    r"^\s*(kubectl|helm|git|docker|curl|gh|jq|awk|sed|grep|python3?|npm|go|terraform|aws|psql)\b"
)
FIRST_PERSON = re.compile(r"\b(I|I'?m|I'?ve|I'?d|I'?ll|we|we'?ve|we'?re|my|our|me|us)\b", re.I)
DASH = re.compile(r"[—–]|(?<!-)--(?!-)")


class Report:
    def __init__(self):
        self.fails, self.warns, self.notes = [], [], []

    def fail(self, msg):
        self.fails.append(msg)

    def warn(self, msg):
        self.warns.append(msg)

    def note(self, msg):
        self.notes.append(msg)

    def render(self):
        for m in self.fails:
            print(f"FAIL  {m}")
        for m in self.warns:
            print(f"WARN  {m}")
        for m in self.notes:
            print(f"note  {m}")
        if not self.fails and not self.warns:
            print("ok    mechanical checks clean")
        print(f"\n{len(self.fails)} fail, {len(self.warns)} warn")


def blocks(text):
    return [b for b in text.split("\n\n") if b.strip()]


def sentences(text):
    stripped = "\n".join(
        l for l in text.split("\n") if not CMD_START.match(l)
    )
    return [s.strip() for s in re.split(r"(?<=[.?!])\s+", stripped) if s.strip()]


def em_dashes(text):
    """Every em or en dash, plus a double hyphen typed as one.

    A double hyphen that starts a word after whitespace is a command-line long
    option (kubectl get pods --all-namespaces), not a dash, and a post for
    engineers is full of them.
    """
    found = []
    for m in DASH.finditer(text):
        if m.group() == "--":
            before = text[m.start() - 1] if m.start() > 0 else "\n"
            after = text[m.end()] if m.end() < len(text) else ""
            if before.isspace() and after.isalpha():
                continue
        found.append(m)
    return found


def check(text, has_image, rep):
    n = len(text)
    if n > CAP:
        rep.fail(f"{n} chars, over LinkedIn's {CAP} cap by {n - CAP}. Cut whole sentences, not words.")
    elif n > TIGHT:
        rep.warn(f"{n} chars. Under the cap but tight; {TIGHT} leaves room to fix a typo before posting.")
    else:
        rep.note(f"{n} chars (cap {CAP})")

    # House rule: no em dashes, in all three spellings.
    for m in em_dashes(text):
        line = text[:m.start()].count("\n") + 1
        rep.fail(f"em dash on line {line}: ...{text[max(0, m.start()-30):m.end()+30]}...")

    # Links belong in the first comment. In-body links cut reach hard.
    for m in re.finditer(r"https?://\S+|\bwww\.\S+", text):
        line = text[:m.start()].count("\n") + 1
        rep.fail(f"link in the body on line {line} ({m.group()[:50]}). Links go in the first comment.")

    lines = [l for l in text.split("\n") if l.strip()]
    if lines:
        hook, budget = lines[0], HOOK_IMAGE if has_image else HOOK_TEXT
        if len(hook) > budget:
            where = "with an image attached" if has_image else "text-only"
            rep.warn(f"hook is {len(hook)} chars; {budget} is the fold {where}. The rest is behind 'see more'.")
        else:
            rep.note(f"hook {len(hook)} chars (fold ~{budget})")
    if has_image:
        rep.note("image attached: the image is now the scroll-stopper, not the hook (SKILL.md section 1)")

    bl = blocks(text)
    longest = max(bl, key=lambda b: len(b.split())) if bl else ""
    lw = len(longest.split())
    if lw > BLOCK_WORDS:
        rep.warn(f"longest block is {lw} words (max {BLOCK_WORDS}): \"{longest.split(chr(10))[0][:60]}...\" Split it.")
    else:
        rep.note(f"{len(bl)} blocks, longest {lw} words")

    # A numbered list whose items are not separated by blank lines reads as one
    # paragraph on a phone.
    for b in bl:
        items = [l for l in b.split("\n") if re.match(r"^\s*\d+[.)]\s", l)]
        if len(items) > 1:
            rep.warn(f"{len(items)} numbered items packed into one block. Put a blank line between them.")
            break

    contractions = len(re.findall(r"\w['’]\w", text))
    if contractions == 0:
        rep.warn("zero contractions. Reads as a press release; write it the way you would say it.")
    elif contractions < 5:
        rep.warn(f"only {contractions} contractions. Probably still stiff.")
    else:
        rep.note(f"{contractions} contractions")

    sents = sentences(text)
    lens = [len(s.split()) for s in sents]
    if lens:
        if not any(l <= 4 for l in lens):
            rep.warn("no sentence under 5 words. Even rhythm reads as corporate; add a fragment.")
        rep.note(f"{len(lens)} sentences, {min(lens)}/{sorted(lens)[len(lens)//2]}/{max(lens)} words min/median/max")

    low = text.lower()
    hits = [p for p in CORPORATE if p in low]
    if hits:
        rep.warn("corporate phrasing: " + ", ".join(f'"{h}"' for h in hits))

    has_cmd = any(CMD_START.match(l) for l in text.split("\n"))
    if not has_cmd:
        rep.warn("no runnable command found. Confirm the post has a payload (SKILL.md section 0).")

    tags = re.findall(r"(?<!\w)#\w+", text)
    if len(tags) > 5:
        rep.warn(f"{len(tags)} hashtags. Keep it to 5 or fewer.")

    # The highest-value check: a model must never invent the author's history.
    claims = [s for s in sents if FIRST_PERSON.search(s)]
    if claims:
        rep.warn(
            f"{len(claims)} first-person claim(s) need the author's confirmation "
            "(never invent experience, SKILL.md section 3):"
        )
        for c in claims:
            rep.warn(f"    - {c[:110]}")


def main():
    ap = argparse.ArgumentParser(description="Mechanical lint for a LinkedIn post draft.")
    ap.add_argument("draft", help="plain-text draft, exactly as it will be pasted")
    ap.add_argument("--image", action="store_true", help="a photo or graphic is attached")
    ap.add_argument("--strict", action="store_true", help="warnings exit non-zero too")
    args = ap.parse_args()

    try:
        with open(args.draft, encoding="utf-8") as fh:
            text = fh.read().rstrip("\n")
    except OSError as exc:
        print(f"FAIL  cannot read {args.draft}: {exc}")
        return 1

    if not text.strip():
        print("FAIL  draft is empty")
        return 1

    rep = Report()
    check(text, args.image, rep)
    rep.render()
    if rep.fails:
        return 1
    return 1 if (args.strict and rep.warns) else 0


if __name__ == "__main__":
    sys.exit(main())
