// Full content audit: diff each post's source prose against its Medium copy.
// Usage: BLOG_DIR=<dir> node audit-content.mjs [slug...]  (default: every post in the registry)
// Reads the published story when the registry entry has a "url", otherwise the
// draft preview at /p/<id>.
import puppeteer from "puppeteer-core";
import { readFileSync } from "node:fs";
import { blogDir, blogFile } from "./rig-paths.mjs";
import { cdpUrl, posts } from "./config.mjs";

blogDir(); // refuse to start without BLOG_DIR, before touching the browser
const POSTS = posts();

const browser = await puppeteer.connect({
  browserURL: cdpUrl(),
  defaultViewport: null,
  protocolTimeout: 90000,
});
const pages = (await browser.pages()).filter((p) => !p.url().startsWith("devtools://"));
const page = pages[pages.length - 1];
page.on("dialog", (d) => d.accept().catch(() => {}));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const normText = (s) => s.replace(/[‘’]/g, "'").replace(/[“”]/g, '"').replace(/\s+/g, " ");
const strip = (s) =>
  normText(s)
    .replace(/^#+\s*/, "")
    .replace(/^>\s*/, "")
    .replace(/^\d+\.\s+/, "")
    .replace(/^[-*]\s+/, "")
    .replace(/\*\*\*?/g, "")
    .replace(/\*/g, "")
    .replace(/`/g, "")
    .replace(/\[([^\]]+)\]\([^)]*\)/g, "$1")
    .trim();

const slugs = process.argv.slice(2).length ? process.argv.slice(2) : Object.keys(POSTS);
for (const slug of slugs) {
  const post = POSTS[slug];
  try {
    if (!post) throw new Error("not in the posts registry");
    const target = post.url ?? `https://medium.com/p/${post.id}`;
    await page.goto(target, { waitUntil: "domcontentloaded", timeout: 60000 });
    await sleep(3000);
    const medium = normText(await page.evaluate(() => document.body.innerText));

    const mdx = readFileSync(blogFile(slug), "utf8").replace(/^---\n[\s\S]*?\n---\n/, "");
    let inFence = false;
    const missing = { bullet: [], numbered: [], heading: [], table: 0, para: [], other: [] };
    for (const line of mdx.split("\n")) {
      if (/^```/.test(line)) { inFence = !inFence; continue; }
      if (inFence) continue;
      const t = line.trim();
      if (!t || /^!\[/.test(t) || /^import /.test(t) || /^<[A-Za-z/]/.test(t) || /^---+$/.test(t)) continue;
      const probe = strip(t).slice(0, 45);
      if (probe.length < 8) continue;
      if (medium.includes(probe)) continue;
      if (/^\|/.test(t)) { missing.table++; continue; }
      if (/^[-*]\s/.test(t)) missing.bullet.push(probe.slice(0, 60));
      else if (/^\d+\.\s/.test(t)) missing.numbered.push(probe.slice(0, 60));
      else if (/^#+\s/.test(t)) missing.heading.push(probe.slice(0, 60));
      else if (/^>/.test(t)) missing.other.push("[quote] " + probe.slice(0, 50));
      else missing.para.push(probe.slice(0, 60));
    }
    const total = missing.bullet.length + missing.numbered.length + missing.heading.length + missing.para.length + missing.other.length;
    console.log(JSON.stringify({ slug, total, tableRows: missing.table, ...(total || missing.table ? { missing } : {}) }));
  } catch (e) {
    console.log(JSON.stringify({ slug, error: e.message.slice(0, 80) }));
  }
  await sleep(800);
}
await browser.disconnect();
