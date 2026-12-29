// Firefox: background pages have a document of their own, so the engine runs right here.
import { startBackground } from "./core.js";
import { createHost, parseHTML, writeClipboard } from "./engine-host.js";

const callHost = createHost({
  load: () => fetch(chrome.runtime.getURL("engine/safe-paste-engine.wasm")), writeClipboard, parseHTML,
});
startBackground({ callHost });
