import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { createEngine } from "../engine/safe-paste-engine.js";
import { github, password } from "./values.mjs";

const module = await WebAssembly.compile(
  readFileSync(new URL("../engine/safe-paste-engine.wasm", import.meta.url)));

test("protects and restores", async () => {
  const engine = await createEngine(module);
  const value = github();
  const text = `Zürich 🚀 token ${value}\r\n`;
  const answer = engine.call({ op: "protect", text });
  assert.equal(answer.replaced, 1);
  assert.ok(!answer.text.includes(value));
  assert.equal(engine.call({ op: "restore", text: answer.text }).text, text);
});

test("keeps a byte order mark and a NUL", async () => {
  const engine = await createEngine(module);
  const text = "\ufeffa\0b\u2028c";
  assert.equal(engine.call({ op: "protect", text }).text, text);
});

test("a crash blocks, and the vault survives it", async () => {
  const engine = await createEngine(module);
  const text = `DB_PASSWORD=${password()}`;
  const first = engine.call({ op: "protect", session: "a", text });

  const { getRandomValues } = crypto;
  crypto.getRandomValues = () => { throw new Error("out of luck"); };
  let answer;
  try {
    answer = engine.call({ op: "protect", session: "a", text: `token ${github()}` });
  } finally {
    crypto.getRandomValues = getRandomValues;
  }
  assert.deepEqual(answer, { ok: false, blocked: true, error: "engine stopped" });
  assert.equal(engine.call({ op: "protect", text: "hello" }).blocked, true, "still starting");
  assert.equal(await engine.ready, true);
  assert.equal(engine.restarts, 1);
  assert.equal(engine.call({ op: "restore", session: "a", text: first.text }).text, text);
  assert.equal(engine.call({ op: "protect", session: "a", text }).text, first.text);
});

test("bytes that are no module are refused", async () => {
  await assert.rejects(createEngine(new Uint8Array([1, 2, 3])));
  await assert.rejects(createEngine(new Response("", { status: 404 })));
});
