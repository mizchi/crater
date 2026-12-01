# Crater

A headless browser environment for [MoonBit](https://www.moonbitlang.com/), driven by [Playwright](https://playwright.dev/) over [WebDriver BiDi](https://w3c.github.io/webdriver-bidi/).

> **Use Playwright tests on a small, predictable target instead of spinning up a full Chromium.** Crater speaks the WebDriver BiDi protocol natively, so existing Playwright suites can connect to it for layout-and-DOM-level testing without the weight of a real browser.

## Why

- Playwright + BiDi is becoming the standard surface for web automation. Crater treats that surface as a first-class contract instead of an afterthought.
- The runtime is small enough to embed in tests, CI pipelines, and design tools where Chromium is overkill.
- A predictable layout / paint pipeline (Taffy-derived) makes regressions easier to bisect than against a moving Chromium release train.
- Built in MoonBit, so the codebase compiles to JS / native / wasm targets out of the same source.

## Quick start

Use MoonBit **0.10.20** (stable toolchain dated 2026-11-05), Node.js 24.22.2+
and pnpm. The workspace uses `mizchi/css@0.8.0` and `mizchi/image@0.5.0`.

```bash
moon upgrade
moon update
pnpm install
pnpm exec playwright install chromium  # only needed for VRT reference captures
pkf run prepare
```

Run MoonBit checks from the repository root with `just check` and
`just test-js`. The Native, Wasm and conformance workspaces also resolve the
local Crater modules, so they exercise the same source and dependency versions.
`just wasm` builds and tests the component through Node/JCO.

Run a Playwright test against Crater (Crater starts on demand via the project's `playwright.config.ts` webServer):

```typescript
import { test, expect } from "@playwright/test";

test("Crater serves a static page over BiDi", async ({ page }) => {
  await page.goto("data:text/html,<h1>hello</h1>");
  await expect(page.locator("h1")).toHaveText("hello");
});
```

Or drive it raw from the WebDriver BiDi protocol:

```typescript
import { connectCraterBidi } from "./tests/helpers/crater-bidi";

const session = await connectCraterBidi();
await session.browsingContext.navigate({
  url: "data:text/html,<form id=login>...</form>",
  wait: "complete",
});
const count = await session.script.evaluate({
  expression: "document.forms.length",
});
```

## Supported surface

| Area | Status |
|---|---|
| WebDriver BiDi | 153/153 subtests in the ten CI quick-suite targets |
| HTML + CSS parsing | 100% local parser tests, 87.7% [WPT CSS](https://github.com/web-platform-tests/wpt) layout pass rate on the configured JS suite |
| DOM (`wpt/dom/nodes`) | 100% |
| Shadow DOM + custom elements | Core surface; full coverage in flight (`compat.web-components-*` scenarios) |
| Cookie jar (Set-Cookie / SameSite / partitioned storage) | Spec-conformant for the http-only path |
| CORS preflight + Access-Control-* validation | Enforced on `script.evaluate` fetches via Phase 1 of the auth/CORS spec |
| Per-origin Authorization injection (Bearer / JWT) | `crater.setOriginAuthorization` BiDi extension command |
| HTTP Basic 401 challenge + `network.continueWithAuth` | Phase 2, tracked in #147 |
| Form-based login end-to-end (`form.submit` / `navigate wait:"complete"`) | Working via the cookie jar + Set-Cookie ingest path |
| Visual regression vs Chromium reference | `pkf run test-visual` (paint-vrt) and `pkf run test-wpt-vrt` |

## Modules

Crater is split into focused MoonBit modules under one repository. Pick the narrow module you need:

```bash
moon add mizchi/crater-layout            # Taffy-derived layout engine
moon add mizchi/css                      # CSS parser + selector matching
moon add mizchi/crater-dom               # DOM + Shadow DOM
moon add mizchi/crater-renderer          # HTML -> layout tree -> paint tree
moon add mizchi/crater-browser           # Browser shell (cookie jar, fetch, navigation)
moon add mizchi/crater-browser-runtime   # JS runtime + DOM serializer
moon add mizchi/crater-webdriver-bidi    # WebDriver BiDi protocol surface
moon add mizchi/crater-browser-http      # http / cookie / cors / samesite / auth profile
moon add mizchi/crater-wasm              # wasm component target
```

Each module exposes its public contract through a generated `.mbti` file; CI ensures the surface doesn't drift accidentally.

## Architecture highlights

- **Profile-backed HTTP state.** Each BiDi session carries a `Profile { cookie_jar, http_cache, auth_state, preflight_cache }`. Cookies, CORS preflight cache, and per-origin Authorization headers live on the same value, scoped per browsing context; user-agent emulation stays in WebDriver state.
- **Two-stage CORS.** The fetch shim runs spec-faithful `classify_request` -> preflight (`OPTIONS`) -> `validate_actual_response` for cross-origin requests, with a JS-side preflight cache that mirrors the MoonBit `PreflightCache` (same Max-Age clamp, same cache key formula).
- **Caller-wins header attach.** When the runtime auto-attaches cookies or `Authorization`, it skips if the caller (page script) already supplied that header. Same policy for both.
- **Async / sync bridge.** WebDriver BiDi handlers are synchronous MoonBit code, but navigation and fetch are async JavaScript. Bridges (`js_navigate_and_send_async`, `js_eval_and_send_async`) let the JS side send BiDi responses via `socket.send` once the promise resolves, instead of the MoonBit handler trying (and failing) to await.

Full design documents live under `docs/superpowers/specs/`:

- [Browser auth + CORS](docs/superpowers/specs/2026-05-17-browser-auth-cors-design.md)
- [BiDi origin-scoped Authorization](docs/superpowers/specs/2026-05-18-bidi-origin-authorization-design.md)
- [HTTP cache](docs/superpowers/specs/2026-04-04-http-cache-design.md)

## Test compatibility

### Web Platform Tests (CSS)

The layout-tree comparison ran on 2026-12-02 with Chromium 159.0.8154.6 and WPT revision `b6d0fe87`. Each backend ran the same 28 modules from `wpt.json`.

| Module | JS passed | Wasm passed | Total |
|---|---:|---:|---:|
| css-flexbox | 278 | 267 | 289 |
| css-grid | 31 | 31 | 33 |
| css-tables | 24 | 28 | 32 |
| css-display | 64 | 57 | 79 |
| css-box | 30 | 30 | 30 |
| css-sizing | 85 | 85 | 94 |
| css-align | 39 | 39 | 44 |
| css-position | 84 | 84 | 84 |
| css-overflow | 232 | 209 | 243 |
| css-contain | 281 | 273 | 303 |
| css-variables | 107 | 107 | 107 |
| filter-effects | 101 | 94 | 106 |
| compositing | 2 | 2 | 2 |
| css-logical | 1 | 1 | 5 |
| css-content | 1 | 1 | 2 |
| css-multicol | 4 | 4 | 4 |
| css-break | 24 | 24 | 27 |
| css-color | 30 | 30 | 30 |
| css-backgrounds | 74 | 74 | 80 |
| css-transforms | 2 | 2 | 2 |
| css-writing-modes | 17 | 17 | 27 |
| css-pseudo | 1 | 1 | 1 |
| css-borders | 4 | 4 | 5 |
| css-ruby | 29 | 28 | 100 |
| css-text | 15 | 15 | 35 |
| css-inline | 10 | 10 | 11 |
| css-values | 36 | 36 | 46 |
| css-images | 6 | 6 | 7 |
| **Total** | **1612 (88.2%)** | **1559 (85.3%)** | **1828** |

PR CI checks each JS module against its floor in `tests/wpt-baselines/`. The scheduled Wasm job publishes a separate comparison. To repeat either run locally, build Wasm with `just build-wasm && just transpile-wasm`, then run `CRATER_WPT_BACKEND=js pnpm exec tsx scripts/wpt-runner.ts --all --workers 4` with `js` or `wasm`.

### DOM and Shadow DOM

The required DOM runner passed 9,276/9,276 DOM subtests, 172/172 curated Shadow DOM subtests and 20/20 SVG subtests on the same WPT revision.

### WebDriver BiDi

The ten CI quick-suite targets passed 153/153 subtests on 2026-12-01. They cover errors, session, browsing context and script. The browser and Playwright adapter suites passed 189/189 cases on 2026-12-02, including ruby parsing during navigation and fragment insertion. The strict profile can also be run locally.

```bash
pkf run wpt           # CSS + DOM + WebDriver BiDi
just wpt-webdriver-profile strict
```

### Layout (Taffy compatibility)

Crater's layout engine is a MoonBit port of [Taffy](https://github.com/DioxusLabs/taffy):

The current generated suite passes 1,029/1,030 cases. The remaining case is `taffy/bevy_issue_9530` (360 px vs 420 px expected). Run `just test-taffy` to reproduce.

### Visual regression vs Chromium

On 2026-12-02, 142 of the 145 WPT visual fixtures selected for CI met their pixel tolerance against Chromium 159. All 145 stayed within their saved regression limits. The three fixtures above tolerance cover one gradient and two backdrop filters. BiDi screenshots preserve the document element’s canvas color when body supplies the layout root. XHTML fixtures are opened as `application/xhtml+xml` in both browsers.

| Site | Diff | Status |
|---|---|---|
| example.com | 1.16% | PASS |
| info.cern.ch | 3.30% | PASS |
| www.google.com | 3.80% | PASS |
| news.ycombinator.com | 12.4% | WARN |
| en.wikipedia.org | 7.65% | WARN |

```bash
just vrt-url-native https://example.com
just vrt-url https://example.com --mask-text --mask-dynamic
just test-wpt-vrt
CRATER_PAINT_BACKEND=native just test-vrt
```

## WPT runner setup

```bash
npm run wpt:fetch-all  # Fetch all WPT tests
npm run wpt:run-all    # Run all enabled WPT tests
```

WPT target selection is configured in `wpt.json`. Browser WPT commands:

```bash
just wpt-dom-all
just wpt-webdriver-profile strict
just wpt-webdriver session
just wpt-webdriver browsing_context
just wpt-webdriver script
just wpt-webdriver input
just wpt-webdriver network
```

Optional external intrinsic providers for text/image:

```bash
CRATER_TEXT_MODULE=/abs/path/to/text-module.js \
CRATER_TEXT_FONT_PATH=/abs/path/to/font.ttf \
npx tsx scripts/wpt-runner.ts css-overflow

CRATER_IMAGE_MODULE=/abs/path/to/image-module.js \
npx tsx scripts/wpt-runner.ts css-contain
```

See the WPT CI Maintenance section below for shard balancing notes.

## Quality contracts (pkspec)

Crater's behavioural contracts live in `specs/crater.pkl` (pkspec). They link to the tests that exercise them, and CI fails if an approved scenario loses its implementation.

```bash
pkf run spec-check          # contracts are linked
pkf run spec-lint            # cross-references valid
pkf run spec-test            # executable smoke tests
pkspec spec --next  specs/crater.pkl specs/tasks.Test.pkl   # next-priority drafts
```

Open scenario draft work is tracked in GitHub issues; see the `enhancement` and `bug` labels for the active backlog.

## Performance

HTML parser benchmarks (Apple Silicon):

| Benchmark | Time |
|---|---|
| Simple HTML (100 elements) | ~27 µs |
| Large document (100 sections × 20 paragraphs) | ~5.2 ms |
| Attribute-heavy (200 elements, 6 attrs each) | ~390 µs |
| Table (100×20 cells) | ~990 µs |

```bash
moon bench -p html
```

## Layout module usage

For projects that just want the layout engine without the rest of the browser, the `crater-renderer` module exposes a minimal HTML → layout API:

```moonbit
// Parse HTML and render layout

///|
let html = "<div style=\"display: flex; width: 300px;\"><div style=\"flex: 1\">A</div><div style=\"flex: 2\">B</div></div>"

///|
let ctx = @renderer.RenderContext::default()

///|
let layout = @renderer.render(html, ctx)

// layout contains x, y, width, height for each element
```

## WPT CI Maintenance (Parallel Shards)

The CI workflow runs WPT compatibility checks with about 6 workers:

- `wpt-css`: 4 shards (`wpt-css (shard-1..4)`)
- `wpt-dom`: 1 job (`wpt-dom`, runs `--dom` and `--svg`)
- `wpt-webdriver`: 1 job (`wpt-webdriver`, runs 10 strict BiDi targets)

See the shard assignment in `.github/workflows/ci.yml` (`wpt-css-tests`, `wpt-dom-tests`, `wpt-webdriver-tests`).

Each run also publishes two summaries:

- `wpt-compat-summary`: compatibility totals/pass rate (`wpt-summary/wpt-compat-summary.md`)
- `ci-timing-summary`: queue/run bottlenecks by job and group (`ci-timing/summary.md`)

Use this checklist when maintaining shard balance:

1. Open the latest GitHub Actions run and check `ci-timing-summary`.
2. Compare `wpt-css (shard-*)` durations in "Slowest Jobs".
3. If one shard is consistently slower (roughly >10s), move modules between shard definitions in `.github/workflows/ci.yml`.
4. Keep each shard runtime close (current target is roughly 65-75s per CSS shard).
5. Verify compatibility totals from `wpt-compat-summary` are not regressing.

Optional local dry-run for summaries:

```bash
mkdir -p /tmp/wpt-reports
npx tsx scripts/wpt-runner.ts css-overflow css-grid css-tables --workers 4 --json /tmp/wpt-reports/wpt-css-shard-1.json
npx tsx scripts/wpt-dom-runner.ts --dom --json /tmp/wpt-reports/wpt-dom-dom.json
npx tsx scripts/wpt-dom-runner.ts --svg --json /tmp/wpt-reports/wpt-dom-svg.json
npx tsx scripts/wpt-webdriver-runner.ts --subset --json /tmp/wpt-reports/wpt-webdriver-strict.json
npx tsx scripts/wpt-ci-summary.ts --input /tmp/wpt-reports --json /tmp/wpt-summary.json --markdown /tmp/wpt-summary.md
```

When a compatibility improvement/regression should become the new baseline, update `tests/wpt-baseline.env` (used by `scripts/wpt-ci-summary.ts` for CSS baseline delta).

## Limitations

- **Font rendering** is approximate (monospace character sizing). Text-wrap parity with Chromium is an open scenario (#154).
- **Some DOM gaps** under active fix — see `bug.dom.*` scenarios in `specs/crater.pkl`.
- **No GPU-based painting** — the kagura native paint backend handles common output but isn't pixel-perfect against Chromium for complex content.

## Documentation

- [API Reference](docs/api.md)
- [Workspace Guide](docs/monorepo-workspace.md) — module layout, release policy
- [Browser support KPI](docs/browser-support-kpi.md) — detailed compatibility snapshot
- Design docs under `docs/superpowers/specs/`

## License

Apache-2.0. Layout engine derived from [Taffy](https://github.com/DioxusLabs/taffy) (MIT/Apache-2.0).
