// Re-apply bold lead-ins on reconstructed (plain-text) bullets, from the source.
// Usage: BLOG_DIR=<dir> node bold-leads.mjs <slug:id:pub|draft> [...]
// "pub" republishes the story afterwards ("Save and publish"); anything else
// leaves the edit as a saved draft.
import puppeteer from "puppeteer-core";
import { readFileSync } from "node:fs";
import { blogDir, blogFile } from "./rig-paths.mjs";
import { cdpUrl } from "./config.mjs";

blogDir(); // refuse to start without BLOG_DIR, before touching the browser
const normText = (s) => s.replace(/[‘’]/g, "'").replace(/[“”]/g, '"').replace(/\s+/g, " ").trim();

const browser = await puppeteer.connect({
  browserURL: cdpUrl(),
  defaultViewport: null,
  protocolTimeout: 120000,
});
const pages = (await browser.pages()).filter((p) => !p.url().startsWith("devtools://"));
const page = pages[pages.length - 1];
page.on("dialog", (d) => d.accept().catch(() => {}));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

for (const arg of process.argv.slice(2)) {
  const [slug, id, published] = arg.split(":");
  const out = { slug, bolded: 0, skipped: 0, failed: [] };
  try {
    // Bullet lines whose MDX has a bold lead phrase.
    const mdx = readFileSync(blogFile(slug), "utf8");
    const targets = [];
    for (const line of mdx.split("\n")) {
      const m = line.trim().match(/^[-*]\s+\*\*([^*]+)\*\*(.*)$/);
      if (m) {
        const lead = normText(m[1]);
        const rest = normText(m[2].replace(/\[([^\]]+)\]\([^)]*\)/g, "$1")).slice(0, 25);
        targets.push({ lead, itemStart: normText(lead + (m[2].startsWith(":") ? ":" : "") ).slice(0, 30), rest });
      }
    }
    if (!targets.length) { console.log(JSON.stringify({ slug, note: "no bold-lead bullets" })); continue; }

    await page.goto(`https://medium.com/p/${id}/edit`, { waitUntil: "domcontentloaded", timeout: 60000 });
    await page.waitForSelector(".graf--leading", { timeout: 30000 });
    await sleep(2500);
    await page.click('button.button--close[data-action="toggle-drawer"]').catch(() => {});
    for (let i = 0; i < 15; i++) {
      const done = await page.evaluate(() => {
        const g = document.querySelectorAll(".graf");
        g[g.length - 1]?.scrollIntoView({ block: "end" });
        return /Originally published at/.test(document.body.innerText);
      });
      await sleep(500);
      if (done) break;
    }
    await page.evaluate(() => window.scrollTo(0, 0));
    await sleep(400);
    // arm once
    const arm = await page.evaluate(() => {
      const t = document.querySelector(".graf--leading");
      t.scrollIntoView({ block: "center" });
      const r = t.getBoundingClientRect();
      return { x: r.x + 50, y: r.y + r.height / 2 };
    });
    await page.mouse.click(arm.x, arm.y);
    await sleep(300);

    for (const tgt of targets) {
      const state = await page.evaluate(
        (lead) => {
          const norm = (x) => x.replace(/[‘’]/g, "'").replace(/[“”]/g, '"').replace(/\s+/g, " ").trim();
          const li = [...document.querySelectorAll("li.graf, .graf--li, li")].find((e) => norm(e.textContent || "").startsWith(lead));
          if (!li) return "li-not-found";
          if (li.querySelector("strong, b")) return "already-bold";
          li.scrollIntoView({ block: "center" });
          // select the lead phrase (it is the first text of the li)
          const walker = document.createTreeWalker(li, NodeFilter.SHOW_TEXT);
          const node = walker.nextNode();
          if (!node) return "no-text";
          const r = document.createRange();
          r.setStart(node, 0);
          r.setEnd(node, Math.min(lead.length, node.textContent.length));
          const s = window.getSelection();
          s.removeAllRanges();
          s.addRange(r);
          return "selected";
        },
        tgt.lead,
      );
      if (state === "already-bold") { out.skipped++; continue; }
      if (state !== "selected") { out.failed.push(tgt.lead.slice(0, 25) + ":" + state); continue; }
      await sleep(250);
      await page.keyboard.down("Meta");
      await page.keyboard.press("b");
      await page.keyboard.up("Meta");
      await sleep(450);
      const isBold = await page.evaluate(
        (lead) => {
          const norm = (x) => x.replace(/[‘’]/g, "'").replace(/[“”]/g, '"').replace(/\s+/g, " ").trim();
          const li = [...document.querySelectorAll("li.graf, .graf--li, li")].find((e) => norm(e.textContent || "").startsWith(lead));
          return !!li?.querySelector("strong, b");
        },
        tgt.lead,
      );
      if (isBold) out.bolded++;
      else out.failed.push(tgt.lead.slice(0, 25) + ":no-strong");
    }

    await sleep(5000);
    if (published === "pub") {
      const repub = await page.evaluateHandle(() =>
        [...document.querySelectorAll("button")].find((b) => b.offsetWidth > 0 && (b.textContent || "").trim() === "Save and publish"),
      );
      if (repub.asElement()) { await repub.asElement().click(); await sleep(6000); out.republished = true; }
    }
    out.ok = out.failed.length === 0;
  } catch (e) {
    out.ok = false;
    out.error = e.message.slice(0, 120);
  }
  console.log(JSON.stringify(out));
  await sleep(1500);
}
await browser.disconnect();
