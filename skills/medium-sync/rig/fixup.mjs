// Apply fixup-spec.json segments (image / para / code) to Medium stories, then
// republish ("Save and publish") if anything changed.
// Idempotent. Paras and code skip when their probe text is present, and images
// skip when a figure already sits within 2 grafs after the anchor.
// Usage: node fixup.mjs <spec-key> [spec-key...]
// The spec is fixup-spec.json in this directory, or the file named by
// FIXUP_SPEC. fixup-spec.example.json shows every segment type and field.
import puppeteer from "puppeteer-core";
import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { rigPath } from "./rig-paths.mjs";
import { cdpUrl } from "./config.mjs";

const SPEC_FILE = process.env.FIXUP_SPEC ? resolve(process.env.FIXUP_SPEC) : rigPath("fixup-spec.json");
if (!existsSync(SPEC_FILE)) throw new Error(`No fixup spec at ${SPEC_FILE}. Start one from fixup-spec.example.json.`);
const SPEC = JSON.parse(readFileSync(SPEC_FILE, "utf8"));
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
const norm = (s) => s.replace(/[‘’]/g, "'").replace(/[“”]/g, '"').replace(/\s+/g, " ").trim().toLowerCase();

for (const slug of process.argv.slice(2)) {
  const out = { slug, applied: [] };
  if (!SPEC[slug]) {
    console.log(JSON.stringify({ ...out, error: `no "${slug}" in ${SPEC_FILE}` }));
    continue;
  }
  const { id, segments } = SPEC[slug];
  try {
    await page.goto(`https://medium.com/p/${id}/edit`, { waitUntil: "domcontentloaded", timeout: 60000 });
    await page.waitForSelector(".graf--leading", { timeout: 30000 });
    await sleep(2500);
    await page.click('button.button--close[data-action="toggle-drawer"]').catch(() => {});
    for (let i = 0; i < 12; i++) {
      const done = await page.evaluate(() => {
        const g = document.querySelectorAll(".graf");
        g[g.length - 1]?.scrollIntoView({ block: "end" });
        return /Originally published at/.test(document.body.innerText);
      });
      await sleep(500);
      if (done) break;
    }
    await page.evaluate(() => window.scrollTo(0, 0));
    const bodyText = norm(await page.evaluate(() => document.body.innerText));

    let lastIdx = -1;
    let changed = false;
    for (const [si, seg] of segments.entries()) {
      if (seg.probe && bodyText.includes(norm(seg.probe))) {
        out.applied.push({ si, skipped: "probe-present" });
        continue;
      }
      const idx = await page.evaluate(
        (aNorm, from) => {
          const grafs = [...document.querySelectorAll(".graf")];
          for (let i = from + 1; i < grafs.length; i++) {
            const t = (grafs[i].textContent || "").replace(/[‘’]/g, "'").replace(/[“”]/g, '"').replace(/\s+/g, " ").trim().toLowerCase();
            if (t.includes(aNorm)) return i;
          }
          return -1;
        },
        norm(seg.anchor).slice(0, 50),
        lastIdx,
      );
      if (idx === -1) {
        out.applied.push({ si, error: "anchor not found" });
        continue;
      }
      lastIdx = idx;
      // insertion index: optionally walk past existing figures (consecutive images)
      let at = idx;
      if (seg.afterFigures) {
        at = await page.evaluate((i) => {
          const grafs = [...document.querySelectorAll(".graf")];
          let t = i;
          while (grafs[t + 1] && grafs[t + 1].classList.contains("graf--figure")) t++;
          return t;
        }, idx);
      }
      if (seg.type === "image") {
        const nearFig = await page.evaluate(
          (i, skipRun) => {
            const grafs = [...document.querySelectorAll(".graf")];
            if (skipRun) return grafs[i + 1]?.classList.contains("graf--figure") ?? false;
            for (let k = 1; k <= 2; k++) if (grafs[i + k]?.classList.contains("graf--figure")) return true;
            return false;
          },
          at,
          !!seg.afterFigures,
        );
        if (nearFig && !seg.afterFigures && !seg.force) {
          out.applied.push({ si, skipped: "figure-present" });
          continue;
        }
      }
      // caret after graf `at`
      const box = await page.evaluate((i) => {
        const el = [...document.querySelectorAll(".graf")][i];
        el.scrollIntoView({ block: "center" });
        const r = el.getBoundingClientRect();
        return { x: r.x + Math.min(r.width / 2, 200), y: r.y + r.height / 2, tag: el.tagName };
      }, at);
      await page.mouse.click(box.x, box.y);
      await sleep(400);
      if (box.tag === "FIGURE" || box.tag === "PRE" || box.tag === "LI") {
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
        }, at);
        if (!ok) {
          out.applied.push({ si, error: "no split target" });
          continue;
        }
        await sleep(200);
        await page.keyboard.press("Enter");
        await sleep(300);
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
        }, at);
        await sleep(200);
        await page.keyboard.press("Enter");
      }
      await sleep(700);

      if (seg.type === "image") {
        const plus = await page.evaluate(() => {
          const b = document.querySelector('[data-action="inline-menu"]');
          if (!b || b.offsetWidth === 0) return null;
          const r = b.getBoundingClientRect();
          return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
        });
        if (!plus) {
          out.applied.push({ si, error: "no plus menu" });
          continue;
        }
        await page.mouse.click(plus.x, plus.y);
        await sleep(900);
        const imgBtn = await page.evaluate(() => {
          const b = document.querySelector('[data-action="inline-menu-image"]');
          if (!b || b.offsetWidth === 0) return null;
          const r = b.getBoundingClientRect();
          return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
        });
        if (!imgBtn) {
          out.applied.push({ si, error: "no image button" });
          continue;
        }
        const chooserP = page.waitForFileChooser({ timeout: 10000 });
        await page.mouse.click(imgBtn.x, imgBtn.y);
        const chooser = await chooserP;
        await chooser.accept([rigPath(seg.file)]);
        let ok = false;
        for (let i = 0; i < 25; i++) {
          await sleep(1500);
          ok = await page.evaluate((ai) => {
            const grafs = [...document.querySelectorAll(".graf")];
            for (let k = 1; k <= 3; k++) {
              const g = grafs[ai + k];
              const img = g?.querySelector?.("img");
              if (img && /miro|cdn-images/.test(img.src)) return true;
            }
            return false;
          }, at);
          if (ok) break;
        }
        out.applied.push({ si, image: ok });
        changed = changed || ok;
      } else if (seg.type === "code") {
        await page.keyboard.type("```", { delay: 40 });
        await sleep(700);
        const inPre = await page.evaluate(() => !!window.getSelection().anchorNode?.parentElement?.closest("pre"));
        if (!inPre) {
          out.applied.push({ si, error: "code block did not open" });
          continue;
        }
        const lines = seg.code.split("\n");
        for (const [i, line] of lines.entries()) {
          if (i > 0) {
            await page.keyboard.press("Enter");
            await sleep(40);
          }
          await client.send("Input.insertText", { text: line || " " });
          await sleep(40);
        }
        out.applied.push({ si, code: true });
        changed = true;
      } else if (seg.type === "para") {
        await client.send("Input.insertText", { text: seg.text });
        await sleep(300);
        out.applied.push({ si, para: true });
        changed = true;
      }
      await sleep(400);
    }

    await sleep(7000);
    await page.reload({ waitUntil: "domcontentloaded" });
    await page.waitForSelector(".graf--leading", { timeout: 30000 });
    await sleep(3000);
    out.figsAfterReload = await page.$$eval(".graf--figure", (els) => els.length);
    if (changed) {
      const repub = await page.evaluateHandle(() =>
        [...document.querySelectorAll("button")].find((b) => b.offsetWidth > 0 && (b.textContent || "").trim() === "Save and publish"),
      );
      if (repub.asElement()) {
        await repub.asElement().click();
        await sleep(6000);
        out.republished = true;
      }
    }
  } catch (e) {
    out.error = e.message.slice(0, 120);
  }
  console.log(JSON.stringify(out));
  await sleep(1500);
}
await browser.disconnect();
