// Compares the answers of the WebAssembly engine with those of a native build over many texts:
// string literals and paragraphs of this repository (its detector tests hold most forms of a
// secret), and generated secrets in many settings, languages and letter cases.
//
// Usage: node compare-engines.mjs <native engine> <engine.wasm>
import { spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { readdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { SITES } from "../shared/sites.js";
import { createEngine } from "../engine/safe-paste-engine.js";

const [native, wasm] = process.argv.slice(2);
const root = join(dirname(fileURLToPath(import.meta.url)), "../..");

function* files(directory) {
  for (const entry of readdirSync(directory, { withFileTypes: true })) {
    const path = join(directory, entry.name);
    if (entry.isDirectory()) yield* files(path);
    else if (/\.(swift|md|json|sh|py)$/.test(entry.name)) yield path;
  }
}

const texts = new Set();
for (const directory of ["Tests", "docs", "eval", "scripts", "Sources/ClipKnotCore"]) {
  for (const path of files(join(root, directory))) {
    const content = readFileSync(path, "utf8");
    for (const [, literal] of content.matchAll(/"((?:[^"\\\n]|\\.){12,400})"/g)) {
      texts.add(literal.replace(/\\n/g, "\n").replace(/\\(["\\])/g, "$1"));
    }
    for (const part of content.split(/\n\s*\n/)) if (part.length < 4000) texts.add(part);
  }
}

const letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
const token = (length, alphabet = letters) =>
  [...randomBytes(length)].map((byte) => alphabet[byte % alphabet.length]).join("");
const secrets = [
  () => "gh" + "p_" + token(36), () => "sk" + "-proj-" + token(48), () => "AK" + "IA" + token(16, letters.slice(0, 26)),
  () => "xox" + "b-" + token(12, "0123456789") + "-" + token(24), () => "gl" + "pat-" + token(20),
  () => "Sommer" + token(4, "0123456789") + "!ß", () => "пароль" + token(8), () => token(12) + "é😀" + token(3),
  () => "ey" + "J" + token(20) + ".ey" + "J" + token(40) + "." + token(43),
];
const settings = [
  (v) => `DB_PASSWORD=${v}`, (v) => `db_password: "${v}"\nüser: jürgen`, (v) => `{"apiKey":"${v}","ÄÖÜ":"ẞ"}`,
  (v) => `Authorization: Bearer ${v}`, (v) => `AUTHORIZATION: BEARER ${v}`, (v) => `Das Passwort lautet ${v} – bitte löschen`,
  (v) => `Kennwort: ${v}\r\nİstanbul ıI ſ K`, (v) => `postgres://admin:${v}@db.example.com:5432/app`,
  (v) => `curl -u "user:${v}" https://api.example.com/`, (v) => `пароль: ${v}\n密码：${v}\n`, (v) => `<password>${v}</password>`,
  (v) => `export TOKEN='${v}' # 🚀 e\u0301 \u200b\u00a0`, (v) => `https://x.example/?token=${encodeURIComponent(v)}`,
];
for (let round = 0; round < 8; round++) {
  for (const secret of secrets) for (const setting of settings) texts.add(setting(secret()));
}

const requests = [];
for (const text of texts) {
  const session = `s${requests.length % 7}`;
  requests.push({ op: "protect", session, text });
  if (requests.length % 199 === 0) requests.push({ op: "forget", session });
}
// The part for teams: targets, a policy with patterns of its own, a broken one, the log.
for (const site of [...SITES, "example.com", "claude.ai.evil.com", "münchen.example", "auth.openai.com/log-in"]) {
  requests.push({ op: "classify", target: { app: "chrome", url: `https://${site.replace("*.", "")}/x?y=1` } });
}
requests.push(
  { op: "configure", policy: JSON.stringify({ version: 1, patterns: [{ label: "KUNDE", pattern: "(?i)\\bkd-[0-9]{8}\\b" }] }) },
  { op: "protect", session: "p", text: "Kunde KD-12345678, kd-87654321, ÄKD-11111111" },
  { op: "audit", event: { kind: "protected", target: "ai-chat", app: "Browser", counts: { KUNDE: 2, "Ä": 1 } } },
  { op: "configure", policy: "{ broken" }, { op: "configure" },
);
requests.push({ op: "nonsense" }, { op: "restore", text: "CK_SECRET_1_BCDFG", session: "s1" });

/** Tags are random and the clock moves on; everything else has to agree. */
const sorted = (_key, value) => value && typeof value === "object" && !Array.isArray(value)
  ? Object.fromEntries(Object.entries(value).sort(([a], [b]) => (a < b ? -1 : 1))) : value;
const plain = (answer) =>
  JSON.stringify(answer, sorted).replace(/\\"(?:time|hash)\\":\\"[^"]+"/g, "")
    .replace(/(CK_[A-Z0-9_]+?_\d+_)[BCDFGHJ-NP-TV-XZ2-9]{5}/g, "$1•");

const run = spawnSync(native, { input: requests.map((r) => JSON.stringify(r)).join("\n") + "\n", maxBuffer: 1 << 30 });
const expected = run.stdout.toString("utf8").trim().split("\n").map(JSON.parse);
if (expected.length !== requests.length) throw new Error(`${expected.length} native answers for ${requests.length} requests`);

const engine = await createEngine(readFileSync(wasm));
let different = 0, replaced = 0, changed = 0;
const started = performance.now();
requests.forEach((request, index) => {
  const answer = engine.call(request);
  replaced += answer.replaced ?? 0;
  if (plain(answer) !== plain(expected[index]) && ++different <= 5) {
    console.log("different:", plain(answer).slice(0, 400), "\n   native:", plain(expected[index]).slice(0, 400));
  }
  if (request.op !== "protect" || answer.blocked) return;
  const back = engine.call({ op: "restore", session: request.session, text: answer.text, checksLinks: false });
  if (answer.replaced && back.text !== request.text) changed++;
});
console.log(
  `${requests.length} requests, ${replaced} values replaced, ${different} answers differ, ` +
    `${changed} texts not restored exactly, ${engine.restarts} restarts, ${Math.round(performance.now() - started)} ms`);
process.exit(different || changed || engine.restarts ? 1 : 0);
