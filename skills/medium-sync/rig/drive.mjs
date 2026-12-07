// Minimal CDP driver: runs an async JS snippet with {browser, page, pages} in scope.
// Usage: node drive.mjs '<js body>'   (`page` is the most recently active non-devtools page)
import puppeteer from "puppeteer-core";
import { cdpUrl } from "./config.mjs";

const browser = await puppeteer.connect({
  browserURL: cdpUrl(),
  defaultViewport: null,
  protocolTimeout: 60000,
});

const pages = (await browser.pages()).filter((p) => !p.url().startsWith("devtools://"));
const page = pages[pages.length - 1];
page.on("dialog", (d) => d.accept().catch(() => {}));

const code = process.argv[2] ?? "return page.url()";
const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
const fn = new AsyncFunction("browser", "page", "pages", code);

try {
  const result = await fn(browser, page, pages);
  if (result !== undefined) {
    console.log(typeof result === "string" ? result : JSON.stringify(result, null, 2));
  }
} finally {
  await browser.disconnect();
}
