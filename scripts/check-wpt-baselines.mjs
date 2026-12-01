#!/usr/bin/env node
//
// Enforce per-module WPT baseline floors against a shard report.
//
// Reads a wpt-runner.ts --json shard report (which now carries a per-module
// `modules` breakdown) and, for every module that has a
// tests/wpt-baselines/<module>.env file, fails when the module's passing count
// drops below BASELINE_PASSED (or its failing count rises above BASELINE_FAILED).
//
// This rides on the shard run the matrix already performs, so it adds no extra
// WPT execution time. --expect also requires a baseline and a complete result
// for each listed module. --coverage-only skips pass/fail thresholds.
//
// Usage:
//   node scripts/check-wpt-baselines.mjs <report.json> [<report.json> ...]
//
// Note: WPT layout comparison can flake in CI (e.g. an intermittent font-load
// fallback drifts text-bearing fixtures). A genuine regression reproduces
// locally via `just wpt <module>`; a one-off CI dip is cleared by re-running
// the shard.

import fs from 'node:fs';
import { parseArgs } from 'node:util';
import { loadWptConfig } from './wpt-config.ts';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..');
const baselineDir = path.join(repoRoot, 'tests', 'wpt-baselines');

const { values, positionals: reportPaths } = parseArgs({
  allowPositionals: true,
  options: {
    backend: { type: 'string' },
    expect: { type: 'string' },
    'coverage-only': { type: 'boolean' },
  },
});
if (values.backend && !['js', 'wasm'].includes(values.backend)) {
  throw new Error(`Unknown WPT backend: ${values.backend}`);
}
const expected = values.expect === 'all' ? loadWptConfig().modules : values.expect?.trim().split(/\s+/);
const seen = new Set();
if (reportPaths.length === 0) {
  console.error('Usage: node scripts/check-wpt-baselines.mjs <report.json> [...]');
  process.exit(2);
}

function parseBaseline(module) {
  const file = path.join(baselineDir, `${module}.env`);
  if (!fs.existsSync(file)) return null;
  const env = {};
  for (const line of fs.readFileSync(file, 'utf-8').split('\n')) {
    const m = /^([A-Z_]+)=(.*)$/.exec(line.trim());
    if (m) env[m[1]] = m[2];
  }
  const passed = Number.parseInt(env.BASELINE_PASSED ?? '', 10);
  const failed = Number.parseInt(env.BASELINE_FAILED ?? '', 10);
  const total = Number.parseInt(env.BASELINE_TOTAL ?? '', 10);
  if (![total, passed, failed].every(Number.isInteger) || total !== passed + failed) {
    throw new Error(`Invalid baseline counts in ${file}`);
  }
  return { passed, failed, total };
}

let regressed = 0;
let checked = 0;

for (const reportPath of reportPaths) {
  if (!fs.existsSync(reportPath)) {
    console.error(`✗ report not found: ${reportPath}`);
    process.exit(2);
  }
  const report = JSON.parse(fs.readFileSync(reportPath, 'utf-8'));
  if (values.backend && report.backend !== values.backend) {
    throw new Error(`${reportPath}: expected ${values.backend} backend, found ${report.backend}`);
  }
  const modules = report.modules;
  if (!modules || typeof modules !== 'object' || Object.keys(modules).length === 0) {
    throw new Error(`Missing per-module results in ${reportPath}`);
  }

  let passed = 0;
  let failed = 0;
  for (const [module, result] of Object.entries(modules)) {
    if (expected && seen.has(module)) throw new Error(`Duplicate module: ${module}`);
    if (!Number.isInteger(result.total) || result.total <= 0 ||
        !Number.isInteger(result.passed) || result.passed < 0 ||
        !Number.isInteger(result.failed) || result.failed < 0 ||
        result.total !== result.passed + result.failed) {
      throw new Error(`Invalid result counts for ${module} in ${reportPath}`);
    }
    passed += result.passed;
    failed += result.failed;
    seen.add(module);
    const baseline = parseBaseline(module);
    if (!baseline && expected) throw new Error(`Missing baseline for ${module}`);
    if (!baseline) continue;
    if (result.total < baseline.total) {
      throw new Error(`Incomplete ${module} suite: expected at least ${baseline.total}, found ${result.total}`);
    }
    if (values['coverage-only']) continue;
    checked++;
    const okPassed = result.passed >= baseline.passed;
    const okFailed = result.failed <= baseline.failed;
    if (okPassed && okFailed) {
      console.log(
        `✓ ${module}: ${result.passed} passed / ${result.failed} failed ` +
          `(baseline ${baseline.passed} / ${baseline.failed})`,
      );
    } else {
      regressed++;
      console.error(
        `✗ ${module} REGRESSED: ${result.passed} passed / ${result.failed} failed ` +
          `vs baseline ${baseline.passed} passed / ${baseline.failed} failed`,
      );
    }
  }
  if (report.passed !== passed || report.failed !== failed || report.total !== passed + failed) {
    throw new Error(`Shard totals differ from module counts in ${reportPath}`);
  }
}

if (expected) {
  const missing = expected.filter(module => !seen.has(module));
  const unexpected = [...seen].filter(module => !expected.includes(module));
  if (missing.length || unexpected.length) {
    throw new Error(`Incomplete CSS reports: missing [${missing}], unexpected [${unexpected}]`);
  }
}

if (regressed > 0) {
  console.error(
    `\n${regressed} module(s) regressed below baseline. If this reproduces locally ` +
      `(\`just wpt <module>\`), update tests/wpt-baselines/<module>.env intentionally; ` +
      `otherwise re-run the shard to clear a CI flake.`,
  );
  process.exit(1);
}

console.log(values['coverage-only'] ? `Verified coverage of ${seen.size} modules.` : `All ${checked} pinned module baseline(s) held.`);
