// Runs in the page's own world, before its scripts. A site's "Copy" button and its reading of the
// clipboard cause no event an extension could see, so these calls are reported to the guard in the
// extension's world.
//
// Nothing secret ever arrives here: the page can read and replace everything in this file. What goes
// out is text the page wrote itself; what comes in is protected text only.
(() => {
  const { dispatchEvent, addEventListener } = EventTarget.prototype;
  const { CustomEvent, Promise, DOMException, ClipboardItem, Blob, String } = globalThis;
  const { parse, stringify } = JSON;
  const { apply } = Reflect;
  const then = Promise.prototype.then;
  const page = document;

  let channel = null;
  let nextRequest = 0;
  const waiting = new Map();

  apply(addEventListener, page, ["safepaste:hello", (event) => {
    if (channel || typeof event.detail !== "string") return;
    channel = event.detail;
    apply(addEventListener, page, [`${channel}:in`, (answer) => {
      const { id, ...result } = parse(answer.detail);
      waiting.get(id)?.(result);
      waiting.delete(id);
    }]);
  }]);
  apply(dispatchEvent, page, [new CustomEvent("safepaste:hook")]);

  const report = (message) =>
    channel && apply(dispatchEvent, page, [new CustomEvent(`${channel}:out`, { detail: stringify(message) })]);

  const replace = (prototype, name, make) => {
    const property = Object.getOwnPropertyDescriptor(prototype ?? {}, name);
    if (typeof property?.value !== "function") return;
    const original = property.value;
    // A method shorthand has the shape of a built-in: no prototype, not a constructor.
    const hook = { [name](...args) { return make.call(this, original, args); } }[name];
    Object.defineProperty(hook, "length", { value: original.length, configurable: true });
    Object.defineProperty(prototype, name, { ...property, value: hook });
  };

  const clipboard = globalThis.Clipboard?.prototype;

  // The page gets the promise of the real call, whatever happens afterwards.
  replace(clipboard, "writeText", function (original, args) {
    const result = apply(original, this, args);
    const text = args[0];
    apply(then, result, [() => report({ type: "written", text: String(text) }), () => {}]);
    return result;
  });

  const typeText = async (items, type) => {
    for (const item of items) {
      if (item.types.includes(type)) return (await item.getType(type)).text();
    }
    return "";
  };

  replace(clipboard, "write", function (original, args) {
    const items = args[0] ? [...args[0]] : [];
    const result = apply(original, this, [items]);
    apply(then, result, [async () => {
      try {
        const [text, html] = [await typeText(items, "text/plain"), await typeText(items, "text/html")];
        if (text || html) report({ type: "written", text, html });
      } catch { /* The page's own write went through; the placeholders stay in the clipboard. */ }
    }, () => {}]);
    return result;
  });

  const protectedText = () => new Promise((resolve) => {
    if (!channel) return resolve({ original: true });
    const id = ++nextRequest;
    waiting.set(id, resolve);
    report({ type: "read", id });
  });
  const refused = () => new DOMException("Read permission denied.", "NotAllowedError");

  replace(clipboard, "readText", async function (original, args) {
    const answer = await protectedText();
    if (answer.original) return apply(original, this, args);
    if (typeof answer.text !== "string") throw refused();
    return answer.text;
  });

  replace(clipboard, "read", async function (original, args) {
    const answer = await protectedText();
    if (answer.original || answer.text === "") return apply(original, this, args);
    if (typeof answer.text !== "string") throw refused();
    return [new ClipboardItem({ "text/plain": new Blob([answer.text], { type: "text/plain" }) })];
  });

  // Most sites open the file dialog with an input that is in no document. Its events reach nobody
  // else, so it is put into the document until a file is chosen.
  const attach = function (original, args) {
    if (this.type === "file" && !this.isConnected && page.documentElement) {
      const hidden = page.createElement("div");
      hidden.style.display = "none";
      hidden.append(this);
      page.documentElement.append(hidden);
      const remove = () => setTimeout(() => {
        if (this.parentNode === hidden) hidden.remove();
      }, 60000);
      this.addEventListener("change", remove, { once: true });
      this.addEventListener("cancel", remove, { once: true });
    }
    return apply(original, this, args);
  };
  replace(HTMLElement.prototype, "click", attach);
  replace(HTMLInputElement.prototype, "showPicker", attach);
})();
