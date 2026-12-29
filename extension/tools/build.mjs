// Writes the list of sites into `manifest.json` and, with a directory, packs the extension.
//
//   node tools/build.mjs                    updates manifest.json (checked by a test)
//   node tools/build.mjs dist               dist/chrome, dist/firefox, ready to load or to zip
import { cpSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { manifestScripts } from "../shared/sites.js";

const root = fileURLToPath(new URL("..", import.meta.url));
const manifestPath = join(root, "manifest.json");

export const PARTS = ["_locales", "background", "content", "engine", "icons", "popup", "shared", "managed-schema.json"];

/** `match_origin_as_fallback` needs patterns that end in `/*`; ours do. */
export const chromeManifest = () => ({
  ...JSON.parse(readFileSync(manifestPath, "utf8")), content_scripts: manifestScripts(),
});

export const firefoxManifest = () => {
  const { minimum_chrome_version: _, ...manifest } = chromeManifest();
  return {
    ...manifest,
    permissions: manifest.permissions.filter((name) => name !== "offscreen"),
    background: { scripts: ["background/firefox.js"], type: "module" },
    browser_specific_settings: {
      gecko: {
        id: "safe-paste@clipknot", strict_min_version: "128.0",
        data_collection_permissions: { required: ["none"] },
      },
    },
    // Firefox has no fallback by origin, but a flag for `about:blank`.
    content_scripts: manifest.content_scripts.map(({ match_origin_as_fallback: _, ...script }) => ({
      ...script, match_about_blank: true,
    })),
  };
};

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const write = (path, manifest) => writeFileSync(path, JSON.stringify(manifest, null, 2) + "\n");
  write(manifestPath, chromeManifest());
  const output = process.argv[2];
  if (output) {
    if (!existsSync(join(root, "engine/safe-paste-engine.wasm"))) {
      throw new Error("Build the engine first: scripts/build-safe-paste-wasm.sh");
    }
    for (const [name, manifest] of [["chrome", chromeManifest()], ["firefox", firefoxManifest()]]) {
      const target = join(output, name);
      rmSync(target, { recursive: true, force: true });
      mkdirSync(target, { recursive: true });
      for (const part of PARTS) cpSync(join(root, part), join(target, part), { recursive: true });
      const other = name === "chrome" ? ["firefox.js"] : ["service-worker.js", "offscreen.js", "offscreen.html"];
      for (const file of other) rmSync(join(target, "background", file));
      write(join(target, "manifest.json"), manifest);
    }
  }
}
