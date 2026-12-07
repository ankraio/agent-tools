// Insert code blocks into a Medium draft from a spec written by parse-post.mjs.
// Learned the hard way:
//  - keyboard.type() corrupts complex code (autoformat eats chars and newlines),
//    so use Input.insertText per line
//  - Input.insertText with \n does not survive save, so press a real Enter
//    between lines
//  - element.focus() alone does not arm the editor, so click it with the mouse
//    first
//  - innerText reads right after edits can be stale, so re-verify strictly
//    after a reload
// Usage: node insert-code.mjs https://medium.com/p/<id>/edit specs/<slug>.json
import puppeteer from "puppeteer-core";
import { readFileSync } from "node:fs";
import { cdpUrl } from "./config.mjs";

const [url, specPath] = process.argv.slice(2);
const spec = JSON.parse(readFileSync(specPath, "utf8"));

const browser = await puppeteer.connect({
  browserURL: cdpUrl(),
  defaultViewport: null,
  protocolTimeout: 180000,
});
const pages = (await browser.pages()).filter((p) => !p.url().startsWith("devtools://"));
const page = pages[pages.length - 1];
const client = await page.createCDPSession();
page.on("dialog", (d) => d.accept().catch(() => {}));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const codeLines = (code) => {
  const lines = code.split("\n").map((l) => l.replace(/\s+$/, ""));
  while (lines.length && !lines[lines.length - 1].trim()) lines.pop();
  return lines;
};
const preLines = (innerText) => {
  const t = innerText.replace(/\n?Auto \([^)]*\)\s*$/, "");
  const lines = t.split("\n").map((l) => l.replace(/\s+$/, ""));
  while (lines.length && !lines[lines.length - 1].trim()) lines.pop();
  return lines;
};
const preLinesInPage = preLines;
async function hydrateFully(pg) {
  // Editing an unhydrated doc SAVES the truncation. Scroll until the import
  // trailer renders, or the graf count is stable at the bottom (some imports
  // legitimately lack the trailer).
  let ok = false;
  let stable = 0;
  let prev = -1;
  for (let i = 0; i < 40; i++) {
    const st = await pg.evaluate(() => {
      const grafs = document.querySelectorAll(".graf");
      grafs[grafs.length - 1]?.scrollIntoView({ block: "end" });
      return {
        g: grafs.length,
        trailer: /Originally published at/.test(document.body.innerText),
        atBottom: window.scrollY + window.innerHeight >= document.body.scrollHeight - 300,
      };
    });
    await new Promise((r) => setTimeout(r, 600));
    if (st.trailer) { ok = true; break; }
    stable = st.g === prev && st.atBottom ? stable + 1 : 0;
    prev = st.g;
    if (stable >= 4) { ok = true; break; }
  }
  if (!ok) throw new Error("hydration failed: trailer never rendered");
  await pg.evaluate(() => window.scrollTo(0, 0));
  await new Promise((r) => setTimeout(r, 500));
}
const eq = (a, b) => a.length === b.length && a.every((l, i) => l === b[i]);

await page.goto(url, { waitUntil: "domcontentloaded", timeout: 60000 });
await page.waitForSelector(".graf--leading", { timeout: 30000 });
await hydrateFully(page);
await sleep(1500);
await page.click('button.button--close[data-action="toggle-drawer"]').catch(() => {});
await sleep(400);

const grafsBefore = await page.$$eval('.graf', (els) => els.length);
let lastIdx = -1;
const results = [];
let aborted = false;
for (const [n, block] of spec.blocks.entries()) {
  if (aborted) {
    results.push({ n, status: "not-attempted" });
    continue;
  }
  const out = { n, anchor: (block.anchor || "").slice(0, 40) };
  try {
    const want = codeLines(block.code);
    const anchorNorm = block.anchor.replace(/[\u2018\u2019]/g, "'").replace(/[\u201C\u201D]/g, '"').replace(/\s+/g, " ").trim().slice(0, 60).toLowerCase();

    const found = await page.evaluate(
      (aNorm, fromIdx, firstLine) => {
        const grafs = [...document.querySelectorAll(".graf")];
        for (let i = fromIdx + 1; i < grafs.length; i++) {
          const t = (grafs[i].textContent || "").replace(/[\u2018\u2019]/g, "'").replace(/[\u201C\u201D]/g, '"').replace(/\s+/g, " ").trim().toLowerCase();
          if (t.includes(aNorm)) {
            // advance across a run of list items so we insert after the list
            let idx = i;
            while (grafs[idx].tagName === "LI" && grafs[idx + 1]?.tagName === "LI") idx++;
            const next = grafs[idx + 1];
            const already =
              next &&
              next.tagName === "PRE" &&
              (next.textContent || "").replace(/\s+/g, " ").includes(firstLine.slice(0, 40));
            return { idx, tag: grafs[idx].tagName, already };
          }
        }
        return null;
      },
      anchorNorm,
      lastIdx,
      want[0].replace(/\s+/g, " ").trim(),
    );
    if (!found) throw new Error("anchor not found");
    lastIdx = found.idx;
    if (found.already) {
      out.status = "skipped-present";
      results.push(out);
      continue;
    }

    // Arm the editor with a real click on the anchor graf.
    const box = await page.evaluate((idx) => {
      const el = [...document.querySelectorAll(".graf")][idx];
      el.scrollIntoView({ block: "center" });
      const r = el.getBoundingClientRect();
      return { x: r.x + Math.min(r.width / 2, 200), y: r.y + r.height / 2 };
    }, found.idx);
    await page.mouse.click(box.x, box.y);
    await sleep(400);

    if (found.tag === "P" || /^H\d/.test(found.tag) || found.tag === "BLOCKQUOTE") {
      // caret to end of anchor, Enter opens a fresh paragraph below
      await page.evaluate((idx) => {
        const el = [...document.querySelectorAll(".graf")][idx];
        const r = document.createRange();
        r.selectNodeContents(el);
        r.collapse(false);
        const s = window.getSelection();
        s.removeAllRanges();
        s.addRange(r);
      }, found.idx);
      await sleep(200);
      await page.keyboard.press("Enter");
    } else {
      // PRE/LI/etc: split the next non-figure graf at its start, step up into the gap
      const ok = await page.evaluate((idx) => {
        const grafs = [...document.querySelectorAll(".graf")];
        let t = idx + 1;
        while (grafs[t] && /FIGURE/.test(grafs[t].tagName)) t++;
        if (!grafs[t]) return false;
        const r = document.createRange();
        r.selectNodeContents(grafs[t]);
        r.collapse(true);
        const s = window.getSelection();
        s.removeAllRanges();
        s.addRange(r);
        return true;
      }, found.idx);
      if (!ok) throw new Error("no split target after anchor");
      await sleep(200);
      await page.keyboard.press("Enter");
      await sleep(200);
      await page.keyboard.press("ArrowUp");
    }
    await sleep(400);

    const emptyP = await page.evaluate(() => {
      const g = window.getSelection().anchorNode?.parentElement?.closest(".graf") ??
        window.getSelection().anchorNode;
      const el = g?.closest ? g.closest(".graf") : null;
      return el ? { empty: !(el.textContent || "").trim(), tag: el.tagName } : null;
    });
    if (!emptyP || !emptyP.empty || emptyP.tag === "PRE") {
      throw new Error(`no empty paragraph to convert (${JSON.stringify(emptyP)})`);
    }

    await page.keyboard.type("```", { delay: 40 });
    await sleep(700);
    const freshPre = await page.evaluate(() => {
      const pre = window.getSelection().anchorNode?.parentElement?.closest("pre");
      if (!pre) return null;
      return (pre.innerText || "").replace(/\n?Auto \([^)]*\)\s*$/, "").trim();
    });
    if (freshPre === null) throw new Error("``` did not open a code block");
    if (freshPre !== "") throw new Error("landed in a non-empty code block");

    for (const [i, line] of want.entries()) {
      if (i > 0) {
        await page.keyboard.press("Enter");
        await sleep(40);
      }
      // Medium's save collapses empty lines inside pre; a single space survives.
      await client.send("Input.insertText", { text: line || " " });
      await sleep(40);
    }
    await sleep(800);

    // The editor re-renders pre nodes during long insertions, so a marked node
    // can vanish; verify by content against every pre instead.
    const allPres = await page.$$eval("pre", (els) => els.map((e) => e.innerText));
    const hitLive = allPres.map(preLinesInPage).some((p) => eq(p, want));
    if (!hitLive) {
      const best = allPres.map(preLinesInPage).sort((a, b) =>
        Math.abs(a.length - want.length) - Math.abs(b.length - want.length))[0] ?? [];
      const at = best.findIndex((l, i) => l !== want[i]);
      throw new Error(
        `live mismatch near line ${at}: got=${JSON.stringify(best[at])} want=${JSON.stringify(want[at])} (${best.length}/${want.length} lines)`,
      );
    }
    out.status = "ok";
  } catch (err) {
    out.status = "error";
    out.error = err.message.slice(0, 200);
    aborted = true;
  }
  results.push(out);
  await sleep(400);
}

// Persistence pass: reload and strictly re-verify every block.
// Generous settle first: reloading mid-autosave has truncated a draft before.
await sleep(8000);
await page.goto(url, { waitUntil: "domcontentloaded", timeout: 60000 });
await page.waitForSelector(".graf--leading", { timeout: 30000 });
await hydrateFully(page);
await sleep(1500);
const persisted = await page.$$eval("pre", (els) => els.map((e) => e.innerText));
const grafsAfter = await page.$$eval('.graf', (els) => els.length);
if (grafsAfter < grafsBefore - 3) console.log(`TRUNCATION-WARNING grafs ${grafsBefore} -> ${grafsAfter}`);
const persistedL = persisted.map(preLines);
for (const [n, block] of spec.blocks.entries()) {
  const want = codeLines(block.code);
  const hit = persistedL.some((p) => eq(p, want));
  const r = results[n];
  r.persisted = hit;
  if (r.status === "ok" && !hit) r.status = "LOST-ON-RELOAD";
  if ((r.status === "skipped-present" || r.status === "not-attempted") && hit) r.persisted = true;
}

for (const r of results) console.log(JSON.stringify(r));
const good = results.filter((r) => r.persisted).length;
console.log(`SUMMARY ${spec.slug} persisted=${good}/${spec.blocks.length} pres=${persisted.length}`);
await browser.disconnect();
