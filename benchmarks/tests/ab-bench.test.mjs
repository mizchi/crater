import test from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

import {
  collectBenchmarks,
  formatMicros,
  median,
  parseBatchBench,
} from "../scripts/ab-bench.mjs";

function benchLine(name, medianUs) {
  const summary = { name, median: medianUs, mean: medianUs, runs: 10 };
  return JSON.stringify({
    type: "result",
    file: "render_bench.mbt",
    index: 27,
    message: `@BATCH_BENCH ${JSON.stringify({ summaries: [summary] })}`,
  });
}

test("parseBatchBench picks the summary out of a moon bench stdout", () => {
  const stdout = [
    "----- BEGIN MOON TEST RESULT -----",
    JSON.stringify({ type: "start", file: "render_bench.mbt", index: 27 }),
    "----- END MOON TEST RESULT -----",
    benchLine("render_large_2k5", 41226.62),
    "----- END MOON TEST RESULT -----",
  ].join("\n");

  assert.deepEqual(parseBatchBench(stdout), {
    name: "render_large_2k5",
    median: 41226.62,
  });
});

test("parseBatchBench returns null when the child produced no benchmark", () => {
  assert.equal(parseBatchBench("moonbit test driver crashed\n"), null);
});

test("median is order independent and averages the middle pair when even", () => {
  assert.equal(median([3, 1, 2]), 2);
  assert.equal(median([4, 1, 3, 2]), 2.5);
  assert.throws(() => median([]), /empty sample/);
});

test("collectBenchmarks flattens every file and honours name filters", () => {
  const info = {
    with_bench_args_tests: {
      "layout_bench.mbt": [
        { index: 0, name: "bench_flat_block_10" },
        { index: 6, name: "bench_nested_flex_depth4" },
      ],
      "parse_bench.mbt": [{ index: 3, name: "bench_parse_flat_100" }],
    },
  };

  assert.equal(collectBenchmarks(info, []).length, 3);
  assert.deepEqual(collectBenchmarks(info, ["flex", "parse_flat"]), [
    { file: "layout_bench.mbt", index: 6, test: "bench_nested_flex_depth4" },
    { file: "parse_bench.mbt", index: 3, test: "bench_parse_flat_100" },
  ]);
});

test("collectBenchmarks tolerates a bundle that declares no benchmarks", () => {
  assert.deepEqual(collectBenchmarks({}, []), []);
});

test("formatMicros switches to milliseconds past 1000 µs", () => {
  assert.equal(formatMicros(41.5), "41.50 µs");
  assert.equal(formatMicros(999.994), "999.99 µs");
  assert.equal(formatMicros(41226.62), "41.23 ms");
});

test("A/B runner measures RC1 and older bundles in the same sweep", (t) => {
  const root = mkdtempSync(join(tmpdir(), "crater-ab-bench-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const orderLog = join(root, "order");
  for (const mode of ["range", "json"]) {
    const dir = join(root, mode);
    mkdirSync(dir);
    writeFileSync(join(dir, "__internal_test_info.json"), JSON.stringify({
      with_bench_args_tests: { "render.mbt": [{ index: 3, name: "render" }] },
    }));
    const expected = mode === "range" ? "render.mbt:3-4" : JSON.stringify({
      package: "mizchi/crater-benchmarks", file_and_index: [["render.mbt", [{ start: 3, end: 4 }]]],
    });
    writeFileSync(join(dir, "crater-benchmarks.internal_test.js"),
      `if (process.argv[2] === ${JSON.stringify(expected)}) {
        require("node:fs").appendFileSync(${JSON.stringify(orderLog)}, "${mode} ");
        console.log(${JSON.stringify(benchLine("render", 42))});
      }`);
  }
  const script = new URL("../scripts/ab-bench.mjs", import.meta.url);
  const output = execFileSync(process.execPath, [fileURLToPath(script),
    "--before", join(root, "json"), "--after", join(root, "range"), "--reps", "2"], { encoding: "utf8" });
  assert.match(output, /42\.00 µs/);
  assert.equal(readFileSync(orderLog, "utf8").trim(), "json range range json");
});
