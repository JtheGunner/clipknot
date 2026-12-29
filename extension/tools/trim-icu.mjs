// Removes the locale data nobody asks for from the ICU archive inside a WebAssembly engine.
//
// Foundation links about 33 MB of ICU data: names of currencies, time zones and languages in
// hundreds of locales, legacy character sets, dictionaries for Thai and Chinese. Regular
// expressions, JSON and string comparison use tables that are compiled into the code instead. This
// rewrites the archive's table of contents to the entries kept below, so that ICU sees the others as
// absent, and zeroes their bytes. `wasm-opt` then drops the zeroes from the file.
//
// Usage: node trim-icu.mjs in.wasm out.wasm
import { readFileSync, writeFileSync } from "node:fs";

const keep = (name) => {
  const path = name.slice(name.indexOf("/") + 1);
  if (/^brkitr\/.*\.brk$/.test(path) || path === "brkitr/root.res" || path === "brkitr/res_index.res") return true;
  if (/\.nrm$/.test(path) || path === "uemoji.icu" || path === "ulayout.icu") return true;
  return [
    "root.res", "en.res", "en_US.res", "en_001.res", "pool.res", "res_index.res", "likelySubtags.res",
    "supplementalData.res", "metadata.res", "keyTypeData.res", "numberingSystems.res", "timezoneTypes.res",
    "icuver.res", "plurals.res", "pluralRanges.res", "dayPeriods.res", "grammaticalFeatures.res",
  ].includes(path);
};

const [input, output] = process.argv.slice(2);
const bytes = readFileSync(input);

// A UDataInfo header: size, magic 0xda 0x27, …, then "CmnD" at byte 12.
let start = -1;
for (let at = bytes.indexOf("CmnD"); at >= 0; at = bytes.indexOf("CmnD", at + 1)) {
  if (bytes[at - 10] === 0xda && bytes[at - 9] === 0x27) {
    if (start >= 0) throw new Error("More than one ICU archive");
    start = at - 12;
  }
}
if (start < 0) throw new Error("No ICU archive found");

const contents = start + bytes.readUInt16LE(start);
const count = bytes.readUInt32LE(contents);
const entries = [];
for (let index = 0; index < count; index++) {
  const nameOffset = bytes.readUInt32LE(contents + 4 + 8 * index);
  const dataOffset = bytes.readUInt32LE(contents + 8 + 8 * index);
  const name = bytes.toString("latin1", contents + nameOffset, bytes.indexOf(0, contents + nameOffset));
  if (!name.startsWith("icudt")) throw new Error(`Unexpected ICU entry ${index}`);
  entries.push({ name, nameOffset, dataOffset });
}

const kept = entries.filter((entry) => keep(entry.name));
let removed = 0;
entries.forEach((entry, index) => {
  if (keep(entry.name)) return;
  // The length of the last entry is not recorded; it stays as unreferenced bytes.
  const end = entries[index + 1]?.dataOffset ?? entry.dataOffset;
  bytes.fill(0, contents + entry.dataOffset, contents + end);
  removed += end - entry.dataOffset;
  bytes.fill(0, contents + entry.nameOffset, contents + entry.nameOffset + entry.name.length);
});
bytes.fill(0, contents + 4, contents + 4 + 8 * count);
bytes.writeUInt32LE(kept.length, contents);
kept.forEach((entry, index) => {
  bytes.writeUInt32LE(entry.nameOffset, contents + 4 + 8 * index);
  bytes.writeUInt32LE(entry.dataOffset, contents + 8 + 8 * index);
});

writeFileSync(output, bytes);
console.log(`ICU archive: kept ${kept.length} of ${count} entries, zeroed ${removed} bytes`);
