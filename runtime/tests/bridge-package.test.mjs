import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";
import { posix, join } from "node:path";

const ROOT = new URL("../bridge/pua-bridge/", import.meta.url);

function packedFiles(t) {
  const temp = mkdtempSync(join(tmpdir(), "bridge-package-"));
  t.after(() => rmSync(temp, { recursive: true, force: true }));
  const cwd = join(temp, "pua-bridge");
  execFileSync("python3", ["-I", fileURLToPath(new URL("../../lib/bridge_dependencies.py", ROOT)), "--out", cwd]);
  const out = execFileSync("npm", ["pack", "--dry-run", "--json", "--ignore-scripts"], {
    cwd,
    encoding: "utf8",
    shell: process.platform === "win32",
  });
  return new Set(JSON.parse(out)[0].files.map((file) => file.path));
}

function localImports(file) {
  const text = readFileSync(new URL(file, ROOT), "utf8");
  const references = [...text.matchAll(/^\s*(?:import|export)\b[^'"]*?from\s*['"](\.[^'"]+)['"]/gm),
    ...text.matchAll(/\bimport\(\s*['"](\.[^'"]+)['"]\s*\)/g)];
  return references.map((match) =>
    posix.join(posix.dirname(file), match[1]),
  );
}

test("the npm package holds everything its entry points import", t => {
  const { exports: entries } = JSON.parse(readFileSync(new URL("package.json", ROOT), "utf8"));
  const queue = Object.values(entries).filter((target) => target.endsWith(".js")).map(posix.normalize);
  const packed = packedFiles(t);
  const pluginFiles = [...packed].filter(f => f.startsWith("lib/agents/") && f.endsWith("/plugin.json"));
  assert.ok(pluginFiles.length >= 10);
  for (const file of pluginFiles) {
    const spec = JSON.parse(readFileSync(new URL(file, ROOT)));
    for (const entry of [spec.harness?.driver, spec.harness?.entry, spec.directory?.entry]) {
      if (entry) queue.push(posix.join(posix.dirname(file), entry));
    }
  }
  const seen = new Set();
  while (queue.length > 0) {
    const file = queue.pop();
    if (seen.has(file)) continue;
    seen.add(file);
    assert.ok(packed.has(file), `${file} is imported but missing from "files"`);
    queue.push(...localImports(file));
  }
  assert.ok(seen.has("lib/session-deletion.js") && seen.has("lib/native/core.js"));
});
