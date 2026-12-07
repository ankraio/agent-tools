// Publish flow (proven by hand first, then scripted): remove every imported
// preview-card figure, add one fresh card at the bottom (CDN-confirmed), open the
// publish panel, add topics, attach the publication, approve and publish.
// Usage: node publish.mjs <slug:id:Topic1,Topic2,...> [...]
import puppeteer from "puppeteer-core";
import { rigPath } from "./rig-paths.mjs";
import { cdpUrl, config, inPublicationRe, need } from "./config.mjs";

const OG_DIR = process.env.OG_DIR || rigPath("og");
const PUBLICATION = need("publicationName");
const PUBLISHED_RE = inPublicationRe();
const CARD_ASPECT = config().cardAspect;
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

for (const arg of process.argv.slice(2)) {
  const [slug, id, tagsCsv] = arg.split(":");
  if (!slug || !id || !tagsCsv) throw new Error(`expected <slug:id:Topic1,Topic2,...>, got "${arg}"`);
  const tags = tagsCsv.split(",");
  const out = { slug };
  try {
    await page.goto(`https://medium.com/p/${id}/edit`, { waitUntil: "domcontentloaded", timeout: 60000 });
    await page.waitForSelector(".graf--leading", { timeout: 30000 });
    await sleep(2500);
    await page.click('button.button--close[data-action="toggle-drawer"]').catch(() => {});
    for (let i = 0; i < 10; i++) {
      const done = await page.evaluate(() => {
        const g = document.querySelectorAll(".graf");
        g[g.length - 1]?.scrollIntoView({ block: "end" });
        return /Originally published at/.test(document.body.innerText);
      });
      await sleep(500);
      if (done) break;
    }
    if (!(await page.$eval(".graf--leading", (e) => (e.textContent || "").trim()))) throw new Error("EMPTY TITLE, fix it first");

    // remove every card figure (recognised by the card's aspect ratio)
    let removed = 0;
    for (let guard = 0; guard < 8; guard++) {
      const card = await page.evaluate((aspect) => {
        for (const f of document.querySelectorAll(".graf--figure")) {
          const img = f.querySelector("img");
          if (img && img.naturalHeight > 0 && Math.abs(img.naturalWidth / img.naturalHeight - aspect) < 0.04) {
            f.scrollIntoView({ block: "center" });
            const r = img.getBoundingClientRect();
            return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
          }
        }
        return null;
      }, CARD_ASPECT);
      if (!card) break;
      await page.mouse.click(card.x, card.y);
      await sleep(600);
      await page.keyboard.press("Backspace");
      await sleep(1000);
      removed++;
    }
    out.cardsRemoved = removed;
    await sleep(1000);

    // add fresh bottom card after the last NON-EMPTY graf
    const arm = await page.evaluate(() => {
      const grafs = [...document.querySelectorAll(".graf")].filter((g) => (g.textContent || "").trim());
      const last = grafs[grafs.length - 1];
      last.scrollIntoView({ block: "center" });
      const r = last.getBoundingClientRect();
      return { x: r.x + Math.min(r.width - 10, 300), y: r.y + r.height - 8 };
    });
    await page.mouse.click(arm.x, arm.y);
    await sleep(500);
    await page.evaluate(() => {
      const grafs = [...document.querySelectorAll(".graf")].filter((g) => (g.textContent || "").trim());
      const last = grafs[grafs.length - 1];
      const r = document.createRange();
      r.selectNodeContents(last);
      r.collapse(false);
      const s = window.getSelection();
      s.removeAllRanges();
      s.addRange(r);
    });
    await page.keyboard.press("Enter");
    await sleep(900);
    const plus = await page.evaluate(() => {
      const b = document.querySelector('[data-action="inline-menu"]');
      const r = b.getBoundingClientRect();
      return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
    });
    await page.mouse.click(plus.x, plus.y);
    await sleep(900);
    const imgBtn = await page.evaluate(() => {
      const b = document.querySelector('[data-action="inline-menu-image"]');
      const r = b.getBoundingClientRect();
      return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
    });
    const chooserP = page.waitForFileChooser({ timeout: 8000 });
    await page.mouse.click(imgBtn.x, imgBtn.y);
    const chooser = await chooserP;
    await chooser.accept([`${OG_DIR}/${slug}.png`]);
    let src = "";
    for (let i = 0; i < 25; i++) {
      await sleep(1500);
      src = await page.$$eval(".graf--figure img", (els) => els.map((e) => e.src).pop() ?? "");
      if (/miro|cdn-images/.test(src)) break;
    }
    out.cardUploaded = /miro|cdn-images/.test(src);
    if (!out.cardUploaded) throw new Error("card upload never reached CDN");
    await sleep(2000);

    // panel
    const pub = await page.evaluateHandle(() =>
      [...document.querySelectorAll("button")].find((e) => e.offsetWidth > 0 && (e.textContent || "").trim() === "Publish"),
    );
    await pub.asElement().click();
    await sleep(4000);
    const inp = await page.$('input[placeholder="Add a topic..."], input[placeholder="Add more topics..."]');
    if (inp) {
      for (const t of tags) {
        await inp.click();
        await sleep(250);
        await client.send("Input.insertText", { text: t });
        await sleep(600);
        await page.keyboard.press("Enter");
        await sleep(700);
      }
    }
    const submit = await page.evaluateHandle(() =>
      [...document.querySelectorAll("button")].find((e) => e.offsetWidth > 0 && (e.textContent || "").trim() === "Submit"),
    );
    if (submit.asElement()) {
      await submit.asElement().click();
      await sleep(2500);
      const item = await page.evaluateHandle((name) =>
        [...document.querySelectorAll("div, button, li, a")]
          .filter((e) => e.offsetWidth > 0 && (e.textContent || "").trim().startsWith(name) && e.textContent.length < 300)
          .pop(),
      PUBLICATION);
      if (item.asElement()) {
        await item.asElement().click();
        await sleep(2500);
      }
    }
    for (let i = 0; i < 3 && !PUBLISHED_RE.test(page.url()); i++) {
      const approve = await page.evaluateHandle(() =>
        [...document.querySelectorAll("button")].find((b) => b.offsetWidth > 0 && (b.textContent || "").trim() === "Approve and publish"),
      );
      if (!approve.asElement()) break;
      await approve.asElement().click();
      await sleep(7000);
    }
    out.url = page.url().split("?")[0];
    out.alert = await page.evaluate(() => document.querySelector("[role=alert]")?.innerText?.slice(0, 100) ?? null);
    out.ok = PUBLISHED_RE.test(out.url);
  } catch (e) {
    out.ok = false;
    out.error = e.message.slice(0, 120);
  }
  console.log(JSON.stringify(out));
  await sleep(2000);
}
await browser.disconnect();
