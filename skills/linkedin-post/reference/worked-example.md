# Worked example

The draft below is invented for illustration. It is not a published post and
nobody found eleven of anything. The lint output is real, produced by running
`checks/lint-post.py` on exactly this text. It is here to show what the linter
says and what to do about each line.

## The draft

An image is attached, so it is linted with `--image`.

```text
Every CronJob without spec.timeZone runs on the controller manager's clock, and that clock isn't yours.

On most clusters it's UTC. So the "nightly" job at 01:00 is really 01:00 UTC, which is the middle of somebody's working day.

You won't notice until daylight saving shifts it an hour against everything else that runs on local time.

Here's the ten-second check:

kubectl get cronjobs -A -o json | jq -r '.items[] | select(.spec.timeZone == null) | .metadata.namespace + "/" + .metadata.name'

Every line it prints is a schedule someone wrote in their own timezone and the cluster read in its own.

The fix is one field. Set spec.timeZone to an IANA name and the schedule means what it says.

I found eleven of these on one cluster last month.

How many does yours print?
```

## What the linter said

```
$ python3 checks/lint-post.py draft.txt --image
WARN  hook is 103 chars; 100 is the fold with an image attached. The rest is behind 'see more'.
WARN  no sentence under 5 words. Even rhythm reads as corporate; add a fragment.
WARN  1 first-person claim(s) need the author's confirmation (never invent experience, SKILL.md section 3):
WARN      - I found eleven of these on one cluster last month.
note  775 chars (cap 3000)
note  image attached: the image is now the scroll-stopper, not the hook (SKILL.md section 1)
note  9 blocks, longest 23 words
note  6 contractions
note  9 sentences, 5/13/24 words min/median/max

0 fail, 4 warn
```

Exit 0, because nothing failed. Every warning still needs an answer before
posting.

## What each warning means

**The hook and the image are fighting.** At 103 characters the hook would show
in full on a text-only post. With an image attached the preview truncates
harder, so the last words sit behind "see more" and the image has to stop the
scroll on its own. Either drop the image or cut the hook. Here the hook was
cut, and the cut produced a fragment, which fixed the next warning too.

**The rhythm is even.** The shortest sentence is five words. A two-word
fragment next to a long sentence is what makes a voice audible.

**The first-person line is the one that matters.** "I found eleven of these"
is the kind of line a model adds to make a post sound human. It goes back to
the author, who confirms it, rewords it, or cuts it. In this example nobody
had checked eleven of anything, so it was cut. If the author really had, it
would stay, in their own words.

## After the fixes

```text
CronJobs without spec.timeZone run on the cluster's clock. Not yours.

On most clusters it's UTC. So the "nightly" job at 01:00 is really 01:00 UTC, which is the middle of somebody's working day.

You won't notice until daylight saving shifts it an hour against everything else that runs on local time.

Here's the ten-second check:

kubectl get cronjobs -A -o json | jq -r '.items[] | select(.spec.timeZone == null) | .metadata.namespace + "/" + .metadata.name'

Every line it prints is a schedule someone wrote in their own timezone and the cluster read in its own.

The fix is one field. Set spec.timeZone to an IANA name and the schedule means what it says.

How many does yours print?
```

```
$ python3 checks/lint-post.py revised.txt --image --strict
note  689 chars (cap 3000)
note  hook 69 chars (fold ~100)
note  image attached: the image is now the scroll-stopper, not the hook (SKILL.md section 1)
note  8 blocks, longest 23 words
note  5 contractions
note  9 sentences, 2/8/24 words min/median/max
ok    mechanical checks clean

0 fail, 0 warn
```

Clean under `--strict`. That means the post is not mechanically broken, and
nothing more. The truth pass still has to check "on most clusters it's UTC"
against real clusters before this goes out (SKILL.md section 3).
