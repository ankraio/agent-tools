// Extract code blocks and their anchor paragraphs from a post's source.
// Usage: BLOG_DIR=<dir> node parse-post.mjs <slug>   (writes specs/<slug>.json)
import { readFileSync, mkdirSync, writeFileSync } from "node:fs";
import { blogFile, rigPath } from "./rig-paths.mjs";

const slug = process.argv[2];
if (!slug) throw new Error("usage: node parse-post.mjs <slug>");
const raw = readFileSync(blogFile(slug), "utf8");

// Drop frontmatter
const body = raw.replace(/^---\n[\s\S]*?\n---\n/, "");
const lines = body.split("\n");

const stripMd = (s) =>
  s
    .replace(/^#+\s*/, "")
    .replace(/^>\s*/, "")
    .replace(/^\d+\.\s+/, "")
    .replace(/^[-*]\s+/, "")
    .replace(/\*\*([^*]+)\*\*/g, "$1")
    .replace(/\*([^*]+)\*/g, "$1")
    .replace(/`([^`]+)`/g, "$1")
    .replace(/\[([^\]]+)\]\([^)]*\)/g, "$1")
    .replace(/\s+/g, " ")
    .trim();

const isAnchorable = (s) => {
  const t = s.trim();
  if (!t) return false;
  if (/^!\[/.test(t)) return false; // image
  if (/^<[A-Za-z]/.test(t)) return false; // JSX component
  if (/^import\s/.test(t)) return false;
  if (/^\|/.test(t)) return false; // table row; the importer mangles tables
  if (/^---/.test(t)) return false;
  return true;
};

const blocks = [];
let inFence = false;
let code = [];
for (let i = 0; i < lines.length; i++) {
  const line = lines[i];
  if (/^```/.test(line)) {
    if (!inFence) {
      inFence = true;
      code = [];
      let a = null;
      let usePrevCode = false;
      for (let j = i - 1; j >= 0; j--) {
        if (/^```/.test(lines[j])) {
          usePrevCode = true; // consecutive fences: anchor on the previous block's code
          break;
        }
        if (isAnchorable(lines[j])) {
          a = stripMd(lines[j]);
          break;
        }
      }
      if (usePrevCode) {
        const prev = blocks[blocks.length - 1];
        a = prev?.code?.split("\n").filter((l) => l.trim()).pop() ?? null;
      }
      blocks.push({ anchor: a, code: null });
    } else {
      inFence = false;
      blocks[blocks.length - 1].code = code.join("\n");
    }
    continue;
  }
  if (inFence) code.push(line);
}

const bad = blocks.filter((b) => !b.anchor || b.code === null);
if (bad.length) {
  console.error(`WARN ${slug}: ${bad.length} block(s) without anchor/code`);
}
mkdirSync(rigPath("specs"), { recursive: true });
writeFileSync(rigPath("specs", `${slug}.json`), JSON.stringify({ slug, blocks }, null, 2));
console.log(`${slug}: ${blocks.length} blocks, anchors: ${blocks.map((b) => (b.anchor || "??").slice(0, 40)).join(" | ")}`);
