// Chrome and Edge: the engine lives in an offscreen document, because a service worker is stopped
// after 30 seconds and has no clipboard.
import { createHost, parseHTML, writeClipboard } from "./engine-host.js";

const handle = createHost({
  load: () => fetch("../engine/safe-paste-engine.wasm"), writeClipboard, parseHTML,
});

chrome.runtime.onMessage.addListener((request, sender, respond) => {
  // Content scripts can send messages here too. Only the service worker is answered.
  if (request.target !== "engine-host" || sender.id !== chrome.runtime.id || sender.tab) return;
  if (sender.url !== chrome.runtime.getURL("background/service-worker.js")) return;
  handle(request).then(respond);
  return true;
});
