import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { extractWorkflowJob, extractWorkflowStep } from "./ci-workflow-test-helpers";
import { buildFlakerBatchSummary } from "./flaker-batch-summary-core.ts";
import { loadFlakerBatchSummaryInputs } from "./flaker-batch-summary-loader.ts";
import { loadVrtArtifactReports } from "./vrt-report-loader.ts";
import { buildVrtArtifactSummary } from "./vrt-report-summary-core.ts";

function workflowValue(step: string, key: string): string | undefined {
  return new RegExp(`^\\s*${key}:\\s*(.+)$`, "m").exec(step)?.[1].trim();
}

describe("loadFlakerBatchSummaryInputs", () => {
  it("finds every task in the artifacts of the daily workflow", () => {
    const workflow = fs.readFileSync(
      new URL("../.github/workflows/flaker-daily.yml", import.meta.url),
      "utf8",
    );
    const upload = extractWorkflowStep(
      extractWorkflowJob(workflow, "playwright-full-batch"),
      "Upload flaker nightly task artifact",
    );
    const download = extractWorkflowStep(
      extractWorkflowJob(workflow, "flaker-daily-summary"),
      "Download nightly task artifacts",
    );
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "crater-flaker-daily-artifacts-"));
    const downloadDir = path.join(root, workflowValue(download, "path")!);
    const taskIds = ["paint-vrt", "bidi-e2e"];

    for (const taskId of taskIds) {
      const expand = (value: string) => value.replaceAll("${{ matrix.task_id }}", taskId);
      // One runner per task: record the task, then upload the directory.
      const workspace = path.join(root, `runner-${taskId}`);
      const summaryDir = path.join(workspace, "flaker-daily", taskId, "playwright-summary");
      fs.mkdirSync(summaryDir, { recursive: true });
      fs.writeFileSync(
        path.join(summaryDir, `${taskId}.json`),
        JSON.stringify({
          totals: { total: 3, failed: 1, flaky: 0, skipped: 0, timedout: 0, interrupted: 0 },
        }),
        "utf8",
      );
      const merged = workflowValue(download, "merge-multiple") === "true";
      fs.cpSync(
        path.join(workspace, expand(workflowValue(upload, "path")!)),
        merged ? downloadDir : path.join(downloadDir, expand(workflowValue(upload, "name")!)),
        { recursive: true },
      );
    }

    const loaded = loadFlakerBatchSummaryInputs(downloadDir);

    expect([...loaded.playwrightSummaries.keys()].sort()).toEqual([...taskIds].sort());
  });

  it("loads playwright, flaker, and vrt summaries from downloaded artifacts", () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "crater-flaker-batch-summary-"));
    fs.mkdirSync(path.join(root, "paint-vrt", "playwright-summary"), { recursive: true });
    fs.mkdirSync(path.join(root, "paint-vrt", "flaker-summary"), { recursive: true });
    fs.mkdirSync(path.join(root, "paint-vrt", "vrt-summary"), { recursive: true });

    fs.writeFileSync(
      path.join(root, "paint-vrt", "playwright-summary", "paint-vrt.json"),
      JSON.stringify({
        totals: {
          total: 10,
          passed: 9,
          failed: 1,
          flaky: 0,
          skipped: 0,
          timedout: 0,
          interrupted: 0,
          unknown: 0,
          retries: 1,
          durationMs: 100,
        },
      }),
      "utf8",
    );
    fs.writeFileSync(
      path.join(root, "paint-vrt", "flaker-summary", "paint-vrt.json"),
      JSON.stringify({
        eval: {
          healthScore: 72,
          resolution: { newFlaky: 1 },
        },
        reason: {
          summary: { urgentFixes: 1 },
        },
      }),
      "utf8",
    );
    fs.writeFileSync(
      path.join(root, "paint-vrt", "vrt-summary", "paint-vrt.json"),
      JSON.stringify({
        schemaVersion: 1,
        suite: "vrt-artifact-summary",
        generatedAt: "2026-04-02T00:00:00.000Z",
        label: "paint-vrt",
        total: 3,
        budgeted: 3,
        passed: 2,
        failed: 1,
        unknown: 0,
        averageDiffRatio: 0.08,
        maxObservedDiffRatio: 0.2,
        cssRuleUsage: {
          reports: 1,
          totalRules: 10,
          deadRules: 4,
          unusedRules: 1,
          overriddenRules: 1,
          noEffectRules: 2,
        },
        rows: [],
        failures: [],
        closestToBudget: [],
      }),
      "utf8",
    );

    const loaded = loadFlakerBatchSummaryInputs(root);

    expect(loaded.playwrightSummaries.get("paint-vrt")?.totals.total).toBe(10);
    expect(loaded.flakerSummaries.get("paint-vrt")?.eval.healthScore).toBe(72);
    expect(loaded.vrtSummaries.get("paint-vrt")).toEqual({
      failed: 1,
      unknown: 0,
      maxDiffRatio: 0.2,
      cssDeadRules: 4,
      cssTotalRules: 10,
      cssUnusedRules: 1,
      cssOverriddenRules: 1,
      cssNoEffectRules: 2,
    });
  });

  it("normalizes wpt-vrt summary artifacts into batch VRT metrics", () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "crater-flaker-batch-summary-wpt-vrt-"));
    fs.mkdirSync(path.join(root, "wpt-vrt", "wpt-vrt-summary"), { recursive: true });

    fs.writeFileSync(
      path.join(root, "wpt-vrt", "wpt-vrt-summary", "wpt-vrt.json"),
      JSON.stringify({
        schemaVersion: 1,
        suite: "wpt-vrt",
        generatedAt: "2026-04-02T00:00:00.000Z",
        label: "wpt-vrt",
        shardName: "wpt-vrt",
        modules: ["css-flexbox"],
        offset: 0,
        limit: 10,
        total: 2,
        expectedTotal: 3,
        passed: 1,
        failed: 1,
        regressionCount: 1,
        passRate: 0.5,
        maxDiffRatio: 0.08,
        moduleTotals: [
          {
            module: "css-flexbox",
            total: 2,
            passed: 1,
            failed: 1,
            passRate: 0.5,
          },
        ],
        failures: [
          {
            relativePath: "css-flexbox/gap-002.html",
            module: "css-flexbox",
            diffRatio: 0.08,
            status: "fail",
          },
        ],
        closestToThreshold: [],
        regressions: [],
      }),
      "utf8",
    );

    const loaded = loadFlakerBatchSummaryInputs(root);

    expect(loaded.vrtSummaries.get("wpt-vrt")).toEqual({
      failed: 1,
      unknown: 1,
      maxDiffRatio: 0.08,
    });
  });

  it("accepts external vrt-harness payloads through artifact summary and batch loading", () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "crater-flaker-batch-summary-vrt-harness-"));
    const rawDir = path.join(root, "raw-vrt-harness");
    const collectDir = path.join(root, "component-vrt", "vrt-summary");
    fs.mkdirSync(path.join(rawDir, "button-primary"), { recursive: true });
    fs.mkdirSync(path.join(rawDir, "button-secondary"), { recursive: true });
    fs.mkdirSync(collectDir, { recursive: true });

    fs.writeFileSync(
      path.join(rawDir, "button-primary", "report.json"),
      JSON.stringify({
        schemaVersion: 1,
        suite: "vrt-artifact",
        status: "pass",
        title: "component button primary",
        identity: {
          taskId: "component-vrt",
          spec: "component-vrt.json",
          filter: "button-primary",
          title: "component button primary",
          variant: {
            backend: "crater",
            snapshotKind: "component",
            viewport: "800x600",
          },
        },
        artifacts: {},
        metadata: {
          diffRatio: 0.01,
          maxDiffRatio: 0.05,
          backend: "crater",
          snapshotKind: "component",
          cssRuleUsage: {
            totalRules: 4,
            deadRules: 1,
          },
        },
      }),
      "utf8",
    );
    fs.writeFileSync(
      path.join(rawDir, "button-secondary", "report.json"),
      JSON.stringify({
        schemaVersion: 1,
        suite: "vrt-artifact",
        status: "fail",
        title: "renamed component button secondary",
        identity: {
          key: "vrt-harness-local-key",
          taskId: "component-vrt",
          spec: "component-vrt.json",
          filter: "button-secondary",
          title: "renamed component button secondary",
          variant: {
            viewport: "800x600",
            snapshotKind: "component",
            backend: "crater",
          },
        },
        artifacts: {},
        metadata: {
          diffRatio: 0.08,
          maxDiffRatio: 0.05,
          backend: "crater",
          snapshotKind: "component",
          cssRuleUsage: {
            totalRules: 3,
            deadRules: 1,
            unusedRules: 1,
          },
        },
      }),
      "utf8",
    );

    const summary = buildVrtArtifactSummary(loadVrtArtifactReports(rawDir), "component-vrt");
    const primary = summary.rows.find((row) => row.identity?.filter === "button-primary");
    const secondary = summary.rows.find((row) => row.identity?.filter === "button-secondary");
    expect(primary?.identityKey).toBe(
      "{\"taskId\":\"component-vrt\",\"spec\":\"component-vrt.json\",\"filter\":\"button-primary\",\"variant\":{\"backend\":\"crater\",\"snapshotKind\":\"component\",\"viewport\":\"800x600\"}}",
    );
    expect(secondary?.identityKey).toBe(
      "{\"taskId\":\"component-vrt\",\"spec\":\"component-vrt.json\",\"filter\":\"button-secondary\",\"variant\":{\"backend\":\"crater\",\"snapshotKind\":\"component\",\"viewport\":\"800x600\"}}",
    );
    expect(secondary?.identityKey).not.toBe("vrt-harness-local-key");

    fs.writeFileSync(
      path.join(collectDir, "component-vrt.json"),
      JSON.stringify(summary),
      "utf8",
    );

    const loaded = loadFlakerBatchSummaryInputs(root);
    expect(loaded.vrtSummaries.get("component-vrt")).toEqual({
      failed: 1,
      unknown: 0,
      maxDiffRatio: 0.08,
      cssDeadRules: 2,
      cssTotalRules: 7,
      cssUnusedRules: 1,
      cssOverriddenRules: 0,
      cssNoEffectRules: 0,
    });

    const batchSummary = buildFlakerBatchSummary(loaded);
    expect(batchSummary.failedTasks).toBe(1);
    expect(batchSummary.tasks).toContainEqual(expect.objectContaining({
      taskId: "component-vrt",
      status: "failed",
      vrtFailed: 1,
      vrtMaxDiffRatio: 0.08,
      vrtCssDeadRules: 2,
      vrtCssTotalRules: 7,
    }));
  });

  it("ignores aggregate wpt-vrt summary artifacts that are not task-scoped collect paths", () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "crater-flaker-batch-summary-wpt-vrt-aggregate-"));
    fs.mkdirSync(path.join(root, "wpt-vrt", "wpt-vrt-summary"), { recursive: true });
    fs.mkdirSync(path.join(root, "wpt-vrt-summary"), { recursive: true });

    fs.writeFileSync(
      path.join(root, "wpt-vrt", "wpt-vrt-summary", "wpt-vrt.json"),
      JSON.stringify({
        schemaVersion: 1,
        suite: "wpt-vrt",
        generatedAt: "2026-04-02T00:00:00.000Z",
        label: "wpt-vrt",
        shardName: "wpt-vrt",
        modules: ["css-flexbox"],
        offset: 0,
        limit: 10,
        total: 2,
        expectedTotal: 3,
        passed: 1,
        failed: 1,
        regressionCount: 1,
        passRate: 0.5,
        maxDiffRatio: 0.08,
        moduleTotals: [
          {
            module: "css-flexbox",
            total: 2,
            passed: 1,
            failed: 1,
            passRate: 0.5,
          },
        ],
        failures: [
          {
            relativePath: "css-flexbox/gap-002.html",
            module: "css-flexbox",
            diffRatio: 0.08,
            status: "fail",
          },
        ],
        closestToThreshold: [],
        regressions: [],
      }),
      "utf8",
    );
    fs.writeFileSync(
      path.join(root, "wpt-vrt-summary", "wpt-vrt-summary.json"),
      JSON.stringify({
        schemaVersion: 1,
        suite: "wpt-vrt",
        generatedAt: "2026-04-02T00:00:00.000Z",
        rows: [
          {
            schemaVersion: 1,
            suite: "wpt-vrt",
            generatedAt: "2026-04-02T00:00:00.000Z",
            label: "wpt-vrt",
            shardName: "wpt-vrt",
            modules: ["css-flexbox"],
            offset: 0,
            limit: 10,
            total: 2,
            expectedTotal: 3,
            passed: 1,
            failed: 1,
            regressionCount: 1,
            passRate: 0.5,
            maxDiffRatio: 0.08,
            moduleTotals: [
              {
                module: "css-flexbox",
                total: 2,
                passed: 1,
                failed: 1,
                passRate: 0.5,
              },
            ],
            failures: [
              {
                relativePath: "css-flexbox/gap-002.html",
                module: "css-flexbox",
                diffRatio: 0.08,
                status: "fail",
              },
            ],
            closestToThreshold: [],
            regressions: [],
          },
        ],
        total: {
          total: 2,
          passed: 1,
          failed: 1,
          regressions: 1,
          passRate: 0.5,
          shards: 1,
        },
        byModule: [],
        topFailures: [],
        topRegressions: [],
      }),
      "utf8",
    );

    const loaded = loadFlakerBatchSummaryInputs(root);

    expect(loaded.vrtSummaries.get("wpt-vrt")).toEqual({
      failed: 1,
      unknown: 1,
      maxDiffRatio: 0.08,
    });
    expect(loaded.vrtSummaries.has("wpt-vrt-summary")).toBe(false);
  });

  it("ignores malformed collected summaries instead of throwing", () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "crater-flaker-batch-summary-invalid-"));
    fs.mkdirSync(path.join(root, "paint-vrt", "playwright-summary"), { recursive: true });
    fs.mkdirSync(path.join(root, "paint-vrt", "flaker-summary"), { recursive: true });
    fs.mkdirSync(path.join(root, "paint-vrt", "vrt-summary"), { recursive: true });

    fs.writeFileSync(
      path.join(root, "paint-vrt", "playwright-summary", "paint-vrt.json"),
      "{not-json",
      "utf8",
    );
    fs.writeFileSync(
      path.join(root, "paint-vrt", "flaker-summary", "paint-vrt.json"),
      JSON.stringify({
        schemaVersion: 1,
        taskId: "paint-vrt",
      }),
      "utf8",
    );
    fs.writeFileSync(
      path.join(root, "paint-vrt", "vrt-summary", "paint-vrt.json"),
      JSON.stringify({
        schemaVersion: 1,
        suite: "vrt-artifact-summary",
        generatedAt: "2026-04-02T00:00:00.000Z",
        label: "paint-vrt",
        total: 1,
        budgeted: 1,
        passed: 0,
        failed: 1,
        unknown: 0,
        averageDiffRatio: 0.2,
        maxObservedDiffRatio: 0.2,
        rows: [],
        failures: [],
        closestToBudget: [],
      }),
      "utf8",
    );

    const loaded = loadFlakerBatchSummaryInputs(root);

    expect(loaded.playwrightSummaries.size).toBe(0);
    expect(loaded.flakerSummaries.size).toBe(0);
    expect(loaded.vrtSummaries.get("paint-vrt")).toEqual({
      failed: 1,
      unknown: 0,
      maxDiffRatio: 0.2,
    });
  });
});
