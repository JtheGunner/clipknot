// Reading and writing the text fields of a chat: `textarea`, `input` and `contenteditable`, also as
// ProseMirror, Lexical, Slate or Quill use it.
globalThis.safePaste ??= {};

safePaste.editor = (() => {
  const TEXT_INPUTS = new Set(["text", "search", "url", ""]);
  const LOGIN = /(?:^|\s)(?:username|current-password|new-password|one-time-code|cc-[a-z-]+)(?:\s|$)/;
  /** Events this extension made, which it must not intercept again. */
  const own = new WeakSet();

  const isField = (node) => node instanceof HTMLTextAreaElement || node instanceof HTMLInputElement;

  /** The text field an event is about, or null. For rich text the outermost editable element. */
  const of = (event) => {
    let found = null;
    for (const node of event.composedPath()) {
      if (node instanceof HTMLTextAreaElement) return node;
      if (node instanceof HTMLInputElement) return node;
      if (node instanceof HTMLElement && node.isContentEditable) found = node;
      else if (found) break;
    }
    return found;
  };

  /** The text field in use, also inside an open shadow root. */
  const active = () => {
    let node = document.activeElement;
    while (node?.shadowRoot?.activeElement) node = node.shadowRoot.activeElement;
    if (isField(node)) return node;
    if (!node?.isContentEditable) return null;
    while (node.parentElement?.isContentEditable) node = node.parentElement;
    return node;
  };

  /** A login form is no chat: what goes in there has to be the real value. */
  const isExempt = (field) =>
    field instanceof HTMLInputElement
    && (!TEXT_INPUTS.has(field.type) || LOGIN.test(field.autocomplete ?? ""));

  const text = (field) => isField(field) ? field.value : field.innerText;

  /** Remembers where the caret is and returns a function that brings it back if it was lost. */
  const bookmark = (field) => {
    if (!field) return () => {};
    if (isField(field)) {
      const { value, selectionStart, selectionEnd } = field;
      return () => {
        if (document.activeElement !== field) field.focus({ preventScroll: true });
        if (field.value === value) field.setSelectionRange(selectionStart, selectionEnd);
      };
    }
    const selection = field.getRootNode().getSelection?.() ?? getSelection();
    const range = selection.rangeCount ? selection.getRangeAt(0).cloneRange() : null;
    return () => {
      const now = getSelection();
      if (now.rangeCount && field.contains(now.anchorNode)) return;
      field.focus({ preventScroll: true });
      if (range && field.contains(range.startContainer)) {
        now.removeAllRanges();
        now.addRange(range);
      }
    };
  };

  /** Writes at the caret. `insertText` goes through the browser's own editing, so undo works and
   * frameworks see the input. */
  const type = (field, value) => {
    if (document.execCommand("insertText", false, value)) return true;
    if (!isField(field)) return false;
    field.setRangeText(value, field.selectionStart, field.selectionEnd, "end");
    field.dispatchEvent(new InputEvent("input", { bubbles: true, composed: true, inputType: "insertText", data: value }));
    return true;
  };

  /**
   * Does what the held paste would have done, with other content: first the page's own paste code
   * gets it, and if that does not take it, the browser inserts the text.
   */
  const paste = (target, field, { text: value, html, files = [] }) => {
    const data = new DataTransfer();
    if (value) data.setData("text/plain", value);
    if (html) data.setData("text/html", html);
    for (const file of files) data.items.add(file);
    const event = new ClipboardEvent("paste", {
      clipboardData: data, bubbles: true, cancelable: true, composed: true,
    });
    own.add(event);
    target.dispatchEvent(event);
    if (event.defaultPrevented || !value || !field) return true;
    return type(field, value);
  };

  const drop = (target, position, { text: value, html, files = [] }) => {
    const data = new DataTransfer();
    if (value) data.setData("text/plain", value);
    if (html) data.setData("text/html", html);
    for (const file of files) data.items.add(file);
    const event = new DragEvent("drop", {
      ...position, dataTransfer: data, bubbles: true, cancelable: true, composed: true,
    });
    own.add(event);
    target.dispatchEvent(event);
    return event.defaultPrevented;
  };

  /** Puts the caret where something was dropped. */
  const caretAt = (field, { clientX, clientY }) => {
    field.focus({ preventScroll: true });
    if (isField(field)) return;
    const point = document.caretPositionFromPoint?.(clientX, clientY);
    const range = document.createRange();
    if (point && field.contains(point.offsetNode)) {
      range.setStart(point.offsetNode, point.offset);
    } else {
      range.selectNodeContents(field);
      range.collapse(false);
    }
    const selection = getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
  };

  const frame = () => new Promise((resolve) => {
    // A tab in the background draws no frames.
    const timer = setTimeout(resolve, 60);
    requestAnimationFrame(() => setTimeout(() => { clearTimeout(timer); resolve(); }));
  });

  const selectAll = (field) => {
    field.focus({ preventScroll: true });
    if (isField(field)) return field.select();
    const range = document.createRange();
    range.selectNodeContents(field);
    getSelection().removeAllRanges();
    getSelection().addRange(range);
  };

  /** Selects the first place that holds `value`, also across formatting. */
  const select = (field, value) => {
    const walker = document.createTreeWalker(field, NodeFilter.SHOW_TEXT);
    const nodes = [];
    let all = "";
    while (walker.nextNode()) {
      nodes.push([walker.currentNode, all.length]);
      all += walker.currentNode.data;
    }
    const start = all.indexOf(value);
    if (start < 0) return false;
    const locate = (offset, isEnd) => {
      const [node, from] = nodes.findLast(([, from]) => (isEnd ? from < offset : from <= offset));
      return [node, offset - from];
    };
    const range = document.createRange();
    range.setStart(...locate(start, false));
    range.setEnd(...locate(start + value.length, true));
    field.focus({ preventScroll: true });
    getSelection().removeAllRanges();
    getSelection().addRange(range);
    return true;
  };

  /**
   * Replaces secrets in text that is already in the field.
   *
   * @param edits `[{value, placeholder}]`
   * @param whole the complete protected text
   */
  const replace = async (field, edits, whole) => {
    if (isField(field)) {
      selectAll(field);
      type(field, whole);
      return;
    }
    for (const { value, placeholder } of [...edits].sort((a, b) => b.value.length - a.value.length)) {
      // Editors take over a new selection a moment later.
      for (let round = 0; round < 100 && select(field, value); round++) {
        await frame();
        type(field, placeholder);
        await frame();
      }
    }
    if (edits.some(({ value }) => text(field).includes(value))) {
      selectAll(field);
      await frame();
      paste(field, field, { text: whole });
      await frame();
    }
  };

  return { own, of, active, isExempt, text, bookmark, type, paste, drop, caretAt, replace };
})();
