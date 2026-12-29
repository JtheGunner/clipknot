// The engine and the clipboard, in a document of the extension that no page can reach. It holds the
// vault in memory; whoever calls it stores the copy that comes with each change.
import { createEngine } from "../engine/safe-paste-engine.js";

const MAIN = "main";
/** Texts that are only looked at are read with a copy of the vault, so half-typed values do not
 * become known secrets. */
const LOOK = "look";
const LARGEST_HTML = 2 * 1024 * 1024;

const PLACEHOLDERS = /CK(?:\\{0,4}_|-|%5F)([A-Z][A-Z0-9]{0,31}(?:(?:\\{0,4}_|-|%5F)[A-Z0-9]{1,32}){0,7}?)(?:\\{0,4}_|-|%5F)\d{1,6}(?:\\{0,4}_|-|%5F)[BCDFGHJKLMNPQRSTVWXZ2456789]{5}/gi;

/** How many of each label. */
export const countLabels = (placeholders) => {
  const counts = {};
  for (const placeholder of placeholders) {
    const [, label] = new RegExp(PLACEHOLDERS.source, "i").exec(placeholder) ?? [];
    const name = (label ?? "SECRET").replace(/\\*_|-|%5F/gi, "_").toUpperCase();
    counts[name] = (counts[name] ?? 0) + 1;
  }
  return counts;
};

/** The placeholders of an answer that were not in the text before. */
export const added = (placeholders, text) => {
  const before = new Map();
  for (const placeholder of new Set(placeholders)) {
    before.set(placeholder, text.split(placeholder).length - 1);
  }
  return placeholders.filter((placeholder) => {
    const left = before.get(placeholder);
    before.set(placeholder, left - 1);
    return left <= 0;
  });
};

/** Which value each placeholder took the place of, read off the two texts. */
export const editsOf = (original, result, placeholders, valueOf) => {
  const edits = new Map();
  let from = 0;
  let to = 0;
  for (const placeholder of placeholders) {
    const at = result.indexOf(placeholder, to);
    from += at - to;
    to = at + placeholder.length;
    const value = [placeholder, valueOf(placeholder)].find((text) => original.startsWith(text, from));
    if (value === undefined) return null;
    from += value.length;
    if (value !== placeholder) edits.set(value, placeholder);
  }
  return [...edits].map(([value, placeholder]) => ({ value, placeholder }));
};

/**
 * @param load returns the bytes of the engine or a response with them
 * @param writeClipboard `(text, html) => boolean`
 * @param parseHTML turns HTML into an inert document
 */
export function createHost({ load, writeClipboard, parseHTML }) {
  let starting = null;
  let engine = null;
  let isInitialised = false;
  let effective = null;

  const start = () => {
    starting ??= createEngine(load()).then(
      (created) => { engine = created; },
      (error) => { starting = null; throw error; });
    return starting;
  };

  /** One call; after a crash the engine is awaited and asked once more. */
  const ask = async (request) => {
    const answer = engine.call(request);
    if (answer.ok || !/engine/.test(answer.error ?? "")) return answer;
    if (!await engine.ready) {
      engine = starting = null;
      isInitialised = false;
      return { ok: false, error: "engine" };
    }
    return engine.call(request);
  };

  const failure = (answer) => ({ ok: false, error: /engine/.test(answer.error ?? "") ? "engine" : "blocked" });
  const vault = async () => (await ask({ op: "export", session: MAIN })).vault;

  /** Protects without remembering anything. */
  const look = async (text, isFresh = false) => {
    await ask({ op: "import", session: LOOK, vault: isFresh ? undefined : await vault() });
    const answer = await ask({ op: "protect", session: LOOK, text });
    await ask({ op: "forget", session: LOOK });
    return answer;
  };

  const isCleanHTML = async (html) => {
    if (html.length > LARGEST_HTML) return false;
    // The source may split or escape what the eye sees as one word, and the other way round.
    for (const text of [html, parseHTML(html).documentElement.textContent]) {
      const answer = await look(text);
      if (!answer.ok || answer.blocked || answer.text !== text) return false;
    }
    return true;
  };

  /** Fills in the text of an HTML document, never an address or another attribute. */
  const restoreHTML = async (html, checksLinks) => {
    const document = parseHTML(html);
    const walker = document.createTreeWalker(document.body, 4 /* text */);
    let restored = 0;
    while (walker.nextNode()) {
      const answer = await ask({ op: "restore", session: MAIN, text: walker.currentNode.data, checksLinks });
      if (!answer.ok || answer.withheld?.length) return null;
      if (answer.restored) walker.currentNode.data = answer.text;
      restored += answer.restored;
    }
    return { html: document.body.innerHTML, restored };
  };

  const operations = {
    /** @param policy the text of the policy file, @param settings the user's choices */
    async init({ vault: stored, policy, settings }) {
      if (stored) {
        const answer = await ask({ op: "import", session: MAIN, vault: stored });
        // An unreadable vault is given up, not the protection.
        if (!answer.ok) await ask({ op: "forget", session: MAIN });
      }
      return operations.configure({ policy, settings });
    },

    async configure({ policy, settings }) {
      const answer = await ask({ op: "configure", policy, settings });
      // Not `ok` with these fields: the policy is broken and the strictest one holds.
      if (!answer.effective) return failure(answer);
      effective = {
        ...answer.effective,
        problems: [answer.error, ...(answer.warnings ?? [])].filter(Boolean),
      };
      isInitialised = true;
      return { ok: true, effective };
    },

    /** What holds for one address. */
    async classify({ url }) {
      const answer = await ask({ op: "classify", target: { app: "chrome", url } });
      if (!answer.ok || !answer.paste) return failure(answer);
      return { ok: true, effective, active: effective.enabled && answer.paste === "protect" };
    },

    async protect({ text, html, kind, keep, hint }) {
      const isTrial = kind === "file" && !keep;
      const answer = isTrial ? await look(text) : await ask({ op: "protect", session: MAIN, text, hint });
      if (!answer.ok || answer.blocked || typeof answer.text !== "string") return failure(answer);
      const labels = countLabels(added(answer.placeholders ?? [], text));
      const changed = answer.text !== text;
      const result = { ok: true, text: answer.text, labels };
      if (isTrial) return result;
      // A sentence that asks the model to leave the placeholders as they are.
      if (hint && typeof answer.hint === "string" && changed) result.hint = answer.hint;
      if (html) result.keepsHTML = !changed && await isCleanHTML(html);
      // Without plain text there is nothing to fall back to: the text of the page part is used.
      if (html && !text && !result.keepsHTML) {
        return operations.protect({ text: parseHTML(html).body.textContent, kind, hint });
      }
      if (kind === "typed") {
        const values = new Map();
        for (const placeholder of new Set(answer.placeholders)) {
          values.set(placeholder,
            (await ask({ op: "restore", session: MAIN, text: placeholder, checksLinks: false })).text);
        }
        result.edits = editsOf(text, answer.text, answer.placeholders, (name) => values.get(name)) ?? [];
      }
      if (answer.placeholders?.length) result.vault = await vault();
      return result;
    },

    async check({ text }) {
      const known = await look(text);
      if (!known.ok || known.blocked) return failure(known);
      if (known.text === text) return { ok: true, isClean: true, labels: {}, known: {} };
      const fresh = await look(text, true);
      return {
        ok: true, isClean: false,
        labels: fresh.ok && !fresh.blocked ? countLabels(added(fresh.placeholders, text)) : {},
        known: countLabels(added(known.placeholders, text)),
      };
    },

    async restore({ text, html, checksLinks = true }) {
      const answer = await ask({ op: "restore", session: MAIN, text, checksLinks });
      if (!answer.ok || typeof answer.text !== "string") return failure(answer);
      const { restored = 0, withheld = [], unresolved = [] } = answer;
      const counts = { restored, withheld: withheld.length, unresolved: unresolved.length };
      if (!restored) return { ok: true, ...counts, labels: {} };
      // The two flavours have to agree; otherwise plain text alone goes out.
      const rich = html && !withheld.length ? await restoreHTML(html, checksLinks) : null;
      const isWritten = await writeClipboard(answer.text, rich?.restored === restored ? rich.html : "");
      if (!isWritten) return { ok: false, error: "clipboard" };
      const left = [...withheld, ...unresolved];
      const filled = (text.match(PLACEHOLDERS) ?? []).filter((found) => {
        const at = left.indexOf(found);
        if (at >= 0) left.splice(at, 1);
        return at < 0;
      });
      return { ok: true, ...counts, labels: countLabels(filled) };
    },

    async forget() {
      const answer = await ask({ op: "forget", session: MAIN });
      return { ok: answer.ok };
    },

    async audit({ event, previous }) {
      const answer = await ask({ op: "audit", event, previous });
      return answer.ok ? { ok: true, line: answer.line ?? null } : failure(answer);
    },
  };

  // One request at a time: a check that lends itself the vault must not meet another one.
  let queue = Promise.resolve();
  return (request) => {
    const work = async () => {
      try {
        await start();
        if (!["init", "configure"].includes(request.op) && !isInitialised) return { ok: false, error: "init" };
        return await operations[request.op](request);
      } catch {
        return { ok: false, error: "engine" };
      }
    };
    return (queue = queue.then(work));
  };
}

/** Writes the clipboard from a document without focus. */
export function writeClipboard(text, html) {
  const field = document.createElement("textarea");
  field.value = ".";
  document.body.append(field);
  field.select();
  let isWritten = false;
  const write = (event) => {
    event.preventDefault();
    event.stopImmediatePropagation();
    event.clipboardData.setData("text/plain", text);
    if (html) event.clipboardData.setData("text/html", html);
    isWritten = true;
  };
  document.addEventListener("copy", write, { capture: true, once: true });
  const isDone = document.execCommand("copy");
  document.removeEventListener("copy", write, true);
  field.remove();
  return isDone && isWritten;
}

export const parseHTML = (html) => new DOMParser().parseFromString(html, "text/html");
