---
name: linkedin-post
description: Write, review, and post-mortem {{COMPANY}}'s technical LinkedIn posts. Covers the draft (hook, shape, voice), the mechanical lint (3000 char cap, the fold, block length, em dashes, links in body), the truth pass (never invent the poster's experience; verify dates, CVEs and terminology), publishing mechanics (links in comments, never edit after publish), working the comment thread, and reading the analytics afterwards (out-of-network share is the expansion signal). Use when asked to write, review, improve, shorten, humanise or fact-check a LinkedIn post, to draft a reply to a comment on one, or to explain why a post's reach or impressions were low.
---

# LinkedIn posts for {{COMPANY}}

> **Configure before first use.** Every double-brace name in the table below is
> a fact about your company. Fill them in everywhere they appear, then run
> `grep -nE '\{\{[A-Z][A-Z_]*\**\}\}' SKILL.md` and confirm nothing is left. The
> installer runs the same check. A skill with live placeholders writes posts for
> a company that does not exist.

## Configuration

| Placeholder | What it is | Example |
| --- | --- | --- |
| `{{COMPANY}}` | The company the posts are for, as readers know it | `Acme Cloud` |
| `{{PRODUCT}}` | The product a post may mention once. Often the same as `{{COMPANY}}`. | `Acme Deploy` |
| `{{AUDIENCE}}` | Who reads the posts, as one phrase | `platform engineers, SREs and infra leads who run Kubernetes for other people` |
| `{{POSITIONS}}` | Where your standing technical positions are written down (what you run, what you have stopped recommending) | `docs/engineering-positions.md` |

**The advice is not audience-neutral.** It was written for, and its reach
findings were measured on, the example `{{AUDIENCE}}` above: engineers who run
infrastructure and will correct a wrong term in public. If your readers are
like that, keep everything. If they are not, sections 3, 6, 8 and 9 still hold,
but section 0's archetypes and the linter's "no runnable command" warning assume
readers who run commands. Rewrite the archetype table for your audience rather
than pretending it fits.

If you have no written positions, delete the `POSITIONS` row and the sentence
that names it in section 4. Keep the rule around that sentence.

---

{{COMPANY}} sells to {{AUDIENCE}}. They can smell marketing from the first line
and they will pedantically correct a wrong term in the comments, which hijacks
the thread you were trying to build. So the bar is that **a post has to be
worth their time even if they never click anything.**

Run the pipeline in order. Skipping the truth pass is how a post becomes a
retraction.

```
draft  ->  checks/lint-post.py  ->  truth pass  ->  publish  ->  work the thread  ->  diagnose
```

## 0. Does this post have a payload?

If you cannot name the thing the reader takes away without clicking, stop and
find one. A payload is a command they can run, a number nobody publishes, a
named failure mode, or a call somebody else is too cautious to make.

**Archetypes that work here:**

| Archetype | Payload |
| --- | --- |
| The deprecation everyone is ignoring | the command that tells them if they are affected |
| Incident post-mortem | the generalisable mechanism, not the outage story |
| "Here is how to check" | one copy-pasteable diagnostic plus how to read its output |
| The number nobody publishes | real cost, real egress, real measurements |
| The opinionated call | X is end of life, stop shipping Y, and what to do instead |

**Anti-archetypes:** launch announcements, "excited to share", conference booth
photos, generic thought leadership, anything whose payload is "we exist".

A payload has to come with its reading. A `sort | uniq -c | sort -rn` pipeline
is not a payload on its own. The sentence that tells the reader how to read its
output ("the top few rows are usually most of it") is what makes it one.

## 1. Shape

LinkedIn is scanned, not read. Nearly every readability problem is line count,
not word count, so **cut whole sentences, never trim words inside a paragraph.**
An in-line trim reduces height by zero.

- **3,000 character hard cap.** Newlines count. Aim for 2,000 to 2,600.
- **The fold.** Text-only, roughly the first 140 characters show before "see
  more". **With an image attached the preview truncates far harder, often to a
  single line**, so an image makes itself the scroll-stopper and demotes your
  hook. Decide which one is doing the work.
- **Blocks, not paragraphs.** Longest block under about 45 words. Anything
  bigger is a wall on a phone.
- **A list has to look like a list.** Numbered items need blank lines between
  them or they read as one paragraph.
- **Short standalone lines act as headers.** Someone skimming only those lines
  should still get the shape of the argument.
- **Open with a fact, close with a question.** A question in the hook spends the
  fold on nothing. A question at the end is where comments actually come from.

## 2. Voice

The failure mode is not bad writing. It is *even* writing, with every sentence
the same length, no contractions, and transitions that announce themselves.

- **Contractions.** Zero contractions reads as a press release. Expect 12 or
  more in a full-length post.
- **Vary sentence length hard.** A one-word fragment next to a 30-word sentence
  is what makes a voice audible. Median around 7 words, with real outliers.
- **Delete writerly scaffolding.** "First, the honest part:", "One rule with no
  exceptions.", "In conclusion". These announce the writing instead of doing it.
- **Have an opinion, with a shrug.** "Boring answer:", "if you're already paying
  that tax". Neutral option lists read like vendor documentation.
- **Concrete beats abstract.** "a 2am rollback with half the team on a call"
  lands, and "a rollback" does not.
- **No em dashes.** A house rule this skill ships with, in all three spellings
  (`—`, `–`, ` -- `). The linter fails on them. A double hyphen that starts a
  command-line option (`--all-namespaces`) is not a dash and passes. If your
  style guide allows em dashes, delete the check from `checks/lint-post.py`.

## 3. Truth pass (do not skip)

This is the part that protects the author, and it is the part a model gets
wrong by default.

- **Never invent the poster's personal experience.** Not "I ran this migration",
  not "we saw this in production", not a war story. Draft the technical claim,
  then hand back an explicit list of every first-person sentence for the human
  to confirm, reword or cut. The linter prints this list for you.
  - If the experience is second-hand, "the messiest one I've seen" carries the
    same authority with nothing to walk back.
  - When a colleague publicly upgrades a hedge into a hard claim (a comment
    saying the author wrote it after living through it), that is the moment to
    correct it, not after someone asks a sharp follow-up. In one case a
    humanising line was drafted, flagged for the author and never confirmed,
    and a colleague then turned it into a public claim of first-hand
    experience in the comments.
- **Verify every date, CVE and version.** A wrong "last year" invites a
  correction that takes over the thread. One draft said "last year" for a CVE
  that was eighteen months old. It was caught before publishing, which is the
  only time catching it is cheap.
- **Use terms exactly.** `sort | uniq -c` is a frequency count, not a histogram.
  A histogram bins numeric data. This audience will tell you so, publicly, and
  the rest of the comments will be about that instead of your point.
- **Keep the author's own wording** for anything experiential. Their hedge
  ("I think it was...") is more human than your confident rewrite.

## 4. {{COMPANY}} constraints

- **Do not contradict what {{COMPANY}} actually runs or recommends.** Check
  `{{POSITIONS}}` before recommending infrastructure in public. A post that
  leaves your own choice off a shortlist, or recommends something you have
  publicly moved away from, reads as though someone outside the company wrote
  it.
- **One product mention, concrete, near the CTA.** A plug that is a joke or a
  meme instead of a claim is the weakest sentence in any post. If {{PRODUCT}}
  does something relevant, say what it does.
- **The link goes in the first comment, never the body.** An in-body external
  link cuts reach hard.

## 5. Lint

```sh
python3 checks/lint-post.py draft.txt          # add --image if a photo/graphic is attached
python3 checks/lint-post.py draft.txt --strict # warnings become failures
```

Fails on the cap, em dashes and in-body links. Warns on the fold, block length,
missing contractions, monotone rhythm, corporate phrases and a missing payload,
and prints every first-person claim needing confirmation. It checks the
mechanical half only. Sections 2 to 4 are still a human read.

`reference/worked-example.md` shows the output on an invented draft and what
each warning means.

## 6. Publishing

- **Do not edit after publishing.** LinkedIn re-reviews an edited post and
  distribution usually suffers. Lint before, not after.
- **Post the link comment yourself, immediately, then leave it alone.**
- **Do not orchestrate a burst of early comments from colleagues.** Coordinated
  activity from obviously affiliated accounts is what pod detection looks for.
  Spread genuine engagement across hours.
- **Documents out-reach text.** A carousel of the same content typically travels
  further than a text post. If the post has a list, it wants to be a carousel.
- **Cadence compounds.** A cold account gets a small first batch no matter how
  good the post is.

## 7. Work the thread

Replies are the strongest expansion signal available after publishing, and each
one is a fresh engagement event.

- **Answer fast.** A softball question from a colleague is a gift, and the
  reply is prime real estate.
- **The reply needs the detail only the author has**: how they found it, what
  broke, how long it took. That specificity is the credibility, and it is
  exactly the part you must not invent (section 3).
- **Keep replies to 2 to 5 lines**, same voice rules, and end on a shrug rather
  than a conclusion.

## 8. Diagnose reach afterwards

Three ratios, in order of what they tell you.

| Ratio | Reading |
| --- | --- |
| **out-of-network %** | The expansion signal. Under 20% means LinkedIn tested it and declined to push past your network. 30 to 50% means it is travelling. |
| **impressions / members reached** | Re-serve rate. Well above 1.5 with a small pool means it was shown repeatedly to the same batch instead of a bigger one. |
| **members reached / followers** | 5 to 15% is the normal full-life band. Below that is genuinely suppressed. |

**Before calling a post a failure, get two numbers:** follower count, and hours
since posting. Most posts do a third to half of lifetime reach in the first few
hours, so a 3-hour reading is mid-flight and the raw impression count means
little. The out-of-network share is the part that will not improve.

**One measured reading.** A deep technical post, read at three hours, showed 18%
out-of-network, 1.74 impressions per member reached, and 2.6% of followers
reached. Taken in order, that is tested and not expanded, shown repeatedly to a
small pool, and mid-flight rather than final. It plausibly finished inside the
normal band. Calling it a content failure would have been the mistake.

**A niche topic shrinks the first batch, not just the hit rate.** LinkedIn sizes
the initial serve by predicted relevance, so a deep technical post goes out to
fewer people from the start. That is the cost of being specific enough to be
useful, and it is usually the right trade.

**Impressions are the wrong scoreboard for this content.** The metric is clicks
on whatever the first comment links to, and real comments. A hundred readers
who can act on the post beats three thousand scrolls from people who never
will. Say this out loud when someone reports a low impression count, before
hunting for a fault.

## 9. Established vs folklore

Be honest about which is which when advising.

- **Established:** the in-body link penalty, out-of-network share as the
  expansion signal, dwell time as an input, comments outweighing likes, the
  early engagement window deciding expansion.
- **Plausible, say so:** edit-after-publish damping, pod detection on affiliated
  accounts, optimal posting hours.

Never present folklore as mechanism. This audience knows the difference.
