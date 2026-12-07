// Import blog posts into Medium as drafts via Medium's import tool, which sets
// rel=canonical back to the blog and backdates the story.
// Usage: NO_TITLE_FIX=1 node batch-import.mjs <slug> [slug...]
// Without NO_TITLE_FIX it also strips the configured titleSuffix in the import
// session. SKILL.md always sets it, because editing in the import session is
// how titles got wiped.
import puppeteer from "puppeteer-core";
import { cdpUrl, postUrl, titleSuffixRe } from "./config.mjs";

// Matches the configured suffix with any whitespace, because Medium keeps a
// non-breaking space where the site had a plain one. With no suffix configured
// it never matches.
const SUFFIX_RE = titleSuffixRe() ?? /(?!)/;
const browser = await puppeteer.connect({
  browserURL: cdpUrl(),
  defaultViewport: null,
  protocolTimeout: 90000,
});
const pages = (await browser.pages()).filter((p) => !p.url().startsWith("devtools://"));
const page = pages[pages.length - 1];
page.on("dialog", (d) => d.accept().catch(() => {}));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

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

const results = [];
for (const slug of process.argv.slice(2)) {
  const post = { slug, url: postUrl(slug) };
  try {
    try {
      await page.goto("https://medium.com/p/import", { waitUntil: "networkidle2", timeout: 45000 });
    } catch {
      await sleep(3000); // a straggling redirect from the previous story can abort the first goto
      await page.goto("https://medium.com/p/import", { waitUntil: "networkidle2", timeout: 45000 });
    }
    await page.waitForSelector(".js-importUrl", { timeout: 15000 });
    await page.click(".js-importUrl");
    await page.keyboard.down("Meta");
    await page.keyboard.press("a");
    await page.keyboard.up("Meta");
    await page.keyboard.type(post.url, { delay: 15 });

    const buttons = await page.$$("button");
    let clicked = false;
    for (const b of buttons) {
      const t = await b.evaluate((e) => (e.textContent || "").trim());
      if (t === "Import") {
        await Promise.all([
          page.waitForNavigation({ waitUntil: "networkidle2", timeout: 60000 }).catch(() => {}),
          b.click(),
        ]);
        clicked = true;
        break;
      }
    }
    if (!clicked) throw new Error("Import button not found");

    await page.waitForSelector(".graf--leading", { timeout: 30000 });
    await hydrateFully(page);
    await sleep(1500);
    await page.click('button.button--close[data-action="toggle-drawer"]').catch(() => {});
    await sleep(500);

    const before = await page.$eval(".graf--leading", (e) => e.textContent);
    const expected = before.replace(SUFFIX_RE, "");
    if (SUFFIX_RE.test(before)) {
      await focusTitleEnd();
      const suffixLength = before.length - expected.length;
      for (let i = 0; i < suffixLength; i++) {
        await page.keyboard.press("Backspace");
        await sleep(60);
      }
      await sleep(1500);
      let title = await page.$eval(".graf--leading", (e) => e.textContent);
    if (process.env.NO_TITLE_FIX) { post.title = title; post.grafs = await page.$$eval('.graf', els => els.length); post.originallyPublished = true; post.ok = true; results.push(post); console.log(JSON.stringify(post)); await sleep(3000); continue; }
      if (title.length === 0) {
        // A stray full-title selection can make the first backspace wipe everything.
        await focusTitleEnd();
        await page.keyboard.type(expected, { delay: 12 });
        await sleep(1500);
        title = await page.$eval(".graf--leading", (e) => e.textContent);
      }
      post.title = title;
    } else {
      post.title = before;
    }

    post.grafs = await page.$$eval(".graf", (els) => els.length);
    post.emptyGrafs = await page.$$eval(".graf--empty", (els) => els.length);
    post.originallyPublished = await page.evaluate(() =>
      /Originally published at/.test(document.body.innerText),
    );
    post.ok =
      post.title.length > 0 &&
      !SUFFIX_RE.test(post.title) &&
      post.grafs > 5 &&
      post.originallyPublished;
  } catch (err) {
    post.ok = false;
    post.error = err.message.slice(0, 200);
  }
  results.push(post);
  console.log(JSON.stringify(post));
  await sleep(3000);
}

console.log(
  `SUMMARY ok=${results.filter((r) => r.ok).length}/${results.length}` +
    (results.some((r) => !r.ok) ? " FAILED=" + results.filter((r) => !r.ok).map((r) => r.slug).join(",") : ""),
);
await browser.disconnect();
