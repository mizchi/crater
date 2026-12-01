import { spawnSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, describe, expect, it } from "vitest";

const temporaryDirs: string[] = [];
afterEach(() => {
  for (const dir of temporaryDirs.splice(0)) rmSync(dir, { recursive: true, force: true });
});

function check(expected: string, passed: number, failed: number, backend = "js") {
  const dir = mkdtempSync(join(tmpdir(), "wpt-coverage-"));
  temporaryDirs.push(dir);
  const file = join(dir, "shard.json");
  const counts = { passed, failed, total: passed + failed };
  writeFileSync(file, JSON.stringify({ backend, ...counts, modules: { "css-images": counts } }));
  return spawnSync(process.execPath, ["scripts/check-wpt-baselines.mjs", "--backend", "js",
    "--expect", expected, file], { encoding: "utf8" });
}

describe("CSS shard coverage", () => {
  it("accepts a complete module at its baseline", () => {
    expect(check("css-images", 6, 1).status).toBe(0);
  });
  it("rejects a missing module or a dropped failing case", () => {
    expect(check("css-images css-ruby", 6, 1).stderr).toContain("missing [css-ruby]");
    expect(check("css-images", 6, 0).stderr).toContain("Incomplete css-images suite");
  });
  it("rejects a shard rendered by the other backend", () => {
    expect(check("css-images", 6, 1, "wasm").stderr).toContain("expected js backend");
  });
});
