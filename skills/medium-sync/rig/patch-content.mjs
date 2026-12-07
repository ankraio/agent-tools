// Repair import-dropped content in Medium copies of blog posts.
// Computes missing lines against the post's source, groups them into segments
// (tables -> aligned code blocks, bullets -> lists, headings, paras), applies
// them in one editor session, fixes a Cloudflare-obfuscated "[email protected]"
// contact line when contactEmail is configured, then republishes if the story
// is already public (it has a "url" in the posts registry).
// Usage: BLOG_DIR=<dir> node patch-content.mjs <slug> [slug...]
import puppeteer from "puppeteer-core";
import { readFileSync } from "node:fs";
import { blogDir, blogFile } from "./rig-paths.mjs";
import { cdpUrl, config, posts } from "./config.mjs";

blogDir(); // refuse to start without BLOG_DIR, before touching the browser
const POSTS = posts();
const CONTACT_EMAIL = config().contactEmail;
// Lines the site template renders itself (footers, newsletter blurbs). They are
// never restored, even when the import dropped them.
const SKIP_LINES = config().skipLines.map((src) => new RegExp(src));

const normText = (s) => s.replace(/[‘’]/g, "'").replace(/[“”]/g, '"').replace(/\s+/g, " ");
const stripMd = (s) =>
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

function renderTable(rows) {
  const cells = rows
    .filter((r) => !/^\|[\s:|-]+\|$/.test(r.trim()))
    .map((r) => r.trim().replace(/^\||\|$/g, "").split("|").map((c) => stripMd(c)));
  const widths = [];
  for (const row of cells) row.forEach((c, i) => (widths[i] = Math.max(widths[i] ?? 0, c.length)));
  const fmt = (row) => row.map((c, i) => c.padEnd(widths[i])).join("  |  ").trimEnd();
  const lines = cells.map(fmt);
  lines.splice(1, 0, widths.map((w) => "-".repeat(w)).join("--|--"));
  return lines.join("\n");
}

// Build repair segments for a slug given the medium text.
function buildSegments(slug, medium) {
  const mdx = readFileSync(blogFile(slug), "utf8").replace(/^---\n[\s\S]*?\n---\n/, "");
  const lines = mdx.split("\n");
  const med = normText(medium).replace(/\s*\|\s*/g, " ").replace(/\s+/g, " ");
  const present = (line) => {
    const probe = stripMd(line).replace(/\s*\|\s*/g, " ").replace(/\s+/g, " ").trim().slice(0, 45);
    return probe.length < 8 ? true : med.includes(probe);
  };

  const segments = [];
  let lastPresent = null;
  let inFence = false;
  for (let i = 0; i < lines.length; i++) {
    const raw = lines[i];
    if (/^```/.test(raw)) { inFence = !inFence; continue; }
    if (inFence) continue;
    const t = raw.trim();
    if (!t || /^!\[/.test(t) || /^import /.test(t) || /^<[A-Za-z/]/.test(t) || /^---+$/.test(t)) continue;

    if (/^\|/.test(t)) {
      // collect the whole table
      const rows = [];
      let j = i;
      while (j < lines.length && /^\|/.test(lines[j].trim())) { rows.push(lines[j]); j++; }
      const missing = rows.some((r) => !/^\|[\s:|-]+\|$/.test(r.trim()) && !present(r));
      if (missing && lastPresent) segments.push({ type: "code", anchor: lastPresent, code: renderTable(rows) });
      else if (!missing) lastPresent = stripMd(rows[rows.length - 1]) || lastPresent;
      i = j - 1;
      continue;
    }

    if (present(t)) { lastPresent = stripMd(t); continue; }
    if (!lastPresent) continue;

    const seg = segments[segments.length - 1];
    const cont = seg && seg.anchor === lastPresent;
    if (/^>\s/.test(t)) {
      // quoted sample output -> code block
      if (cont && seg.type === "code" && seg.fromQuote) seg.code += "\n" + stripMd(t);
      else segments.push({ type: "code", anchor: lastPresent, code: stripMd(t), fromQuote: true });
    } else if (/^[-*]\s/.test(t)) {
      if (cont && seg.type === "bullets") seg.items.push(stripMd(t));
      else segments.push({ type: "bullets", anchor: lastPresent, items: [stripMd(t)] });
    } else if (/^#+\s/.test(t)) {
      segments.push({ type: "heading", anchor: lastPresent, text: stripMd(t), small: /^###/.test(t) });
      lastPresent = stripMd(t); // following content anchors under the new heading
    } else if (/^\d+\.\s/.test(t)) {
      if (cont && seg.type === "bullets") seg.items.push(stripMd(t));
      else segments.push({ type: "bullets", anchor: lastPresent, items: [stripMd(t)] });
    } else {
      if (SKIP_LINES.some((re) => re.test(t))) continue; // template boilerplate, never restored
      segments.push({ type: "para", anchor: lastPresent, text: stripMd(t) });
      lastPresent = stripMd(t);
    }
  }
  return segments;
}

const browser = await puppeteer.connect({
  browserURL: cdpUrl(),
  defaultViewport: null,
  protocolTimeout: 180000,
});
const pages = (await browser.pages()).filter((p) => !p.url().startsWith("devtools://"));
const page = pages[pages.length - 1];
page.on("dialog", (d) => d.accept().catch(() => {}));
const client = await page.createCDPSession();
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function hydrate() {
  let ok = false, stable = 0, prev = -1;
  for (let i = 0; i < 40; i++) {
    const st = await page.evaluate(() => {
      const g = document.querySelectorAll(".graf");
      g[g.length - 1]?.scrollIntoView({ block: "end" });
      return {
        g: g.length,
        trailer: /Originally published at/.test(document.body.innerText),
        atBottom: window.scrollY + window.innerHeight >= document.body.scrollHeight - 300,
      };
    });
    await sleep(600);
    if (st.trailer) { ok = true; break; }
    stable = st.g === prev && st.atBottom ? stable + 1 : 0;
    prev = st.g;
    if (stable >= 4) { ok = true; break; }
  }
  if (!ok) throw new Error("hydration failed");
  await page.evaluate(() => window.scrollTo(0, 0));
  await sleep(500);
}

const findGraf = (anchor, fromIdx) =>
  page.evaluate(
    (aNorm, from) => {
      const grafs = [...document.querySelectorAll(".graf")];
      for (let i = from + 1; i < grafs.length; i++) {
        const t = (grafs[i].textContent || "").replace(/[‘’]/g, "'").replace(/[“”]/g, '"').replace(/\s+/g, " ").trim().toLowerCase();
        if (t.includes(aNorm)) return i;
      }
      return -1;
    },
    normText(anchor).toLowerCase().slice(0, 45),
    fromIdx,
  );

async function caretAfterGraf(idx) {
  const box = await page.evaluate((i) => {
    const el = [...document.querySelectorAll(".graf")][i];
    el.scrollIntoView({ block: "center" });
    const r = el.getBoundingClientRect();
    return { x: r.x + Math.min(r.width / 2, 200), y: r.y + r.height / 2, tag: el.tagName };
  }, idx);
  await page.mouse.click(box.x, box.y);
  await sleep(300);
  if (box.tag === "PRE" || box.tag === "LI" || box.tag === "FIGURE") {
    // split the next non-figure graf at its start instead
    const ok = await page.evaluate((i) => {
      const grafs = [...document.querySelectorAll(".graf")];
      let t = i + 1;
      while (grafs[t] && /FIGURE/.test(grafs[t].tagName)) t++;
      if (!grafs[t]) return false;
      const r = document.createRange();
      r.selectNodeContents(grafs[t]);
      r.collapse(true);
      const s = window.getSelection();
      s.removeAllRanges();
      s.addRange(r);
      return true;
    }, idx);
    if (!ok) throw new Error("no split target");
    await sleep(200);
    await page.keyboard.press("Enter");
    await sleep(200);
    await page.keyboard.press("ArrowUp");
  } else {
    await page.evaluate((i) => {
      const el = [...document.querySelectorAll(".graf")][i];
      const r = document.createRange();
      r.selectNodeContents(el);
      r.collapse(false);
      const s = window.getSelection();
      s.removeAllRanges();
      s.addRange(r);
    }, idx);
    await sleep(200);
    await page.keyboard.press("Enter");
  }
  await sleep(300);
}

const selectionGraf = () =>
  page.evaluate(() => {
    const n = window.getSelection().anchorNode;
    const el = (n?.nodeType === 1 ? n : n?.parentElement)?.closest(".graf");
    return el ? { tag: el.tagName, empty: !(el.textContent || "").trim() } : null;
  });

for (const slug of process.argv.slice(2)) {
  const post = POSTS[slug];
  const out = { slug };
  try {
    if (!post) throw new Error("not in the posts registry");
    // 1. fetch current medium text (server truth)
    await page.goto(`https://medium.com/p/${post.id}`, { waitUntil: "domcontentloaded", timeout: 60000 });
    await sleep(3000);
    const medium = await page.evaluate(() => document.body.innerText);
    const segments = buildSegments(slug, medium);
    const needsEmailFix = medium.includes("[email protected]");
    out.segments = segments.map((s) => s.type + ":" + (s.anchor || "").slice(0, 25));
    if (!segments.length && !needsEmailFix) {
      out.status = "clean";
      console.log(JSON.stringify(out));
      continue;
    }

    // 2. open editor
    await page.goto(`https://medium.com/p/${post.id}/edit`, { waitUntil: "domcontentloaded", timeout: 60000 });
    await page.waitForSelector(".graf--leading", { timeout: 30000 });
    await sleep(2500);
    await page.click('button.button--close[data-action="toggle-drawer"]').catch(() => {});
    await hydrate();

    // 3. apply segments forward-only
    let lastIdx = -1;
    for (const seg of segments) {
      const idx = await findGraf(seg.anchor, lastIdx);
      if (idx === -1) throw new Error(`anchor not found: ${seg.anchor.slice(0, 40)}`);
      lastIdx = idx;
      if (seg.type === "code") {
        const already = await page.evaluate(
          (i, first) => {
            const next = [...document.querySelectorAll(".graf")][i + 1];
            return next && next.tagName === "PRE" &&
              (next.textContent || "").replace(/\s*\|\s*/g, " ").replace(/\s+/g, " ").includes(first);
          },
          idx,
          seg.code.split("\n")[0].replace(/\s*\|\s*/g, " ").replace(/\s+/g, " ").trim().slice(0, 40),
        );
        if (already) continue;
      }
      await caretAfterGraf(idx);

      if (seg.type === "code") {
        await page.keyboard.type("```", { delay: 40 });
        await sleep(700);
        const inPre = await page.evaluate(() => !!window.getSelection().anchorNode?.parentElement?.closest("pre"));
        if (!inPre) throw new Error("code block did not open");
        const lines = seg.code.split("\n");
        for (const [i, line] of lines.entries()) {
          if (i > 0) { await page.keyboard.press("Enter"); await sleep(40); }
          await client.send("Input.insertText", { text: line || " " });
          await sleep(40);
        }
      } else if (seg.type === "bullets") {
        for (const [i, item] of seg.items.entries()) {
          if (i === 0) {
            await page.keyboard.type("* ", { delay: 60 });
            await sleep(400);
            const st = await selectionGraf();
            if (!st || st.tag !== "LI") await client.send("Input.insertText", { text: "• " });
          }
          await client.send("Input.insertText", { text: item });
          await sleep(200);
          if (i < seg.items.length - 1) {
            await page.keyboard.press("Enter");
            await sleep(200);
            const st = await selectionGraf();
            if (st && st.tag !== "LI") await client.send("Input.insertText", { text: "• " });
          }
        }
        await page.keyboard.press("Enter");
        await sleep(200);
        let st = await selectionGraf();
        if (st && st.tag === "LI" && st.empty) { await page.keyboard.press("Enter"); await sleep(200); }
        st = await selectionGraf();
        if (st && st.empty && st.tag !== "LI") { await page.keyboard.press("Backspace"); await sleep(200); }
      } else if (seg.type === "heading") {
        await client.send("Input.insertText", { text: seg.text });
        await sleep(300);
        await page.evaluate(() => {
          const n = window.getSelection().anchorNode;
          const el = (n?.nodeType === 1 ? n : n?.parentElement)?.closest(".graf");
          const r = document.createRange();
          r.selectNodeContents(el);
          const s = window.getSelection();
          s.removeAllRanges();
          s.addRange(r);
        });
        await sleep(200);
        await page.keyboard.down("Meta");
        await page.keyboard.down("Alt");
        await page.keyboard.press(seg.small ? "2" : "1");
        await page.keyboard.up("Alt");
        await page.keyboard.up("Meta");
        await sleep(400);
        await page.keyboard.press("ArrowRight");
        await sleep(200);
      } else if (seg.type === "para") {
        await client.send("Input.insertText", { text: seg.text });
        await sleep(300);
      }
      await sleep(300);
    }

    // 4. contact-email fix: replace the obfuscated text in place
    if (needsEmailFix && !CONTACT_EMAIL) {
      out.emailFix = "contactEmail not configured";
    } else if (needsEmailFix) {
      const fixed = await page.evaluate(() => {
        const g = [...document.querySelectorAll(".graf")].find((e) => (e.textContent || "").includes("[email protected]"));
        if (!g) return "graf-not-found";
        g.scrollIntoView({ block: "center" });
        const walker = document.createTreeWalker(g, NodeFilter.SHOW_TEXT);
        let node;
        while ((node = walker.nextNode())) {
          const i = node.textContent.indexOf("[email protected]");
          if (i >= 0) {
            const r = document.createRange();
            r.setStart(node, i);
            r.setEnd(node, i + "[email protected]".length);
            const s = window.getSelection();
            s.removeAllRanges();
            s.addRange(r);
            return "selected";
          }
        }
        return "text-node-not-found";
      });
      if (fixed === "selected") {
        await sleep(300);
        await client.send("Input.insertText", { text: CONTACT_EMAIL });
        await sleep(500);
        out.emailFix = true;
      } else {
        out.emailFix = fixed;
      }
    }

    await sleep(6000); // autosave

    // 5. republish if public
    if (post.url) {
      const repub = await page.evaluateHandle(() =>
        [...document.querySelectorAll("button")].find((b) => b.offsetWidth > 0 && (b.textContent || "").trim() === "Save and publish"),
      );
      if (!repub.asElement()) throw new Error("no Save and publish");
      await repub.asElement().click();
      await sleep(6000);
    }

    // 6. verify server truth
    await page.goto(`https://medium.com/p/${post.id}`, { waitUntil: "domcontentloaded", timeout: 60000 });
    await sleep(3000);
    const after = normText(await page.evaluate(() => document.body.innerText));
    const stillMissing = buildSegments(slug, after).length;
    out.emailGone = !after.includes("[email protected]");
    out.stillMissing = stillMissing;
    out.ok = stillMissing === 0 && out.emailGone;
  } catch (e) {
    out.ok = false;
    out.error = e.message.slice(0, 150);
  }
  console.log(JSON.stringify(out));
  await sleep(1500);
}
await browser.disconnect();
