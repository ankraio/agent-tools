// Path resolution for the rig. Everything the scripts read or write is either
// an explicit env var or lives next to the scripts, so a checkout works on any
// machine and from any working directory. This module has no side effects on
// import, which is what lets the tests load it.
import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, resolve } from "node:path";

// The directory holding these scripts. og/, imgs/, charts/ and specs/ are its
// children, and none of them are in git (they are downloaded or generated).
export const RIG = dirname(fileURLToPath(import.meta.url));

// resolve() leaves an absolute path alone, so callers may pass either.
export const rigPath = (...parts) => resolve(RIG, ...parts);

// The blog source. There is deliberately no default. A local checkout of the
// blog is routinely behind what is deployed, and a stale copy produces a wrong
// diff that looks exactly like a real one, so the caller has to say which copy
// it means (see SKILL.md, step 1 of the pipeline).
export function blogDir() {
  const dir = process.env.BLOG_DIR;
  if (!dir) {
    throw new Error(
      "BLOG_DIR is not set. Point it at a directory holding one <slug>.mdx (or\n" +
        "<slug>.md) per post, taken from what the blog actually deploys, e.g.\n" +
        "  mkdir -p /tmp/blog-src && <your extract command> > /tmp/blog-src/<slug>.mdx\n" +
        "  BLOG_DIR=/tmp/blog-src node <script>.mjs <slug>",
    );
  }
  return dir;
}

// The source file for one post: <slug>.mdx, or <slug>.md when there is no .mdx.
export function blogFile(slug) {
  const dir = blogDir();
  for (const ext of [".mdx", ".md"]) {
    const file = resolve(dir, `${slug}${ext}`);
    if (existsSync(file)) return file;
  }
  throw new Error(`No ${slug}.mdx or ${slug}.md in BLOG_DIR (${dir}).`);
}
