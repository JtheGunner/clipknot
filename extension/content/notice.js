// The small notices in the corner of a chat. They live in a closed shadow root: the page can neither
// read them nor press their buttons.
globalThis.safePaste ??= {};

safePaste.message = (key, ...values) =>
  chrome.i18n.getMessage(key, values.map(String)) || key;

safePaste.notices = (() => {
  const STYLE = `
    :host { all: initial; }
    .stack { position: fixed; inset: auto 16px 16px auto; display: grid; gap: 8px;
      width: min(360px, calc(100vw - 32px)); z-index: 2147483647;
      font: 14px/1.45 system-ui, sans-serif; color-scheme: light dark; }
    .notice { background: light-dark(#fff, #1f2226); color: light-dark(#1b1d20, #f1f3f5);
      border: 1px solid light-dark(#c9ced4, #4a5058); border-inline-start: 4px solid #1e7f4f;
      border-radius: 8px; padding: 10px 12px; box-shadow: 0 4px 18px rgb(0 0 0 / .22); }
    .notice[data-tone=stop] { border-inline-start-color: #c43d2b; }
    .notice[data-tone=ask] { border-inline-start-color: #b87400; }
    .head { display: flex; gap: 8px; align-items: start; }
    strong { flex: 1; font-weight: 600; }
    p { margin: 4px 0 0; overflow-wrap: anywhere; }
    .actions { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 10px; }
    button { font: inherit; color: inherit; cursor: pointer; border-radius: 6px; padding: 4px 10px;
      background: transparent; border: 1px solid light-dark(#8a929b, #7d858f); min-height: 28px; }
    button.main { background: light-dark(#1b1d20, #f1f3f5); color: light-dark(#fff, #1b1d20); }
    button.close { border: 0; padding: 0; width: 28px; margin: -3px -6px 0 0; }
    button:focus-visible { outline: 3px solid #3b82f6; outline-offset: 2px; }
    @media (prefers-reduced-motion: no-preference) {
      .notice { animation: in .16s ease-out; } @keyframes in { from { opacity: 0; translate: 0 6px; } } }`;
  const TRICK_GUARD = 350;
  const MAXIMUM = 3;
  let host = null;
  let stack = null;
  const shown = new Map();

  const open = () => {
    if (!host) {
      host = document.createElement("div");
      const root = host.attachShadow({ mode: "closed" });
      try {
        const sheet = new CSSStyleSheet();
        sheet.replaceSync(STYLE);
        root.adoptedStyleSheets = [sheet];
      } catch {
        const style = document.createElement("style");
        style.textContent = STYLE;
        root.append(style);
      }
      stack = document.createElement("div");
      stack.className = "stack";
      root.append(stack);
      stack.addEventListener("keydown", (event) => {
        if (event.key === "Escape") closeAll();
        // Nothing typed here is for the page.
        event.stopPropagation();
      });
    }
    if (!host.isConnected) (document.body ?? document.documentElement).append(host);
  };

  const close = (id) => {
    const entry = shown.get(id);
    if (!entry) return;
    clearTimeout(entry.timer);
    entry.element.remove();
    shown.delete(id);
    entry.onClose?.();
    if (!shown.size) host?.remove();
  };
  const closeAll = () => [...shown.keys()].forEach(close);

  /**
   * @param id a notice with the same id is replaced
   * @param tone "done", "ask" or "stop"
   * @param actions `[{label, run, main}]`; pressing one closes the notice
   * @param seconds until it closes by itself; without it, it stays
   * @param onClose when it goes away without one of the actions
   */
  const show = ({ id, tone = "done", title, text, actions = [], seconds, onClose }) => {
    const before = shown.get(id);
    if (before) { before.onClose = null; close(id); }
    while (shown.size >= MAXIMUM) close(shown.keys().next().value);
    open();
    const element = document.createElement("div");
    element.className = "notice";
    element.dataset.tone = tone;
    element.setAttribute("role", tone === "done" ? "status" : "alert");

    const head = document.createElement("div");
    head.className = "head";
    const heading = document.createElement("strong");
    heading.textContent = title;
    const dismiss = document.createElement("button");
    dismiss.className = "close";
    dismiss.type = "button";
    dismiss.textContent = "✕";
    dismiss.setAttribute("aria-label", safePaste.message("close"));
    dismiss.addEventListener("click", (event) => event.isTrusted && close(id));
    head.append(heading, dismiss);
    element.append(head);

    if (text) {
      const paragraph = document.createElement("p");
      paragraph.textContent = text;
      element.append(paragraph);
    }
    const shownAt = performance.now();
    if (actions.length) {
      const row = document.createElement("div");
      row.className = "actions";
      for (const { label, run, main } of actions) {
        const button = document.createElement("button");
        button.type = "button";
        button.textContent = label;
        if (main) button.className = "main";
        button.addEventListener("click", (event) => {
          // A notice that appears right under the pointer is not an answer yet.
          if (!event.isTrusted || performance.now() - shownAt < TRICK_GUARD) return;
          const entry = shown.get(id);
          if (entry) entry.onClose = null;
          close(id);
          run();
        });
        row.append(button);
      }
      element.append(row);
    }
    const entry = { element, onClose, timer: seconds && setTimeout(() => close(id), seconds * 1000) };
    // Whoever reads or tabs through it gets the time they need.
    element.addEventListener("pointerenter", () => clearTimeout(entry.timer));
    element.addEventListener("focusin", () => clearTimeout(entry.timer));
    shown.set(id, entry);
    stack.append(element);
  };

  /** Whether an event comes from a notice. */
  const owns = (event) => Boolean(host) && event.composedPath().includes(host);

  return { show, close, owns };
})();
