// Audit every registered Medium story: its leading graf must equal the canonical
// title. Empty titles are retyped, the configured titleSuffix is removed, and the
// body is never touched. Reads every posts-registry entry that has a "title".
// Usage: node audit-titles.mjs [slug...]  (default: every titled entry)
import puppeteer from "puppeteer-core";
import { cdpUrl, posts, titleSuffixRe } from "./config.mjs";

const REGISTRY = posts();
const wanted = process.argv.slice(2).length ? process.argv.slice(2) : Object.keys(REGISTRY);
const DRAFTS = [];
for (const slug of wanted) {
  const entry = REGISTRY[slug];
  if (!entry?.id || !entry?.title) {
    console.log(JSON.stringify({ slug, error: "registry entry needs both id and title" }));
    continue;
  }
  DRAFTS.push([entry.id, entry.title]);
}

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
// Never matches when no suffix is configured.
const SUFFIX_RE = titleSuffixRe() ?? /(?!)/;
const norm = (s) => s.replace(/\u00a0/g, " ").trim(); // Medium stores NBSPs

const browser = await puppeteer.connect({
  browserURL: cdpUrl(),
  defaultViewport: null,
  protocolTimeout: 90000,
});
const pages = (await browser.pages()).filter((p) => !p.url().startsWith("devtools://"));
const page = pages[pages.length - 1];
page.on("dialog", (d) => d.accept().catch(() => {}));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const focusTitleEnd = () =>
  page.evaluate(() => {
    const t = document.querySelector(".graf--leading");
    const editable = t.closest('[contenteditable="true"]') || t;
    editable.focus();
    const r = document.createRange();
    r.selectNodeContents(t);
    r.collapse(false);
    const s = window.getSelection();
    s.removeAllRanges();
    s.addRange(r);
  });

const readTitle = () => page.$eval(".graf--leading", (e) => e.textContent);

let fixed = 0, alreadyOk = 0, failed = [];
for (const [id, expected] of DRAFTS) {
  const url = `https://medium.com/p/${id}/edit`;
  try {
    await page.goto(url, { waitUntil: "domcontentloaded", timeout: 60000 });
    await page.waitForSelector(".graf--leading", { timeout: 30000 });
    await sleep(2000);
    await hydrateFully(page);
    // Arm the editor with a real click on the title before any Selection edit.
    {
      const b = await page.evaluate(() => {
        const t = document.querySelector(".graf--leading");
        t.scrollIntoView({ block: "center" });
        const r = t.getBoundingClientRect();
        return { x: r.x + Math.min(r.width / 2, 200), y: r.y + r.height / 2 };
      });
      await page.mouse.click(b.x, b.y);
      await sleep(300);
    }
    await page.click('button.button--close[data-action="toggle-drawer"]').catch(() => {});
    await sleep(400);

    let title = norm(await readTitle());
    let action = "none";
    if (title === norm(expected)) {
      alreadyOk++;
    } else {
      if (title === "") {
        await focusTitleEnd();
        await page.keyboard.type(expected, { delay: 12 });
        action = "retyped";
      } else if (SUFFIX_RE.test(title)) {
        await focusTitleEnd();
        const suffixLength = title.length - title.replace(SUFFIX_RE, "").length;
        for (let i = 0; i < suffixLength; i++) {
          await page.keyboard.press("Backspace");
          await sleep(60);
        }
        action = "suffix-removed";
      } else {
        action = "unexpected:" + title.slice(0, 60);
      }
      await sleep(2500);
      title = norm(await readTitle());
      if (title === norm(expected)) fixed++;
      else failed.push({ id, action, title: title.slice(0, 80) });
    }
    console.log(JSON.stringify({ id, action, ok: title === norm(expected) }));
  } catch (err) {
    failed.push({ id, error: err.message.slice(0, 120) });
    console.log(JSON.stringify({ id, error: err.message.slice(0, 120) }));
  }
  await sleep(1500);
}
console.log(`SUMMARY ok=${alreadyOk} fixed=${fixed} failed=${failed.length}`);
if (failed.length) console.log("FAILED " + JSON.stringify(failed));
await browser.disconnect();
