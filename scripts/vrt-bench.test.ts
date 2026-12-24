import { describe, expect, it } from "vitest";
import {
  buildBenchCommandArgs,
  buildRunnerSelector,
  parseBenchEntries,
  parseBenchRunOutput,
  resolveArtifactPath,
  renderMarkdownSummary,
  summarizeBenchRun,
  type VrtBenchGroup,
} from "./vrt-bench.ts";

const sampleEntries = [
  { index: 0, testName: "bench_vrt_render_paint_tree_dashboard" },
  { index: 1, testName: "bench_vrt_render_paint_tree_json_component" },
];

function sampleOutput(): string {
  return `
# VRT bench group: api
0\tbench_vrt_render_paint_tree_dashboard
1\tbench_vrt_render_paint_tree_json_component
----- BEGIN MOON TEST RESULT -----
{"type":"start","file":"vrt_api_bench.mbt","index":0,"typed_results":true}
----- END MOON TEST RESULT -----
----- BEGIN MOON TEST RESULT -----
{"type":"result","file":"vrt_api_bench.mbt","index":0,"message":"@BATCH_BENCH { \\"summaries\\": [{\\"name\\":\\"vrt_render_paint_tree_dashboard\\",\\"sum\\":1000,\\"min\\":90,\\"max\\":110,\\"mean\\":100,\\"median\\":98,\\"variance\\":4,\\"std_dev\\":2,\\"std_dev_pct\\":2,\\"median_abs_dev\\":1,\\"median_abs_dev_pct\\":1,\\"quartiles\\":[95,98,104],\\"iqr\\":9,\\"batch_size\\":64,\\"runs\\":10}] }"}
----- END MOON TEST RESULT -----
----- BEGIN MOON TEST RESULT -----
{"type":"start","file":"vrt_api_bench.mbt","index":1,"typed_results":true}
----- END MOON TEST RESULT -----
----- BEGIN MOON TEST RESULT -----
{"type":"result","file":"vrt_api_bench.mbt","index":1,"message":"@BATCH_BENCH { \\"summaries\\": [{\\"name\\":\\"vrt_render_paint_tree_json_component\\",\\"sum\\":550,\\"min\\":50,\\"max\\":60,\\"mean\\":55,\\"median\\":54,\\"variance\\":2,\\"std_dev\\":1.4,\\"std_dev_pct\\":2.5,\\"median_abs_dev\\":1,\\"median_abs_dev_pct\\":1.8,\\"quartiles\\":[53,54,56],\\"iqr\\":3,\\"batch_size\\":128,\\"runs\\":10}] }"}
----- END MOON TEST RESULT -----
`;
}

describe("parseBenchRunOutput", () => {
  it("extracts group and rows from moon bench output", () => {
    const parsed = parseBenchRunOutput(sampleOutput(), "api", sampleEntries);

    expect(parsed.group).toBe<VrtBenchGroup>("api");
    expect(parsed.rows).toHaveLength(2);
    expect(parsed.rows[0]?.testName).toBe("bench_vrt_render_paint_tree_dashboard");
    expect(parsed.rows[0]?.summary.name).toBe("vrt_render_paint_tree_dashboard");
    expect(parsed.rows[1]?.summary.batch_size).toBe(128);
  });
});

describe("parseBenchEntries", () => {
  it("reads the VRT benches from moon test metadata in index order", () => {
    const info = {
      no_args_tests: { "vrt_api_bench.mbt": [{ index: 8, name: "a plain test" }] },
      with_bench_args_tests: {
        "vrt_api_bench.mbt": [
          { index: 1, name: "bench_vrt_render_paint_tree_json_component" },
          { index: 0, name: "bench_vrt_render_paint_tree_dashboard" },
        ],
        "render_bench.mbt": [{ index: 0, name: "bench_render_small" }],
      },
    };

    expect(parseBenchEntries(info)).toEqual(sampleEntries);
    expect(parseBenchEntries({})).toEqual([]);
  });
});

describe("buildRunnerSelector", () => {
  it("compresses adjacent indices into moon's range syntax", () => {
    const entries = [0, 1, 2, 19, 20, 22].map((index) => ({ index, testName: `b${index}` }));

    expect(buildRunnerSelector(entries)).toBe("vrt_api_bench.mbt:0-3,19-21,22-23");
  });
});

describe("summarizeBenchRun", () => {
  it("computes totals and highlights the slowest benchmark", () => {
    const parsed = parseBenchRunOutput(sampleOutput(), "api", sampleEntries);
    const summary = summarizeBenchRun(parsed);

    expect(summary.totalRows).toBe(2);
    expect(summary.slowest?.testName).toBe("bench_vrt_render_paint_tree_dashboard");
    expect(summary.meanTotal).toBe(155);
  });
});

describe("renderMarkdownSummary", () => {
  it("renders markdown table with headline metrics", () => {
    const parsed = parseBenchRunOutput(sampleOutput(), "api", sampleEntries);
    const summary = summarizeBenchRun(parsed);
    const markdown = renderMarkdownSummary(summary);

    expect(markdown).toContain("# VRT Bench Summary (api)");
    expect(markdown).toContain("| Test | Benchmark | Mean | Median | Min | Max | Batch | Runs |");
    expect(markdown).toContain("| bench_vrt_render_paint_tree_dashboard | vrt_render_paint_tree_dashboard | 100.00 | 98.00 | 90.00 | 110.00 | 64 | 10 |");
    expect(markdown).toContain("Slowest benchmark");
  });
});

describe("buildBenchCommandArgs", () => {
  it("forces js target for mixed-target workspace benches", () => {
    const args = buildBenchCommandArgs();

    expect(args).toContain("--target");
    expect(args).toContain("js");
    expect(args).toContain("-C");
    expect(args).toContain("benchmarks");
    expect(args).not.toContain("--manifest-path");
  });
});

describe("resolveArtifactPath", () => {
  it("picks the first existing bench artifact candidate", () => {
    const existing = new Set([
      "/repo/_build/js/release/bench/mizchi/crater-benchmarks/__internal_test_info.json",
    ]);

    const resolved = resolveArtifactPath(
      [
        "_build/js/release/bench/mizchi/crater-benchmarks/__internal_test_info.json",
        "_build/js/release/bench/benchmarks/__internal_test_info.json",
      ],
      "bench test info",
      "/repo",
      (filepath) => existing.has(filepath),
    );

    expect(resolved).toBe(
      "_build/js/release/bench/mizchi/crater-benchmarks/__internal_test_info.json",
    );
  });
});
