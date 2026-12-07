# Contributing

Mostly this file is for us, because most tools here arrive as the de-branded twin
of something already running internally. Outside contributions are welcome on the
same terms.

## Layout

```
skills/<name>/      a Claude Code skill: SKILL.md, README.md, install.sh
hooks/<name>/       a hook plus whatever it needs
scripts/<name>/     a standalone script and its tests
```

One directory per tool, self-contained, with its own README and installer. A tool
that cannot be read and installed on its own does not fit this repo yet.

## Before a tool lands here

The whole value of this repo is that a stranger can use what is in it. Work
through this list, and be strict about it. Something that leaks internal detail
is worse than nothing, because it tells a reader the tool was not really meant
for them.

1. **Replace every internal fact with a `{{PLACEHOLDER}}`**, and list every
   placeholder in a configuration table at the top of the file. Org names, repo
   names, bot logins, comment markers, tracker commands, chat channels, lock
   paths, branch names, internal hostnames.
2. **Delete, do not genericize, what does not travel.** A section that only makes
   sense with our infrastructure should be cut, with a note saying what it did
   and when a reader would want to write their own. A plausible-looking guess at
   what someone else's setup does is the worst outcome, especially in a skill,
   because the agent will act on it.
3. **Strip identifiers from the war stories, keep the stories.** "In one measured
   case the review landed 16 minutes after the failure" carries the lesson.
   Internal PR numbers, issue ids, incident names, dates tied to us, customer
   names and staff names do not, so cut them.
4. **Grep for leaks before you open the PR:**

   ```bash
   LEAKS='your-org|your-product|internal-hostname|#your-chat-channel|tracker-id-prefix-'
   grep -rniE "$LEAKS" --exclude-dir=.git .
   ```

   Put your own org and product names, repo names, internal hostnames, chat
   channels, tracker id prefix and staff names in that pattern, and extend it
   with whatever your tool touched. It should print nothing except this repo's
   own clone URL and the copyright line in `LICENSE`.
5. **Check the placeholders resolve.** Run the tool's own placeholder check if it
   has one, and confirm a fully configured copy installs cleanly. It is easy to
   write a guard that the tool's own documentation trips over forever.
6. **Keep the prose plain.** No em dashes, and no colons welding two sentences
   together. Write the way you would explain it to someone at the next desk.

## Tests

If a tool has tests, they run from the tool's own directory and pass before the
PR opens. If it has none, say in its README how you would know it is working,
because a skill is prose and cannot be unit tested, but it can be walked through
against a real PR.

## Pull requests

Small and self-describing. One tool per PR where you can. Say in the body what
the tool does for you internally, so a reader can judge whether the de-branded
version still makes sense.
