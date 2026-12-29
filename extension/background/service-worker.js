import { startBackground } from "./core.js";

const PAGE = "background/offscreen.html";
let creating = null;

const isOpen = async () => {
  const contexts = await chrome.runtime.getContexts({
    contextTypes: ["OFFSCREEN_DOCUMENT"], documentUrls: [chrome.runtime.getURL(PAGE)],
  });
  return contexts.length > 0;
};

const open = () => {
  creating ??= (async () => {
    if (await isOpen()) return;
    await chrome.offscreen.createDocument({
      url: PAGE, reasons: ["CLIPBOARD"],
      justification: "Puts the real values back into the clipboard when you copy an answer.",
    });
  })().finally(() => { creating = null; });
  return creating;
};

startBackground({
  async callHost(request) {
    for (let attempt = 0; attempt < 2; attempt++) {
      await open();
      try {
        const answer = await chrome.runtime.sendMessage({ target: "engine-host", ...request });
        if (answer) return answer;
      } catch { /* The document was closed in between. */ }
    }
    return { ok: false, error: "engine" };
  },
});
