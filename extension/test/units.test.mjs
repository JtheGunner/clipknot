// The parts that need no browser.
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import test from "node:test";
import { count } from "../background/counts.js";
import { added, countLabels, createHost, editsOf } from "../background/engine-host.js";
import { FRAME_SITES, SITES, covers } from "../shared/sites.js";
import { PARTS, chromeManifest, firefoxManifest } from "../tools/build.mjs";
import { github, password } from "./values.mjs";

const root = new URL("../", import.meta.url);
const json = (path) => JSON.parse(readFileSync(new URL(path, root), "utf8"));
const load = () => readFileSync(new URL("engine/safe-paste-engine.wasm", root));
const parseHTML = (html) => ({ documentElement: { textContent: html }, body: { textContent: html } });

const host = async (init = {}, clipboard = []) => {
  const call = createHost({
    load, parseHTML, writeClipboard: (text) => { clipboard.push(text); return true; },
  });
  assert.equal((await call({ op: "init", ...init })).ok, true);
  return call;
};

test("the manifest is up to date and asks for no more than it needs", () => {
  const manifest = json("manifest.json");
  assert.deepEqual(manifest, chromeManifest(), "run `node tools/build.mjs`");
  assert.deepEqual(manifest.permissions, ["activeTab", "clipboardWrite", "offscreen", "scripting", "storage"]);
  assert.equal(manifest.host_permissions, undefined);
  assert.match(manifest.content_security_policy.extension_pages, /connect-src 'self'/);
  assert.ok(!firefoxManifest().permissions.includes("offscreen"));
  for (const part of PARTS) assert.ok(existsSync(new URL(part, root)), part);
});

test("both languages have every text that is used", () => {
  const [en, de] = ["en", "de"].map((language) => json(`_locales/${language}/messages.json`));
  assert.deepEqual(Object.keys(en).sort(), Object.keys(de).sort());
  for (const key of Object.keys(en)) {
    assert.deepEqual(Object.keys(en[key].placeholders ?? {}), Object.keys(de[key].placeholders ?? {}), key);
  }
  assert.ok(en.extensionDescription.message.length <= 132 && de.extensionDescription.message.length <= 132);
  const code = ["content/guard.js", "content/notice.js", "popup/popup.js", "popup/popup.html"]
    .map((path) => readFileSync(new URL(path, root), "utf8")).join("\n");
  const used = [...code.matchAll(/message\("(\w+)"|data-text="(\w+)"|: "(why\w+)"|\?\? "(why\w+)"|"(site[A-Z]\w+)"/g)]
    .map((match) => match.slice(1).find(Boolean));
  for (const [, key] of code.matchAll(/counted\("(\w+)"/g)) used.push(`${key}One`, `${key}Many`);
  for (const key of used) assert.ok(en[key], `no text for ${key}`);
});

test("no script reaches the network or builds code", () => {
  for (const { js } of json("manifest.json").content_scripts) {
    for (const path of js) {
      const code = readFileSync(new URL(path, root), "utf8");
      assert.doesNotMatch(code, /\bfetch\(|XMLHttpRequest|WebSocket|sendBeacon|\beval\(|new Function|innerHTML\s*=/, path);
    }
  }
});

test("every built-in site is an AI chat for the engine", async () => {
  const call = await host({ settings: { version: 1, extraTargets: FRAME_SITES.map((site) => ({ host: site.slice(2), class: "ai-chat" })) } });
  for (const site of [...SITES, ...FRAME_SITES]) {
    const answer = await call({ op: "classify", url: `https://${site.replace("*.", "a.")}/chat/1` });
    assert.equal(answer.active, true, site);
  }
});

test("covers", () => {
  assert.ok(covers(["*.perplexity.ai"], "perplexity.ai"));
  assert.ok(covers(["*.perplexity.ai"], "www.perplexity.ai"));
  assert.ok(!covers(["*.perplexity.ai", "claude.ai"], "notperplexity.ai"));
  assert.ok(!covers(["claude.ai"], "claude.ai.evil.com"));
});

test("a policy that cannot be read is the strictest one", async () => {
  const call = await host({ policy: "{ broken", settings: { version: 1, enabled: false } });
  const { effective, active } = await call({ op: "classify", url: "https://claude.ai/" });
  assert.equal(active, true);
  assert.equal(effective.locked, true);
  assert.equal(effective.original, "forbidden");
  assert.equal(effective.problems.length, 1);
});

test("a check remembers nothing, and a trial of a file neither", async () => {
  const call = await host();
  const value = password();
  assert.equal((await call({ op: "check", text: `DB_PASSWORD=${value}` })).isClean, false);
  assert.equal((await call({ op: "protect", kind: "file", text: `DB_PASSWORD=${value}` })).vault, undefined);
  assert.equal((await call({ op: "protect", kind: "paste", text: `note ${value}` })).text, `note ${value}`);
});

test("a known value is reported apart from what a check finds by itself", async () => {
  const call = await host();
  const value = password();
  await call({ op: "protect", kind: "paste", text: `DB_PASSWORD=${value}` });
  const answer = await call({ op: "check", text: `it is ${value} again` });
  assert.equal(answer.isClean, false);
  assert.deepEqual(answer.labels, {});
  assert.deepEqual(answer.known, { SECRET: 1 });
});

test("restoring writes the clipboard and returns no text", async () => {
  const written = [];
  const call = await host({}, written);
  const text = `token ${github()}\n`;
  const { text: safe } = await call({ op: "protect", kind: "paste", text });
  const answer = await call({ op: "restore", text: safe });
  assert.deepEqual(written, [text]);
  assert.deepEqual(answer, { ok: true, restored: 1, withheld: 0, unresolved: 0, labels: { GITHUB_TOKEN: 1 } });
});

test("the vault survives a new host", async () => {
  const text = `token ${github()}`;
  const first = await (await host())({ op: "protect", kind: "paste", text });
  const written = [];
  const second = await host({ vault: first.vault }, written);
  await second({ op: "restore", text: first.text });
  assert.deepEqual(written, [text]);
});

test("without an engine nothing gets through", async () => {
  const call = createHost({ load: () => new Uint8Array(8), parseHTML, writeClipboard: () => true });
  for (const op of ["init", "protect", "check", "restore", "classify"]) {
    assert.deepEqual(await call({ op, text: "x" }), { ok: false, error: "engine" });
  }
});

test("labels, new placeholders and edits", () => {
  const [a, b] = ["CK_GITHUB_TOKEN_1_BCDFG", "CK_SECRET_2_HJKLM"];
  assert.deepEqual(countLabels([a, b, b]), { GITHUB_TOKEN: 1, SECRET: 2 });
  assert.deepEqual(added([a, b, b], `x ${a} y ${b}`), [b]);
  assert.deepEqual(editsOf("a 1 b 2 c", `a ${a} b ${b} c`, [a, b], (name) => (name === a ? "1" : "2")),
    [{ value: "1", placeholder: a }, { value: "2", placeholder: b }]);
  assert.equal(editsOf("a 1", `a ${a}`, [a], () => "9"), null);
});

test("counts start again each day", () => {
  const monday = new Date(2026, 0, 5, 12);
  const first = count(count(null, "protected", 2, monday), "protected", 1, monday);
  assert.equal(first.protected, 3);
  assert.equal(count(first, "restored", 1, new Date(2026, 0, 6)).protected, 0);
});
