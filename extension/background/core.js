// The middle: asks the engine what holds on a page and what a text becomes, keeps the vault, the
// counts and the log. The engine decides by the policy; nothing here loosens it.
import { SITES, FRAME_SITES, covers, registeredScripts } from "../shared/sites.js";
import { count, total } from "./counts.js";

const ORIGINAL_ONCE = 60_000;
const LOG_LINES = 5_000;
const REASONS = ["not-a-secret", "test-value", "sign-in", "tool-needs-it", "other"];

export function startBackground({ callHost }) {
  const language = /^de\b/i.test(chrome.i18n.getUILanguage()) ? "de" : "en";
  const { session, local, managed } = chrome.storage;
  // Content scripts can read `local` and `managed` unless this is set, and a page that breaks out of
  // its sandbox could do what they can.
  for (const area of [local, managed]) {
    area.setAccessLevel?.({ accessLevel: "TRUSTED_CONTEXTS" })?.catch?.(() => {});
  }

  // MARK: Policy and settings

  /** The text of the policy file, or undefined. */
  const readPolicy = async () => {
    try {
      return (await managed.get("policy")).policy;
    } catch {
      // Firefox throws when no policy is installed.
      return undefined;
    }
  };
  const readSettings = async () => (await local.get("settings")).settings ?? {};
  const addedOrigins = async () => {
    const { origins = [] } = await chrome.permissions.getAll();
    const builtIn = new Set((chrome.runtime.getManifest().content_scripts ?? []).flatMap(({ matches }) => matches));
    return origins.filter((origin) => !builtIn.has(origin));
  };
  const siteOf = (origin) => origin.replace(/^[^:]+:\/\//, "").replace(/\/.*$/, "");

  /** The user's choices in the form of a policy, for the engine to merge. */
  const configuration = async () => {
    const { enabled, log } = await readSettings();
    const sites = [...FRAME_SITES, ...(await addedOrigins()).map(siteOf)]
      .map((site) => site.replace(/^\*\./, "")).filter((site) => site.includes(".") || site === "localhost");
    return {
      policy: await readPolicy(),
      settings: {
        version: 1, enabled,
        extraTargets: sites.map((host) => ({ host, class: "ai-chat" })),
        audit: { enabled: log ?? false, hosts: true },
      },
    };
  };

  // MARK: Vault and engine

  const readVault = async () =>
    (await session.get("vault")).vault ?? (await local.get("vault")).vault ?? undefined;

  const storeVault = async (vault) => {
    await session.set({ vault });
    if ((await readSettings()).keep) await local.set({ vault });
  };

  const dropKeptVault = async () => {
    await local.remove("vault");
    const settings = await readSettings();
    if (settings.keep) await local.set({ settings: { ...settings, keep: false } });
  };

  const initialise = async () => {
    const answer = await callHost({ op: "init", vault: await readVault(), ...await configuration() });
    if (answer.ok && answer.effective.locked) await dropKeptVault();
    return answer;
  };

  const engine = async (request) => {
    let answer = await callHost(request);
    if (answer.error === "init") {
      const started = await initialise();
      if (!started.ok) return started;
      answer = await callHost(request);
    }
    if (answer.ok && answer.vault) {
      // The placeholder only leaves once its value is stored.
      await storeVault(answer.vault);
      delete answer.vault;
    }
    return answer;
  };

  // MARK: Counts and log

  // One after the other: each entry builds on the last one.
  let writing = Promise.resolve();
  const inOrder = (work) => { writing = writing.then(work).catch(() => {}); };

  const NAMES = { "original-pasted": "original" };
  const record = (kind, { labels, host, reason } = {}) => inOrder(async () => {
    const name = NAMES[kind] ?? kind;
    if (["protected", "restored", "blocked", "original"].includes(name)) {
      const { counts } = await local.get("counts");
      await local.set({ counts: count(counts, name, Math.max(total(labels), 1)) });
    }
    if (kind === "protected") {
      const { last = [] } = await session.get("last");
      const items = Object.entries(labels).map(([label, number]) => ({ label, number, time: Date.now() }));
      await session.set({ last: [...items, ...last].slice(0, 20) });
    }
    const { effective } = await engine({ op: "classify", url: "https://chatgpt.com/" });
    if (!effective?.audit.enabled) return;
    const { log = [] } = await local.get("log");
    // The engine checks each entry and links it to the one before, so a missing one shows.
    const { line } = await engine({
      op: "audit", previous: log.at(-1),
      event: { kind, target: "ai-chat", app: "browser", host, counts: labels, reason },
    });
    if (line) await local.set({ log: [...log, line].slice(-LOG_LINES) });
  });

  // MARK: Requests of the pages

  /** The address of the frame; of the page around it where the frame has none. */
  const addressOf = (sender) => {
    for (const address of [sender.url, sender.origin, sender.tab?.url]) {
      if (/^https?:/.test(address ?? "")) return address;
    }
    return "";
  };
  const hostOf = (sender) => {
    try {
      return new URL(addressOf(sender)).hostname;
    } catch {
      return "";
    }
  };

  const classify = (sender) => engine({ op: "classify", url: addressOf(sender) });

  /** Uses up "paste the original once", if it was asked for in this tab. */
  const takeOriginal = async (sender, { effective }) => {
    const { original } = await session.get("original");
    if (!original) return null;
    if (original.until < Date.now()) {
      await session.remove("original");
      return null;
    }
    if (original.tab !== sender.tab.id || effective.original === "forbidden") return null;
    await session.remove("original");
    return original;
  };

  const fromPages = {
    async hello(_request, sender) {
      const answer = await classify(sender);
      if (!answer.ok) return answer;
      const { hint = false } = await readSettings();
      return { ok: true, active: answer.active, original: answer.effective.original, hint };
    },

    async protect({ text, html, kind, keep, hint }, sender) {
      const place = await classify(sender);
      const host = hostOf(sender);
      if (!place.ok) return record("blocked", { host }), place;
      if (typeof text !== "string") return { ok: false, error: "blocked" };
      if (!place.active) return { ok: true, original: true };
      if (["paste", "drop"].includes(kind) || (kind === "file" && !keep)) {
        const original = await takeOriginal(sender, place);
        if (original) {
          record("original-pasted", { host, reason: original.reason });
          return { ok: true, original: true };
        }
      }
      const answer = await engine({ op: "protect", text, html, kind, keep, hint: hint === true ? language : undefined });
      if (!answer.ok) record("blocked", { host });
      else if (total(answer.labels) && (kind !== "file" || keep)) {
        record("protected", { labels: answer.labels, host });
      }
      return answer;
    },

    async check({ text }, sender) {
      const place = await classify(sender);
      if (!place.ok) return place;
      if (!place.active) return { ok: true, isClean: true, labels: {}, known: {} };
      return typeof text === "string" ? engine({ op: "check", text }) : { ok: false, error: "blocked" };
    },

    async restore({ text, html, checksLinks }, sender) {
      const place = await classify(sender);
      if (!place.active || typeof text !== "string") return { ok: false, error: "nothing" };
      const answer = await engine({
        op: "restore", text, html: typeof html === "string" ? html : "",
        checksLinks: checksLinks !== false || place.effective.original !== "allowed",
      });
      const host = hostOf(sender);
      if (answer.ok && answer.restored) record("restored", { labels: answer.labels, host });
      if (answer.ok && answer.withheld) record("withheld", { host });
      return answer;
    },

    async sentOriginal(_request, sender) {
      record("original-pasted", { host: hostOf(sender) });
      return { ok: true };
    },
  };

  // MARK: Requests of the popup

  const announce = async () => {
    for (const { id } of await chrome.tabs.query({})) {
      chrome.tabs.sendMessage(id, { op: "state" }).catch(() => {});
    }
  };

  const configure = async () => {
    const answer = await engine({ op: "configure", ...await configuration() });
    if (answer.ok && answer.effective.locked) await dropKeptVault();
    await announce();
    return answer;
  };

  const isLocked = async () => {
    const { effective } = await engine({ op: "classify", url: "" });
    return effective?.locked !== false;
  };

  const change = async (values) => {
    await local.set({ settings: { ...await readSettings(), ...values } });
    return configure();
  };

  const fromPopup = {
    async status({ url, tab }) {
      const place = await engine({ op: "classify", url: url || "https://chatgpt.com/" });
      const settings = await readSettings();
      const { counts } = await local.get("counts");
      const { last = [], original } = await session.get(["last", "original"]);
      const host = url ? new URL(url).hostname : "";
      const { effective } = place;
      return {
        ok: true, engine: place.ok, active: place.ok && place.active,
        isCovered: covers([...SITES, ...(await addedOrigins()).map(siteOf)], host),
        isArmed: original?.tab === tab && original?.until > Date.now(),
        today: count(counts, "protected", 0), last,
        keep: settings.keep ?? false, hint: settings.hint ?? false,
        ...(effective && {
          enabled: effective.enabled, locked: effective.locked, original: effective.original,
          log: effective.audit.enabled, organisation: effective.organisation, problems: effective.problems,
        }),
        isManaged: (await readPolicy()) !== undefined,
      };
    },
    async setEnabled({ value }) {
      // Not kept for later either: it would switch the protection off once the policy is gone.
      if (value !== true && await isLocked()) return { ok: false };
      const answer = await change({ enabled: value === true });
      if (answer.ok) record(answer.effective.enabled ? "enabled" : "disabled");
      return answer;
    },
    async setKeep({ value }) {
      if (value === true && await isLocked()) return { ok: false };
      await change({ keep: value === true });
      if (value !== true) {
        await dropKeptVault();
        return { ok: true };
      }
      const vault = await readVault();
      if (vault) await local.set({ vault });
      return { ok: true };
    },
    setLog: ({ value }) => change({ log: value === true }),
    setHint: ({ value }) => change({ hint: value === true }),
    async forget() {
      await session.remove(["vault", "last", "original"]);
      await local.remove("vault");
      return engine({ op: "forget" });
    },
    async originalOnce({ tab, reason }) {
      const { effective } = await engine({ op: "classify", url: "https://chatgpt.com/" });
      const isAllowed = effective?.original === "allowed"
        || (effective?.original === "reason" && REASONS.includes(reason));
      if (!isAllowed) return { ok: false };
      await session.set({ original: { tab, reason, until: Date.now() + ORIGINAL_ONCE } });
      return { ok: true };
    },
    async readLog() {
      await writing;
      return { ok: true, lines: (await local.get("log")).log ?? [] };
    },
    async sitesChanged() {
      await registerAdded();
      return configure();
    },
  };

  const popup = chrome.runtime.getURL("popup/");
  chrome.runtime.onMessage.addListener((request, sender, respond) => {
    if (sender.id !== chrome.runtime.id || request?.target) return;
    const isPopup = sender.url?.startsWith(popup);
    const operations = isPopup ? fromPopup : sender.tab ? fromPages : {};
    if (!Object.hasOwn(operations, request?.op)) return;
    operations[request.op](request, sender)
      .then(respond, () => respond({ ok: false, error: "engine" }));
    return true;
  });

  // MARK: Added sites

  const registerAdded = async () => {
    const matches = await addedOrigins();
    const ids = ["added-main", "added-isolated"];
    const present = await chrome.scripting.getRegisteredContentScripts({ ids });
    if (present.length) await chrome.scripting.unregisterContentScripts({ ids: present.map(({ id }) => id) });
    if (matches.length) await chrome.scripting.registerContentScripts(registeredScripts(matches));
  };
  const permissionsChanged = async () => { await registerAdded(); await configure(); };
  chrome.permissions.onAdded.addListener(permissionsChanged);
  chrome.permissions.onRemoved.addListener(permissionsChanged);
  chrome.runtime.onInstalled.addListener(registerAdded);
  chrome.runtime.onStartup.addListener(registerAdded);

  chrome.storage.onChanged.addListener(async (_changes, area) => {
    if (area !== "managed") return;
    await configure();
    record("policy-changed");
  });
}
