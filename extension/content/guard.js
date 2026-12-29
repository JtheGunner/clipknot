// The guard in a chat page, in the extension's own world. It holds whatever is about to go into the
// page, has the engine replace the secrets, and hands on the result. When it cannot be sure, it
// hands on nothing and says so.
//
// Real values are never written into the page: what is copied is restored by the background, which
// writes the clipboard itself and reports only how many values it put in.
(() => {
  const { editor, files, notices, message } = safePaste;
  const { own } = editor;

  /** Looks like a placeholder, in any form a model or Markdown makes of it. */
  const PLACEHOLDER = /CK(?:\\{0,4}_|-|%5F)[A-Z]/i;
  const SEND = /send|submit|absenden|senden|abschicken|ask|fragen|enviar|envoyer|invia|verzend|wyślij|送信|发送|發送|전송|отправить/i;
  const TYPING_PAUSE = 250;
  const SLOW = 400;

  // Null until the background answered. Until then everything is held.
  let state = null;
  const isActive = () => state?.active !== false;

  const send = async (request) => {
    try {
      if (!chrome.runtime?.id) return { ok: false, error: "reload" };
      return (await chrome.runtime.sendMessage(request)) ?? { ok: false, error: "engine" };
    } catch {
      return { ok: false, error: chrome.runtime?.id ? "engine" : "reload" };
    }
  };

  const setState = (next) => { if (next?.ok) state = next; };
  const refresh = async () => setState(await send({ op: "hello" }));
  chrome.runtime.onMessage.addListener((request) => {
    if (request.op === "state") refresh();
  });
  refresh();
  // Starts the engine before it is needed.
  addEventListener("focus", (event) => { if (event.target === window) refresh(); }, true);

  // MARK: Notices

  const labels = (found) => Object.entries(found ?? {})
    .map(([label, count]) => (count > 1 ? `${label} × ${count}` : label)).join(", ");
  const total = (found) => Object.values(found ?? {}).reduce((sum, count) => sum + count, 0);
  const counted = (key, count) => message(count === 1 ? `${key}One` : `${key}Many`, count);

  const refusal = (reply, retry, onClose) => {
    const reasons = { blocked: "whyBlocked", reload: "whyReload", large: "whyLarge" };
    notices.show({
      id: "stop", tone: "stop", title: message("nothingInserted"),
      text: message(reasons[reply.error] ?? "whyEngine"), onClose,
      actions: retry && reply.error !== "reload" && reply.error !== "large"
        ? [{ label: message("retry"), run: retry, main: true }] : [],
    });
  };

  const tellReplaced = (found) => {
    if (total(found)) {
      notices.show({
        id: "replaced", title: counted("replaced", total(found)), text: labels(found), seconds: 6,
      });
    }
  };

  /** Says that something is still running, if it takes long enough to be noticed. */
  const whileSlow = async (work) => {
    const timer = setTimeout(() => notices.show({ id: "wait", title: message("checking") }), SLOW);
    try {
      return await work;
    } finally {
      clearTimeout(timer);
      notices.close("wait");
    }
  };

  // MARK: Paste and drop

  // One after the other, so that two quick pastes arrive in order.
  let queue = Promise.resolve();
  const enqueue = (work) => { queue = queue.then(work, work); };

  const hold = (event) => {
    event.preventDefault();
    event.stopImmediatePropagation();
  };

  const textOf = (data) => ({ text: data?.getData("text/plain") ?? "", html: data?.getData("text/html") ?? "" });

  // The model is asked once per conversation to leave the placeholders alone. A new conversation
  // gets its own address with the first message.
  let hintedPath = null;
  const isHinted = () => {
    const path = location.pathname;
    const isNamed = (path) => /[0-9a-z_-]{8,}$/i.test(path) && /\d/.test(path);
    if (hintedPath !== null && hintedPath !== path && !isNamed(hintedPath) && isNamed(path)) hintedPath = path;
    return hintedPath === path;
  };

  /** Protects text and hands it to `insert`, or says why not. */
  const protectText = async (content, kind, insert) => {
    const wantsHint = state?.hint === true && !isHinted();
    const reply = await whileSlow(send({ op: "protect", kind, ...content, hint: wantsHint }));
    if (reply.ok && reply.original) {
      accept(content.text);
      insert(content);
      notices.show({ id: "replaced", tone: "ask", title: message("originalInserted"), seconds: 6 });
      return;
    }
    if (!reply.ok || typeof reply.text !== "string") {
      return refusal(reply, () => enqueue(() => protectText(content, kind, insert)));
    }
    notices.close("stop");
    let { text } = reply;
    if (reply.hint) {
      hintedPath = location.pathname;
      text += `\n\n${reply.hint}`;
    }
    // Formatting is only kept if nothing in it had to be replaced.
    insert({ text, html: reply.keepsHTML ? content.html : "" });
    tellReplaced(reply.labels);
  };

  const onPaste = (event) => {
    if (!event.isTrusted || own.has(event) || !isActive() || notices.owns(event)) return;
    const field = editor.of(event);
    if (field && editor.isExempt(field)) return;
    const content = textOf(event.clipboardData);
    const attached = [...(event.clipboardData?.files ?? [])];
    if (!content.text && !content.html && !attached.length) return;
    hold(event);
    const target = event.composedPath()[0];
    const back = editor.bookmark(field);
    enqueue(async () => {
      // Office puts a picture of the text next to the text.
      if (attached.length && !content.text) {
        return attach(attached, (checked) => { back(); editor.paste(target, field, { files: checked }); });
      }
      await protectText(content, "paste", (result) => {
        back();
        editor.paste(target, field, result);
      });
    });
  };

  // Text moved within the page is there already.
  let isInternalDrag = false;
  addEventListener("dragstart", (event) => { isInternalDrag = event.isTrusted; }, true);
  addEventListener("dragend", () => { isInternalDrag = false; }, true);

  const onDrop = (event) => {
    if (!event.isTrusted || own.has(event) || !isActive()) return;
    if (isInternalDrag) { isInternalDrag = false; return; }
    const field = editor.of(event);
    if (field && editor.isExempt(field)) return;
    const content = textOf(event.dataTransfer);
    const dropped = [...(event.dataTransfer?.files ?? [])];
    if (!content.text && !content.html && !dropped.length) return;
    hold(event);
    const target = event.composedPath()[0];
    const position = { clientX: event.clientX, clientY: event.clientY, screenX: event.screenX, screenY: event.screenY };
    enqueue(async () => {
      if (dropped.length) {
        const sent = await attach(dropped, (checked) => editor.drop(target, position, { files: checked }));
        // Takes away the "drop here" of the page.
        if (!sent) target.dispatchEvent(new DragEvent("dragleave", { ...position, bubbles: true, composed: true }));
        return;
      }
      await protectText(content, "drop", (result) => {
        if (editor.drop(target, position, result) || !field) return;
        editor.caretAt(field, position);
        editor.type(field, result.text);
      });
    });
  };

  // Pastes that come without a paste event: some menus, voice and keyboard tools.
  const PASTING = new Set(["insertFromPaste", "insertFromPasteAsQuotation", "insertFromDrop", "insertFromYank"]);
  const onBeforeInput = (event) => {
    if (!event.isTrusted || !PASTING.has(event.inputType) || !isActive()) return;
    if (event.inputType === "insertFromDrop" && isInternalDrag) return;
    const field = editor.of(event);
    if (!field || editor.isExempt(field)) return;
    hold(event);
    const content = textOf(event.dataTransfer);
    content.text ||= event.data ?? "";
    const back = editor.bookmark(field);
    enqueue(async () => {
      if (!content.text) return refusal({ error: "engine" });
      await protectText(content, "paste", (result) => { back(); editor.paste(field, field, result); });
    });
  };

  // MARK: Files

  const canSendOriginal = () => state?.original === "allowed";
  /** Lets a person decide: resolves to one of `choices`, or to null. */
  const ask = (notice, choices) => new Promise((resolve) => notices.show({
    ...notice, tone: "ask", onClose: () => resolve(null),
    actions: choices.map(([label, value, main]) => ({ label, main, run: () => resolve(value) })),
  }));

  /** Checks files and calls `insert` with what may go in. Returns whether anything did. */
  const attach = async (list, insert) => {
    const result = [];
    let unchecked = "";
    for (const file of list) {
      let content;
      try {
        content = await files.read(file);
      } catch {
        // A folder, or a file that is gone.
        content = { kind: "binary" };
      }
      if (content.kind === "image" || content.kind === "binary") {
        unchecked ||= content.kind;
        result.push(file);
        continue;
      }
      let reply;
      let choice;
      do {
        reply = content.kind === "large" ? { ok: false, error: "large" }
          : await whileSlow(send({ op: "protect", kind: "file", text: content.text }));
        choice = null;
        if (reply.ok) break;
        const reasons = { blocked: "whyBlocked", reload: "whyReload", large: "whyLarge" };
        choice = await ask({
          id: "file", title: message("fileHeld", file.name), text: message(reasons[reply.error] ?? "whyEngine"),
        }, [
          ...(reply.error === "large" ? [] : [[message("retry"), "retry", true]]),
          ...(canSendOriginal() ? [[message("attachOriginal"), "original"]] : []),
        ]);
      } while (choice === "retry");
      if (reply.ok && (reply.original || !total(reply.labels))) { result.push(file); continue; }
      if (reply.ok) {
        choice = await ask({
          id: "file", title: message("fileHasSecrets", file.name, total(reply.labels)), text: labels(reply.labels),
        }, [
          [message("attachCopy"), "copy", true],
          ...(canSendOriginal() ? [[message("attachOriginal"), "original"]] : []),
        ]);
      }
      if (choice === "copy") {
        // The placeholders are only kept for what was really handed on.
        const kept = await send({ op: "protect", kind: "file", text: content.text, keep: true });
        if (kept.ok && typeof kept.text === "string") result.push(files.copy(file, kept.text));
        else refusal(kept);
      } else if (choice === "original") {
        send({ op: "sentOriginal" });
        result.push(file);
      }
    }
    if (!result.length) return false;
    insert(result);
    if (unchecked && state?.active) {
      notices.show({
        id: "unchecked", tone: "ask", seconds: 8, title: message("notChecked"),
        text: message(unchecked === "image" ? "imagesNotChecked" : "binaryNotChecked"),
      });
    }
    return true;
  };

  const onFilesChosen = (event) => {
    const input = event.composedPath()[0];
    if (!(input instanceof HTMLInputElement) || input.type !== "file" || !event.isTrusted) return;
    if (own.has(event) || !isActive() || !input.files.length) return;
    event.stopImmediatePropagation();
    // The browser reports the choice twice, as `input` and as `change`.
    if (event.type === "input") return;
    const chosen = [...input.files];
    input.value = "";
    enqueue(() => attach(chosen, (checked) => {
      const data = new DataTransfer();
      for (const file of checked) data.items.add(file);
      input.files = data.files;
      for (const type of ["input", "change"]) {
        const event = new Event(type, { bubbles: true, composed: type === "input" });
        own.add(event);
        input.dispatchEvent(event);
      }
    }));
  };

  // MARK: Typed text and sending

  /** By field, the text that was found clean. */
  const cleanText = new WeakMap();
  /** Text a person decided to send as it is. */
  const accepted = [];
  const accept = (text) => { if (text.trim()) accepted.push(text); };
  const isCleared = (field) => {
    const text = editor.text(field);
    return !text.trim() || text === cleanText.get(field) || accepted.includes(text);
  };
  let lastField = null;
  let timer = 0;

  const check = async (field) => {
    clearTimeout(timer);
    const text = editor.text(field);
    const rest = accepted.reduce((left, part) => left.split(part).join("\n"), text);
    const reply = await send({ op: "check", text: rest });
    if (reply.ok && reply.isClean) cleanText.set(field, text);
    return { text, reply };
  };

  const onInput = (event) => {
    // Only what a person typed: a page could try out values in its own field otherwise.
    if (!event.isTrusted || !isActive()) return;
    const field = editor.of(event);
    if (!field || editor.isExempt(field)) return;
    lastField = field;
    clearTimeout(timer);
    timer = setTimeout(async () => {
      if (isCleared(field)) return notices.close("typed");
      const { text, reply } = await check(field);
      if (editor.text(field) !== text) return;
      // A value that is only known from before is not mentioned until the message is sent, so the
      // page cannot learn it from the notice.
      if (reply.ok && total(reply.labels)) offerReplacement(field, reply);
      else notices.close("typed");
    }, TYPING_PAUSE);
  };

  const offerReplacement = (field, reply) => notices.show({
    id: "typed", tone: "ask", title: message("typedSecret"), text: labels(reply.labels),
    actions: [
      { label: message("replace"), main: true, run: () => enqueue(() => replaceTyped(field)) },
      ...(canSendOriginal() ? [{
        label: message("sendAnyway"),
        run: () => {
          accept(editor.text(field));
          send({ op: "sentOriginal" });
          field.focus();
        },
      }] : []),
    ],
  });

  const replaceTyped = async (field) => {
    const reply = await whileSlow(send({ op: "protect", kind: "typed", text: editor.text(field) }));
    if (!reply.ok) return refusal(reply, () => enqueue(() => replaceTyped(field)));
    await editor.replace(field, reply.edits, reply.text);
    const { reply: after } = await check(field);
    if (after.ok && after.isClean) return tellReplaced(reply.labels);
    notices.show({ id: "typed", tone: "stop", title: message("notReplaced"), text: message("removeByHand") });
  };

  /** Holds a message that is not known to be clean, and sends it once it is. */
  const holdSending = (event, field, sendAgain) => {
    hold(event);
    enqueue(async () => {
      const { reply } = await whileSlow(check(field));
      if (reply.ok && reply.isClean) return sendAgain();
      if (reply.ok) return offerReplacement(field, { labels: total(reply.labels) ? reply.labels : reply.known });
      notices.show({
        id: "typed", tone: "stop", title: message("nothingSent"),
        text: message(reply.error === "reload" ? "whyReload" : "whyEngine"),
        actions: reply.error === "reload" ? [] : [
          { label: message("retry"), main: true, run: () => enqueue(async () => {
            const again = await check(field);
            if (again.reply.ok && !again.reply.isClean) offerReplacement(field, again.reply);
          }) },
        ],
      });
    });
  };

  const onKeyDown = (event) => {
    if (event.key !== "Enter" || !event.isTrusted || event.shiftKey || event.isComposing || !isActive()) return;
    const field = editor.of(event);
    if (!field || notices.owns(event) || editor.isExempt(field) || isCleared(field)) return;
    const target = event.composedPath()[0];
    const { code, ctrlKey, metaKey, altKey } = event;
    holdSending(event, field, () => {
      const again = new KeyboardEvent("keydown", {
        key: "Enter", code, keyCode: 13, which: 13, ctrlKey, metaKey, altKey,
        bubbles: true, cancelable: true, composed: true,
      });
      own.add(again);
      target.dispatchEvent(again);
      if (again.defaultPrevented) return;
      // What the key does where the page does nothing.
      if (field instanceof HTMLInputElement) field.form?.requestSubmit();
      else if (field instanceof HTMLTextAreaElement) editor.type(field, "\n");
      else document.execCommand("insertParagraph");
    });
  };

  const fieldFor = () => {
    const field = editor.active() ?? lastField;
    return field?.isConnected && !editor.isExempt(field) ? field : null;
  };

  /** The button that sends `field`, if the event is on one. */
  const sendButton = (event, field) => {
    const button = event.composedPath().find((node) =>
      node instanceof HTMLElement && node.matches("button, [role=button], input[type=submit], input[type=image]"));
    if (!button) return null;
    if (button.form && button.form === (field.form ?? field.closest("form"))
      && ["submit", "image"].includes(button.type)) return button;
    const name = [button.ariaLabel, button.title, button.id, button.dataset.testid, button.name,
      button.textContent.length < 40 ? button.textContent : ""].join(" ");
    if (SEND.test(name)) return button;
    // An icon without a name next to the field: better held than missed.
    if (name.trim()) return null;
    let box = field;
    for (let level = 0; level < 5 && box; level++) box = box.parentElement;
    return box?.contains(button) ? button : null;
  };

  const onPress = (event) => {
    if (!event.isTrusted || !isActive() || notices.owns(event)) return;
    const field = fieldFor();
    if (!field || isCleared(field)) return;
    const button = sendButton(event, field);
    if (!button) return;
    if (event.type === "click") return holdSending(event, field, () => button.click());
    // Some pages send as soon as the button goes down. The click that follows is held above.
    event.stopImmediatePropagation();
    if (event.type === "pointerdown") check(field);
  };

  const onSubmit = (event) => {
    if (!event.isTrusted || own.has(event) || !isActive()) return;
    const field = fieldFor();
    if (!field || (field.form ?? field.closest("form")) !== event.target || isCleared(field)) return;
    const { target, submitter } = event;
    holdSending(event, field, () => target.requestSubmit(submitter));
  };

  // MARK: Copy

  /** Has the background put the real values into the clipboard. */
  const restore = async (content, { asked = false, checksLinks = true } = {}) => {
    if (!PLACEHOLDER.test(content.text) && !PLACEHOLDER.test(content.html ?? "")) return;
    // Only after something a person did. Whether they have moved on since does not matter.
    if (!navigator.userActivation?.isActive) return;
    if (!asked && await pageMayRead()) {
      notices.show({
        id: "restored", tone: "ask", title: message("pageReadsClipboard"), text: message("pageReadsClipboardWhy"),
        actions: [{ label: message("copyReal"), run: () => restore(content, { asked: true, checksLinks }) }],
      });
      return;
    }
    const reply = await send({ op: "restore", checksLinks, ...content });
    if (!reply.ok) {
      if (reply.error !== "nothing") {
        notices.show({ id: "restored", tone: "stop", title: message("notRestored"), text: message("placeholdersCopied") });
      }
      return;
    }
    const { restored, withheld, unresolved } = reply;
    if (!restored && !withheld && !unresolved) return;
    const text = [
      labels(reply.labels),
      withheld ? counted("withheld", withheld) : "",
      unresolved ? counted("unresolved", unresolved) : "",
    ].filter(Boolean).join(" · ");
    notices.show({
      id: "restored", tone: withheld || unresolved ? "ask" : "done", seconds: withheld ? undefined : 7,
      title: restored ? counted("restored", restored) : message("placeholdersCopied"), text,
      actions: withheld && canSendOriginal()
        ? [{ label: message("fillLinks"), run: () => restore(content, { asked: true, checksLinks: false }) }] : [],
    });
  };

  /** A page that was once allowed to read the clipboard could read the real values from it. */
  const pageMayRead = async () => {
    try {
      return (await navigator.permissions.query({ name: "clipboard-read" })).state === "granted";
    } catch {
      // Firefox knows no such permission: it asks each time.
      return false;
    }
  };

  const selected = () => {
    const field = editor.active();
    if (field && "selectionStart" in field && field.selectionStart !== field.selectionEnd) {
      return { text: field.value.slice(field.selectionStart, field.selectionEnd), html: "" };
    }
    const selection = getSelection();
    if (!selection.rangeCount || selection.isCollapsed) return { text: "", html: "" };
    const box = document.implementation.createHTMLDocument("").createElement("div");
    box.append(selection.getRangeAt(0).cloneContents());
    return { text: selection.toString(), html: box.innerHTML };
  };

  let copied = null;
  const onCopyStart = (event) => {
    if (!event.isTrusted || !isActive() || !document.hasFocus()) return;
    copied = selected();
    // Once the event is over, the clipboard holds what the page or the browser put there.
    setTimeout(() => {
      const content = copied;
      copied = null;
      if (content) restore(content);
    });
  };
  const onCopyEnd = (event) => {
    if (!copied || !event.defaultPrevented) return;
    // The page wrote something of its own.
    const content = textOf(event.clipboardData);
    if (content.text || content.html) copied = content;
  };

  // MARK: The page's clipboard calls

  const channel = `safepaste:${crypto.randomUUID()}`;
  const answerHook = (id, answer) =>
    document.dispatchEvent(new CustomEvent(`${channel}:in`, { detail: JSON.stringify({ id, ...answer }) }));

  // A page could copy a guess and see whether it comes back as a known secret. One reading for each
  // thing a person does makes that useless.
  let gesture = 0;
  let readGesture = -1;
  for (const type of ["pointerdown", "keydown"]) {
    addEventListener(type, (event) => { if (event.isTrusted) gesture++; }, true);
  }

  const readForPage = async (id) => {
    if (!isActive()) return answerHook(id, { original: true });
    if (!navigator.userActivation?.isActive || readGesture === gesture) return answerHook(id, {});
    readGesture = gesture;
    let text;
    try {
      text = await navigator.clipboard.readText();
    } catch {
      return answerHook(id, {});
    }
    if (!text) return answerHook(id, { text: "" });
    const reply = await whileSlow(send({ op: "protect", kind: "read", text }));
    if (!reply.ok) {
      refusal(reply);
      return answerHook(id, {});
    }
    tellReplaced(reply.labels);
    answerHook(id, { text: reply.text });
  };

  document.addEventListener(`${channel}:out`, (event) => {
    let report;
    try { report = JSON.parse(event.detail); } catch { return; }
    if (report?.type === "read" && Number.isInteger(report.id)) readForPage(report.id);
    if (report?.type === "written" && isActive() && document.hasFocus()) {
      restore({ text: String(report.text ?? ""), html: String(report.html ?? "") });
    }
  });
  const greet = () => document.dispatchEvent(new CustomEvent("safepaste:hello", { detail: channel }));
  document.addEventListener("safepaste:hook", greet, { once: true });
  greet();

  // MARK: Listening

  addEventListener("paste", onPaste, true);
  addEventListener("drop", onDrop, true);
  addEventListener("beforeinput", onBeforeInput, true);
  addEventListener("input", onFilesChosen, true);
  addEventListener("change", onFilesChosen, true);
  addEventListener("input", onInput, true);
  addEventListener("keydown", onKeyDown, true);
  for (const type of ["pointerdown", "mousedown", "touchstart", "pointerup", "mouseup", "touchend", "click"]) {
    addEventListener(type, onPress, { capture: true, passive: type !== "click" });
  }
  addEventListener("submit", onSubmit, true);
  for (const type of ["copy", "cut"]) {
    addEventListener(type, onCopyStart, true);
    addEventListener(type, onCopyEnd);
  }
})();
