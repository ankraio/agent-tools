// Delete Medium drafts by id via the drafts-list row menu.
// Usage: node delete-drafts.mjs <id> [id...]
// This is the recovery path when a draft was imported or edited wrong. Delete
// it here, then import the post again.
import puppeteer from "puppeteer-core";
import { cdpUrl } from "./config.mjs";

const browser = await puppeteer.connect({
  browserURL: cdpUrl(),
  defaultViewport: null,
  protocolTimeout: 90000,
});
const pages = (await browser.pages()).filter((p) => !p.url().startsWith("devtools://"));
const page = pages[pages.length - 1];
page.on("dialog", (d) => d.accept().catch(() => {}));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

for (const id of process.argv.slice(2)) {
  try {
    await page.goto("https://medium.com/me/stories/drafts", { waitUntil: "domcontentloaded", timeout: 60000 });
    await page.waitForSelector('a[href*="/edit"]', { timeout: 30000 });
    await sleep(2500);
    const box = await page.evaluate((did) => {
      const l = document.querySelector(`a[href*="${did}"]`);
      if (!l) return null;
      l.scrollIntoView({ block: "center" });
      let row = l;
      for (let i = 0; i < 10 && row; i++) {
        row = row.parentElement;
        const vis = [...(row?.querySelectorAll("button") || [])].filter((b) => b.offsetWidth > 0);
        if (vis.length) {
          const r = vis[vis.length - 1].getBoundingClientRect();
          return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
        }
      }
      return null;
    }, id);
    if (!box) {
      console.log(JSON.stringify({ id, status: "row-not-found" }));
      continue;
    }
    await page.mouse.click(box.x, box.y);
    await sleep(1200);
    const del = await page.evaluateHandle(() =>
      [...document.querySelectorAll("button, a, [role=menuitem]")].find(
        (e) => e.offsetWidth > 0 && (e.textContent || "").trim() === "Delete story",
      ),
    );
    await del.asElement().click();
    await sleep(1200);
    const confirm = await page.evaluateHandle(() =>
      [...document.querySelectorAll("button")].filter((e) => e.offsetWidth > 0 && (e.textContent || "").trim() === "Delete").pop(),
    );
    await confirm.asElement().click();
    await sleep(3000);
    const gone = await page.evaluate((did) => !document.querySelector(`a[href*="${did}"]`), id);
    console.log(JSON.stringify({ id, status: gone ? "deleted" : "STILL-PRESENT" }));
  } catch (err) {
    console.log(JSON.stringify({ id, status: "error", error: err.message.slice(0, 120) }));
  }
}
await browser.disconnect();
