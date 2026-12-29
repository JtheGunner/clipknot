// Starts Chromium with the extension and pretends to be the chat sites. Whatever a page sends is
// recorded as its server would get it.
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { buildSync } from "esbuild";

const { chromium } = createRequire(import.meta.url)("playwright");
const here = fileURLToPath(new URL(".", import.meta.url));
const extension = process.env.EXTENSION ?? join(here, "..");

const script = buildSync({
  entryPoints: [join(here, "pages/chat.js")], bundle: true, write: false, format: "iife",
  define: { "process.env.NODE_ENV": '"production"' },
}).outputFiles[0].text;

const CHAT = `<!doctype html><meta charset="utf-8"><title>Chat</title><main id="answers"></main>
<div id="composer"></div><button id="attach">Attach</button><script src="/chat.js"></script>`;
const NOTES = `<!doctype html><meta charset="utf-8"><title>Notes</title><textarea id="field"></textarea><div id="rich" contenteditable></div>`;

export async function launch({ extension: path = extension, pages = {} } = {}) {
  const profile = mkdtempSync(join(tmpdir(), "safe-paste-"));
  const context = await chromium.launchPersistentContext(profile, {
    channel: "chromium", headless: true,
    // Every request is answered below; nothing may reach the real sites.
    proxy: { server: "http://127.0.0.1:9" },
    args: [`--disable-extensions-except=${path}`, `--load-extension=${path}`, `--lang=${process.env.LANGUAGE_TAG ?? "en-US"}`],
  });
  const received = [];
  await context.route(/^https?:/, async (route) => {
    const request = route.request();
    const url = new URL(request.url());
    if (request.method() === "POST") {
      received.push({ host: url.host, path: url.pathname, ...JSON.parse(request.postData() || "{}") });
      return route.fulfill({ status: 204 });
    }
    if (url.pathname === "/chat.js") return route.fulfill({ contentType: "text/javascript", body: script });
    const own = pages[url.host];
    if (own) return route.fulfill({ contentType: "text/html", body: own });
    if (url.pathname !== "/") return route.fulfill({ status: 404 });
    return route.fulfill({ contentType: "text/html", body: url.host === "notes.test" ? NOTES : CHAT });
  });
  // Only the notes may use the clipboard freely; the chats have what a site has by default.
  await context.grantPermissions(["clipboard-read", "clipboard-write"], { origin: "https://notes.test" });
  const worker = context.serviceWorkers()[0] ?? await context.waitForEvent("serviceworker");
  const id = new URL(worker.url()).host;
  const notes = await context.newPage();
  await notes.goto("https://notes.test/");

  const browser = {
    context, received, worker, id, notes,
    async setClipboard(text, html) {
      await notes.bringToFront();
      await notes.evaluate(([text, html]) => html === undefined
        ? navigator.clipboard.writeText(text)
        : navigator.clipboard.write([new ClipboardItem({
          ...(text ? { "text/plain": new Blob([text], { type: "text/plain" }) } : {}),
          "text/html": new Blob([html], { type: "text/html" }),
        })]), [text, html]);
    },
    async clipboard(type = "text/plain") {
      await notes.bringToFront();
      return notes.evaluate(async (type) => {
        try {
          for (const item of await navigator.clipboard.read()) {
            if (item.types.includes(type)) return (await item.getType(type)).text();
          }
        } catch (error) {
          // It changed while it was read; whoever waits for a value asks again.
          if (error.name !== "InvalidStateError") throw error;
        }
        return "";
      }, type);
    },
    async chat(editor = "textarea", site = "https://chatgpt.com/") {
      const page = await context.newPage();
      await page.goto(`${site}?editor=${editor}`);
      await page.waitForSelector("body[data-ready]");
      return page;
    },
    async paste(page) {
      await page.bringToFront();
      await page.locator("#field").click();
      await page.keyboard.press("Control+v");
    },
    async send(page) {
      const before = received.length;
      await page.locator("#send").click();
      return browser.next(before);
    },
    async next(before) {
      for (let wait = 0; wait < 100 && received.length <= before; wait++) await pause(50);
      return received[before];
    },
    async popup(page) {
      // Opened as a tab, the popup sees itself as the active tab; the page is told apart by its host.
      const popup = await context.newPage();
      await popup.goto(`chrome-extension://${id}/popup/popup.html`);
      await popup.waitForSelector("body[data-ready]");
      if (page) await page.bringToFront();
      return popup;
    },
    async close() {
      await context.close();
      rmSync(profile, { recursive: true, force: true });
    },
  };
  return browser;
}

export const pause = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));

/** Waits until `probe` returns something true. */
export async function until(probe, what = "condition") {
  for (let wait = 0; wait < 120; wait++) {
    const result = await probe();
    if (result) return result;
    await pause(50);
  }
  throw new Error(`Timed out: ${what}`);
}

export const readEngine = () => readFileSync(join(extension, "engine/safe-paste-engine.wasm"));
