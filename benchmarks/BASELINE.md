# Benchmark Baseline (2025-01-12)

## Summary

| Category | Benchmark | Time |
|----------|-----------|------|
| **Parse** | flat_100 | 40.31 µs |
| | flat_1000 | 417.59 µs |
| | large_5k | 1.01 ms |
| | scroll_1000 | 5.18 ms |
| **Render (Full)** | flat_100 | 422.73 µs |
| | flat_1000 | 5.14 ms |
| | flex_d5 | 2.52 ms |
| | flex_d6 | 7.94 ms |
| | grid_10x10 | 508.73 µs |
| | cards_24 | 1.29 ms |
| | dashboard_med | 1.22 ms |
| | large_2k5 | 9.56 ms |
| | large_5k | 21.27 ms |
| | scroll_500 | 34.08 ms |
| | scroll_1000 | 76.58 ms |
| **Layout Only** | flex_d5 | 123.59 µs |
| | grid_10x10 | 106.31 µs |
| | dashboard | 104.32 µs |
| | large_2k5 | 1.15 ms |
| **Paint Tree** | flat_100 | 5.53 µs |
| | dashboard | 4.62 µs |
| | large_2k5 | 30.66 µs |
| **Viewport Culling** | top | 5.22 µs |
| | middle | 0.01 µs |
| **Incremental Layout** | cached | 5.87 µs |
| | single_dirty | 26.84 µs |
| | full | 21.76 µs |

## Bottleneck Analysis

### Render Pipeline Breakdown (large_2k5)
- Parse: 404 µs
- Layout only: 1.15 ms
- Full render: 9.56 ms
- **Gap: ~8 ms** = CSS cascade/selector matching/style computation

### Key Observations

1. **CSS Processing is the biggest bottleneck**
   - Parse + Layout = ~1.5 ms
   - Full render = 9.56 ms
   - ~85% of time is CSS processing

2. **Nested Flexbox scales exponentially**
   - flex_d4: 718 µs
   - flex_d5: 2.52 ms (3.5x)
   - flex_d6: 7.94 ms (3.1x)

3. **Large scrollable lists are very slow**
   - scroll_200: 13.92 ms
   - scroll_500: 34.08 ms (2.4x)
   - scroll_1000: 76.58 ms (2.2x)

4. **Viewport culling is extremely fast**
   - Most nodes culled: 0.01 µs
   - Very efficient for scroll rendering

5. **Incremental layout cache is effective**
   - Cached: 5.87 µs vs Full: 21.76 µs (3.7x faster)

## Optimization Priorities

1. **CSS Cascade/Selector Matching** - Highest impact
2. **Style Computation** - Part of CSS pipeline
3. **Nested Flexbox Layout** - Exponential scaling
4. **HTML Parser** - Large documents

## Run Command
```bash
moon bench -p bench
```

## Regression Check (2026-02-28)

Compared current HEAD (`a14526d`) with pre-`display:contents` table fix commit (`1d6d0c1`)
using repeated `--release` runs and median values.

Command examples:
```bash
moon bench -p bench -f render_bench.mbt --release -i 4-8
moon bench -p bench -f render_bench.mbt --release -i 9-11
moon bench -p bench -f render_bench.mbt --release -i 22-24
```

| Benchmark | base median | current median | delta |
|-----------|-------------|----------------|-------|
| render_nest_50 | 400.51 µs | 398.87 µs | -0.4% |
| render_flex_row_50 | 510.71 µs | 511.79 µs | +0.2% |
| render_flex_col_100 | 1.25 ms | 1.27 ms | +1.6% |
| render_flex_wrap | 1.18 ms | 1.26 ms | +6.8% |
| render_flex_d5 | 4.57 ms | 4.84 ms | +5.9% |
| render_flex_d6 | 14.51 ms | 14.79 ms | +1.9% |
| render_table_30x6 | 2.30 ms | 2.20 ms | -4.3% |
| render_table_50x8 | 5.17 ms | 4.91 ms | -5.0% |

Conclusion: no high-confidence performance regression found in the current changes.

## Font Cascade Ordering Refactor (2026-03-10)

Measured on the same machine with immediate before/after `--release` runs.

Command:
```bash
moon -C benchmarks bench -p mizchi/crater-benchmarks -f optimization_bench.mbt --target js --release
```

Context:
- `font` / `font-size` / `line-height` は source order を守る必要がある
- 直前の実装では各要素ごとに 3 要素配列を作って `sort_by` していた
- 今回は固定 3 スロットの手動選択に置き換えて、割り当てと sort を除去した

| Benchmark | before | after | delta |
|-----------|--------|-------|-------|
| apply_single | 1.51 µs | 1.36 µs | -9.9% |
| apply_multi_reuse | 4.80 µs | 4.05 µs | -15.6% |
| apply_multi_new | 5.52 µs | 5.12 µs | -7.2% |
| pipeline_current | 1.16 ms | 1.02 ms | -12.1% |

Notes:
- `pipeline_current` は stylesheet を含む end-to-end の小さい render benchmark で、今回の変更経路に近い
- `render_bench.mbt` の full render 系は run-to-run variance が大きく、この 1 回の比較では高信頼な差分を断言しにくい
- よって今回の改善確認は `optimization_bench.mbt` を主指標にする

## Direct Cascade Winner Update (2026-03-10)

Command:
```bash
moon -C benchmarks bench -p mizchi/crater-benchmarks -f optimization_bench.mbt --target js --release
```

Context:
- 直前の `cascade()` は property ごとに `Array[Declaration]` を作ってから winner を再走査していた
- 今回は `result.values` に対して declaration を 1 回ずつ流し、既存 winner と直接比較して更新する形に変更した
- 目的は property grouping 用の中間配列を消すこと

| Benchmark | before | after | delta |
|-----------|--------|-------|-------|
| cascade_decl_200 | 14.34 µs | 12.74 µs | -11.2% |

Notes:
- `css-flexbox` WPT 全件はこの変更後も `289 / 289 passed`
- `pipeline_current` は run-to-run variance が大きく、この変更単体の影響判定には使っていない

## CascadedValues Direct Iteration (2026-03-10)

Command:
```bash
moon -C benchmarks bench -p mizchi/crater-benchmarks -f optimization_bench.mbt --target js --release
```

Context:
- `compute()` / `compute_with_vars()` / renderer の残り property 適用で、`properties()` によるキー配列生成と `get()` / `get_value()` の二度引きが入っていた
- `CascadedValues::each()` を追加して declaration を直接流す形に変更した
- custom properties の収集と通常 property 適用の両方でこの経路を使う

| Benchmark | before | after | delta |
|-----------|--------|-------|-------|
| compute_with_vars_mixed | 16.28 µs | 11.47 µs | -29.5% |
| pipeline_current | 608.44 µs | 521.48 µs | -14.3% |

Notes:
- `css-flexbox` WPT 全件はこの変更後も `289 / 289 passed`
- `cascade_decl_200` は run-to-run variance が大きかったため、この改善の主指標には使っていない

## Direct Cascade Path (2026-03-10)

Commands:
```bash
moon -C benchmarks bench -p mizchi/crater-benchmarks -f cascade_index_bench.mbt --target js --release
moon -C benchmarks bench -p mizchi/crater-benchmarks -f optimization_bench.mbt --target js --release
```

Context:
- `cascade_element_with_media()` / `cascade_element_indexed()` が
  `match -> RuleMatch -> adjusted decl arrays -> cascade`
  の多段 alloc になっていた
- match した declaration をその場で winner 更新する経路に変えて、中間 `RuleMatch` / declaration 配列を外した

| Benchmark | before | after | delta |
|-----------|--------|-------|-------|
| cascade_non_idx | 1.09 ms | 766.59 µs | -29.7% |
| cascade_indexed | 1.50 ms | 1.23 ms | -18.0% |
| compute_with_vars_mixed | 13.24 µs | 11.34 µs | -14.4% |

Notes:
- `css-flexbox` WPT 全件はこの変更後も `289 / 289 passed`
- selector matching 単体よりも、cascade の中間配列削減に効いた

## Single-Key Selector Index (2026-03-10)

Commands:
```bash
moon -C benchmarks bench -p mizchi/crater-benchmarks -f cascade_index_bench.mbt --target js --release
moon -C benchmarks bench -p mizchi/crater-benchmarks -f optimization_bench.mbt --target js --release
```

Context:
- 直前の `SelectorIndex` は 1 rule を複数 bucket に入れていて、
  `get_candidates()` 側で `seen` map による dedupe が必要だった
- これを `ID > class > tag > universal` の single-key index に変更して、
  candidate 収集時の hash-based dedupe を削除した
- compound selector は最初の class 1 つを key にして recall を維持する

| Benchmark | before | after | delta |
|-----------|--------|-------|-------|
| match_indexed_100 | 6.82 µs | 3.77 µs | -44.7% |
| match_indexed_500 | 34.39 µs | 22.63 µs | -34.2% |
| match_indexed_1000 | 74.36 µs | 49.98 µs | -32.8% |
| cascade_indexed | 1.23 ms | 762.63 µs | -38.0% |
| match_idx_real | 0.64 µs | 0.38 µs | -40.6% |
| match_idx_100 | 0.69 µs | 0.35 µs | -49.3% |

Notes:
- `css-flexbox` WPT 全件はこの変更後も `289 / 289 passed`
- synthetic bench では indexed path が non-indexed にかなり近づき、1000-rule ではほぼ同等まで縮んだ

## GitHub Real URL VRT Phase Benchmarks (2026-05-09)

Commands:
```bash
moon -C benchmarks bench -p mizchi/crater-benchmarks -f vrt_api_bench.mbt --target js --release -i 13-21
pnpm exec tsx scripts/vrt-bench.ts --group all --json /tmp/crater-vrt-bench-prepared-css-all.json --markdown /tmp/crater-vrt-bench-prepared-css-all.md
```

Context:
- GitHub profile snapshot fixture (`benchmarks/fixtures/github_mizchi.html`) and the checked-in GitHub CSS bundle are used as a real URL proxy.
- The hot-path benchmarks warm `renderer`'s external CSS bundle cache before the measured loop.
- Prepared CSS handle benchmarks pass the parsed/indexed CSS bundle directly, avoiding per-render cache key construction.

| Benchmark | mean | note |
|-----------|------|------|
| `vrt_phase_parse_github_real_url_fixture` | 7.42 ms | 211 KB HTML parse |
| `vrt_phase_parse_github_external_css_bundle` | 36.37 ms | 831 KB CSS cold parse/index input |
| `vrt_phase_prepare_github_external_css_hot` | 1.99 ms | cached external CSS bundle, still builds array cache key |
| `vrt_phase_prepare_github_prepared_css_handle` | 191.71 µs | prepared CSS handle, pre-parsed HTML |
| `vrt_phase_node_layout_github_external_css_hot` | 2.37 ms | cached CSS + node/layout, array API |
| `vrt_phase_node_layout_github_prepared_css_handle` | 524.65 µs | prepared CSS handle + node/layout |
| `vrt_render_paint_tree_github_external_css_hot` | 3.90 ms | cached CSS + node/layout + paint tree, high variance |
| `vrt_render_paint_tree_github_prepared_css_handle` | 437.03 µs | prepared CSS handle + node/layout + paint tree |

Notes:
- The expensive part is still the first CSS parse/index build.
- Repeated component/URL VRT should prepare the CSS bundle once with `prepare_external_css()` and reuse the returned handle. In this fixture, that cuts repeated prepare from ~2 ms to ~0.2 ms and node/layout from ~2.4 ms to ~0.5 ms.

---

# Optimization Results (2025-01-12)

## Direct Property Application Optimization

### Problem
`apply_css_property_with_viewport` was creating a CSS string (`property + ": " + value`) and parsing it for each property application, causing significant overhead.

### Solution
Added `apply_property_direct` function that directly applies CSS properties to existing styles without string parsing.

### Results Comparison

| Benchmark | Before | After | Improvement |
|-----------|--------|-------|-------------|
| **Render (Full)** | | | |
| flat_100 | 422.73 µs | 309.41 µs | **-27%** |
| flat_1000 | 5.14 ms | 4.38 ms | **-15%** |
| flex_d5 | 2.52 ms | 1.84 ms | **-27%** |
| flex_d6 | 7.94 ms | 5.51 ms | **-31%** |
| grid_10x10 | 508.73 µs | 386.19 µs | **-24%** |
| cards_24 | 1.29 ms | 1.01 ms | **-22%** |
| dashboard_med | 1.22 ms | 937.60 µs | **-23%** |
| large_2k5 | 9.56 ms | 7.92 ms | **-17%** |
| large_5k | 21.27 ms | 20.33 ms | **-4%** |
| scroll_500 | 34.08 ms | 22.63 ms | **-34%** |
| scroll_1000 | 76.58 ms | 45.47 ms | **-41%** |

### Pipeline Phase Analysis (100 elements)

| Phase | Before | After | Improvement |
|-------|--------|-------|-------------|
| Parse only | 35.65 µs | 36.85 µs | ~same |
| Style computation | 337 µs | 241 µs | **-28%** |
| Layout only | 37.12 µs | 38.86 µs | ~same |
| Full render | 432.00 µs | 311.07 µs | **-28%** |

### Key Findings

1. **Style computation was 78% of render time** - now reduced to ~70%
2. **Scroll rendering improved most** - 34-41% faster
3. **Nested flexbox improved significantly** - 27-31% faster
4. **Very large layouts see smaller gains** - dominated by layout computation

### Files Changed
- `css/computed/compute.mbt`: Added `StyleBuilder::from_style` and `apply_property_direct`
- `renderer/renderer.mbt`: Updated `apply_css_property` and `apply_css_property_with_viewport` to use direct application

---

## Selector Index Optimization (2025-01-12)

### Problem
`cascade_element_with_media` iterates through ALL rules in a stylesheet for EACH element, resulting in O(n*m) complexity where n=elements and m=rules.

### Solution
Added `IndexedStylesheet` that pre-indexes rules by ID, class, and tag name for O(1) candidate lookup. Only candidate rules are checked for full selector matching.

### Selector Matching Results (optimization_bench)

| Stylesheet Size | Non-indexed | Indexed | Improvement |
|-----------------|-------------|---------|-------------|
| 28 rules (realistic) | 0.20 µs | 0.18 µs | **-10%** |
| 100 rules (large) | 1.06 µs | 0.16 µs | **-85%** |

### Full Render Results

| Benchmark | Before (Direct) | After (Indexed) | Change |
|-----------|-----------------|-----------------|--------|
| flex_d5 | 1.84 ms | 1.59 ms | **-14%** |
| flex_d6 | 5.51 ms | 5.44 ms | -1% |
| cards_24 | 1.01 ms | 907.15 µs | **-10%** |
| large_5k | 20.33 ms | 18.17 ms | **-11%** |

Note: Most benchmarks use inline styles only (no stylesheet), so selector indexing provides no benefit there. For pages with CSS stylesheets, especially larger ones, the improvement is significant.

### Key Findings

1. **85% faster selector matching for 100+ rule stylesheets**
2. **10-14% improvement for pages with CSS stylesheets**
3. **Minimal overhead for inline-style-only pages**
4. **Index build time is negligible compared to matching savings**

### Files Changed
- `css/cascade/index.mbt`: Already had `IndexedStylesheet` and `SelectorIndex`
- `renderer/renderer.mbt`: Added `compute_element_style_indexed`, updated entry points to build and use indexed stylesheets

---

## Real-World Benchmark: GitHub Profile Page (2025-01-12)

### Test Data
- **HTML**: github.com/mizchi profile page (206 KB)
- **CSS Total**: 812 KB (~7800 rules)
  - Primer CSS: 347 KB
  - Global CSS: 300 KB
  - Main CSS: 154 KB
  - Profile CSS: 11 KB

### Results

| Scenario | Time | Notes |
|----------|------|-------|
| HTML only | 2.63 ms | Inline styles only |
| + Profile CSS (100 rules) | 2.59 ms | Minimal impact |
| + All CSS (7800 rules) | 9.31 ms | 3.6x slowdown |
| Reference: Simple 100-elem list | 1.09 ms | Baseline |
| Medium CSS (50 classes, 100 elem) | 1.28 ms | - |

### Selector Index Effectiveness

- Rule count increase: 100 → 7800 (**78x more rules**)
- Actual slowdown: **3.6x** (with indexing)
- Expected slowdown without indexing: **78x** (linear O(n*m))
- **Achieved: ~22x faster than linear scaling**

### Analysis

1. **GitHub profile page renders in under 10ms** with full CSS
2. **Selector indexing scales sub-linearly** with rule count
3. **HTML parsing dominates** when CSS rules are minimal
4. **CSS cascade becomes dominant** only with very large stylesheets

### Benchmark Script
```bash
node --experimental-strip-types tools/bench-github.ts
```

---

## Flex Layout Hot Path (2026-03-10)

### Problem
`scrollable_list()` の各行は `nowrap` な row flex だが、simple leaf の intrinsic 計算と baseline 計算が常に full path を通っていた。`align-items: center` の行でも baseline を前計算し、空 leaf box でも毎回詳細な intrinsic 分岐を踏んでいた。

### Solution
- `layout/flex/flex.mbt`
  - simple leaf box の max-content 計算を fast path 化
  - `make_flex_intrinsic_probe()` で style が変わらない場合は元の node を再利用
  - baseline は `align-items` / `align-self` が `baseline` の item にだけ計算
- `benchmarks/render_bench.mbt`
  - `layout_only_scroll_500` を追加

### Results Comparison

| Benchmark | Before | After | Improvement |
|-----------|--------|-------|-------------|
| `layout_only_scroll_500` | 10.51 ms | 8.32 ms | **-20.8%** |
| `layout_only_large` | 52.19 ms | 40.63 ms | **-22.1%** |
| `render_scroll_500` | 141.79 ms | 103.24 ms | **-27.2%** |

Note: `render_scroll_500` は run-to-run variance が大きいので、評価の主指標は `layout_only_scroll_500` を使う。

---

## Large Layout Split And Grid Block Height Fast Path (2026-03-10)

### Problem
`layout_only_large` を shell / section header / cards に分解すると、grid shell 自体は軽く、card subtree の intrinsic height 計算が支配的だった。`grid.calculate_item_intrinsic_sizes()` は `display:block` item の auto height で `@block.compute()` を 2 回呼んでおり、skeleton card のような単純 block flow でも full block layout を踏んでいた。

### Benchmark Split

| Benchmark | Time |
|-----------|------|
| `layout_only_large_shell` | 69.16 µs |
| `layout_only_large_headers` | 205.07 µs |
| `layout_only_large_simple_cards` | 834.75 µs |
| `layout_only_large` | 67.20 ms |

`simple_cards` が 1ms 未満なので、重いのは grid placement ではなく card subtree の中身。

### Solution
- `benchmarks/render_bench.mbt`
  - `layout_only_large_shell`
  - `layout_only_large_headers`
  - `layout_only_large_simple_cards`
  - `layout_only_scroll_1k`
- `layout/grid/grid.mbt`
  - 単純な static block flow に限定して intrinsic height fast path を追加
  - inline / replaced / `%height` / non-static / non-block-or-flex descendants は対象外にして full block layout へ fallback
- `layout/grid/grid_test.mbt`
  - card-like grid item の intrinsic height 回帰 test を追加

### Results Comparison

| Benchmark | Before | After | Improvement |
|-----------|--------|-------|-------------|
| `layout_only_large` | 67.20 ms | 34.21 ms | **-49.1%** |
| `layout_only_large_simple_cards` | 834.75 µs | 727.87 µs | **-12.8%** |
| `layout_only_large_headers` | 205.07 µs | 187.70 µs | -8.5% |
| `layout_only_large_shell` | 69.16 µs | 68.00 µs | ~same |

### Notes

- `css-grid` のうち `grid-in-table-cell-with-img.html`, `grid-item-percentage-quirk-001.html`, `grid-item-percentage-quirk-002.html` は、`b7c3908` の clean worktree でも同じ失敗を再現したので今回の変更による regression ではない。
- `layout_only_scroll_1k` は今回の最適化対象外で run-to-run variance もあるため、比較指標には使わず現値 `29.87 ms` を baseline として記録する。

---

## Large Layout Card Body Width Fast Path (2026-03-10)

### Problem
height 側を落とした後も、`layout_only_large_card_body` が `33.27 ms` と重く、残りの大半が block item の intrinsic width 計算に残っていた。`grid.calculate_item_intrinsic_sizes()` の block width 分岐は、単純な static block flow でも `@block.compute()` を min/max の 2 回呼んでいた。

### Solution
- `benchmarks/render_bench.mbt`
  - `layout_only_large_card_body` を追加
- `layout/grid/grid.mbt`
  - 単純な static block flow に限定した intrinsic width fast path を追加
  - descendant は `block` / `flex` のみ許可
  - replaced / abspos / float / vertical writing-mode は full block layout に fallback
- `layout/grid/grid_test.mbt`
  - `grid_fit_content_block_item_with_flex_child_uses_intrinsic_width`

### Results Comparison

| Benchmark | Before | After | Improvement |
|-----------|--------|-------|-------------|
| `layout_only_large` | 35.39 ms | 7.64 ms | **-78.4%** |
| `layout_only_large_card_body` | 33.27 ms | 6.89 ms | **-79.3%** |
| `layout_only_large_simple_cards` | 910.27 µs | 638.93 µs | **-29.8%** |
| `layout_only_large_shell` | 68.23 µs | 57.89 µs | -15.2% |

### Notes

- `layout_only_large` と `layout_only_large_card_body` がほぼ同じ水準まで落ちたので、large layout の支配コストだった card body intrinsic width は大きく削れた。
- `css-grid` の結果は引き続き `30 / 33` で、既知の 3 failure は変化なし。

---

## Flex Footer Intrinsic Height Fast Path (2026-03-10)

### Problem
width 側を落とした後も、`layout_only_large_card_footer_body` が `9.96 ms` と依然重かった。`grid` の block fast path から辿る flex child 高さ計算で、単純な row footer に対して `@flex.compute()` を min/max の 2 回呼んでいた。

### Solution
- `benchmarks/render_bench.mbt`
  - `layout_only_large_card_text_body`
  - `layout_only_large_card_footer_body`
- `layout/grid/grid.mbt`
  - 単純な `nowrap` row flex に限定した intrinsic height fast path を追加
  - baseline alignment / non-static / float / vertical writing-mode は fallback
- `layout/grid/grid_test.mbt`
  - `grid_auto_row_block_item_with_simple_flex_child_keeps_intrinsic_height`

### Results Comparison

| Benchmark | Before | After | Improvement |
|-----------|--------|-------|-------------|
| `render_large_2k5` | 40.45 ms | 23.19 ms | **-42.7%** |
| `layout_only_large` | 15.13 ms | 5.65 ms | **-62.7%** |
| `layout_only_large_card_body` | 10.27 ms | 4.61 ms | **-55.1%** |
| `layout_only_large_card_text_body` | 4.25 ms | 2.78 ms | **-34.6%** |
| `layout_only_large_card_footer_body` | 9.96 ms | 3.41 ms | **-65.8%** |
| `pipeline_current` | 1.05 ms | 470.67 µs | **-55.2%** |

### Notes

- `card_footer_body` が `9.96 ms -> 3.41 ms` まで落ちたので、footer flex intrinsic 高さは大きく削れた。
- 現在は `card_text_body 2.78 ms` と `card_footer_body 3.41 ms` が近く、残りの card body コストは text/block 側と footer 側に大きく偏っていない。
- `css-grid` は引き続き `30 / 33` で既知の 3 failure のみ。

---

## Renderer Inline Style Cache For Repeated Trees (2026-03-10)

### Problem
`layout_only_large` はかなり落ちた一方で、full render の large case では node tree 構築と inline style 適用のコストがまだ残っていた。`large_website(...)` は同じ inline style を大量に繰り返すので、stylesheet なし・既定継承だけのケースでは毎回同じ computed style を作り直していた。

### Solution
- `renderer/renderer.mbt`
  - stylesheet cascade が無い
  - CSS variable が空
  - 継承コンテキストが既定値
  - root/viewport/tag/inline css が同じ
  という保守的な条件に限って inline-only computed style cache を追加
- `renderer/renderer_test.mbt`
  - 継承 `font-size` が異なる場合に cache を誤再利用しない回帰 test を追加
- `benchmarks/render_bench.mbt`
  - `node_only_large_2k5` benchmark を追加

### Results Comparison

| Benchmark | Before | After | Improvement |
|-----------|--------|-------|-------------|
| `render_large_2k5` | 23.19 ms | 15.39 ms | **-33.6%** |
| `node_only_large_2k5` | - | 7.03 ms | new |
| `render_large_1k` | - | 5.21 ms | snapshot |
| `render_large_5k` | - | 42.29 ms | snapshot |

### Notes

- `render_large_2k5` は variance が大きく、別 run では `13.30 ms .. 52.27 ms` まで振れた。large full-render の継続監視は `node_only_large_2k5` を主指標にする。
- `pipeline_current` は今回の変更で安定して改善したとは言い切れず、large repeated tree 専用の最適化として扱う。
- 回帰確認:
  - `repeated inline styles do not reuse default cache across inherited font sizes` は pass
  - `css-flexbox` は `289 / 289`
  - `css-grid` は `30 / 33` で既知の 3 failure のまま

---

## No-Stylesheet Selector Fast Path (2026-03-10)

### Problem
large inline-only tree では stylesheet が 0 件でも、renderer は各 element について selector metadata をフル構築し、`style` 属性まで selector 側に積んでいた。さらに pseudo / counter 解決も毎回空振りで呼んでいたため、`node_only_large_2k5` に無駄な前処理が残っていた。

### Solution
- `renderer/renderer.mbt`
  - stylesheet が空のときは minimal selector を使う
  - id / class / attribute の selector metadata を構築しない
  - pseudo / counter 解決を丸ごと skip する
  - `collect_inline_content()` の generated pseudo 判定でも selector 構築を避ける
- `benchmarks/render_bench.mbt`
  - `node_build_large_2k5` を追加

### Results Comparison

| Benchmark | Before | After | Improvement |
|-----------|--------|-------|-------------|
| `render_large_2k5` | 15.39 ms | 12.60 ms | **-18.1%** |
| `node_only_large_2k5` | 7.03 ms | 5.21 ms | **-25.9%** |
| `parse_large_2k5` | - | 1.17 ms | snapshot |
| `node_build_large_2k5` | - | 6.44 ms | new |

### Notes

- `node_build_large_2k5` は cache warm-up 影響で variance が大きく、`3.95 ms .. 11.29 ms` に振れた。継続監視は引き続き `node_only_large_2k5` を主指標にする。
- `parse_large_2k5` が `1.17 ms` なので、`node_only_large_2k5` の残りは主に style/node build 側にある。
- 回帰確認:
  - `render_to_node applies margin-trim from stylesheet` は pass
  - `repeated inline styles do not reuse default cache across inherited font sizes` は pass
  - `css-flexbox` は `289 / 289`
  - `css-grid` は `30 / 33` で既知の 3 failure のまま

---

## No-Stylesheet Counter And Owner Bookkeeping Elision (2026-03-10)

### Problem
minimal selector fast path を入れた後も、no-stylesheet tree では child traversal ごとに counter map copy、`owner_id` 文字列連結、sibling count 集計が残っていた。inline-only tree では counters/pseudo を使わないので、この bookkeeping はほぼ無意味だった。

### Solution
- `renderer/renderer.mbt`
  - stylesheet が空のときは counter state copy をしない
  - `owner_id + "/n"` の連結をしない
  - child sibling count 集計を skip
  - child selector は parent だけ持つ minimal form に寄せる
  - `has_display_contents()` でも cached display 判定を使う

### Results Comparison

| Benchmark | Before | After | Improvement |
|-----------|--------|-------|-------------|
| `node_build_large_2k5` | 6.44 ms | 3.01 ms | **-53.3%** |
| `node_only_large_2k5` | 5.21 ms | 5.16 ms | ~same (variance large) |
| `render_large_2k5` | 12.60 ms | 14.89 ms | variance |

### Notes

- `node_build_large_2k5` は `2.64 ms .. 3.50 ms` と比較的安定して改善した。
- `node_only_large_2k5` と `render_large_2k5` は cache warm-up と run variance が大きく、今回の評価主指標には使っていない。
- 回帰確認:
  - `repeated inline styles do not reuse default cache across inherited font sizes` は pass
  - `render_to_node applies margin-trim from stylesheet` は pass
  - `css-flexbox` は `289 / 289`
  - `css-grid` は `30 / 33` で既知の 3 failure のまま

---

## Simple Block Stack Layout Fast Path (2026-03-10)

### Problem
`layout_only_large_card_text_body` は card 内の `padding:12px` wrapper と単一 child wrapper が大量に並ぶ構造なのに、毎回 general block-flow path を通っていた。float, abs, multicol, inline run, `layout_map` などの bookkeeping が不要なケースでも同じ処理を踏むため、text/body 側の layout cost が残っていた。

### Solution
- `layout/block/block.mbt`
  - horizontal + definite sizing
  - in-flow static block/flow-root child のみ
  - auto margin / special `justify-self` / float / abs/fixed / multicol / mixed inline なし
  - parent が `padding` or `border` を持つ、または single-child wrapper
  の場合だけ simple block-stack path を追加
  - margin collapse の挙動は維持しつつ、`layout_map` と out-of-flow bookkeeping を通さずに child を直列配置する
- `layout/block/block_test.mbt`
  - `block_card_like_nested_body_stacks_simple_block_children` を追加

### Results Comparison

| Benchmark | Before | After | Improvement |
|-----------|--------|-------|-------------|
| `layout_only_large_card_text_body` | 1.69 ms | 1.17 ms | **-30.8%** |
| `layout_only_large` | 5.65 ms | 2.40 ms | **-57.5%** |
| `render_large_2k5` | - | 6.25 ms | snapshot |

### Notes

- full render は renderer 側 cache の warm/cold で振れやすいので、今回の主指標は `layout_only_large_card_text_body` と `layout_only_large` に置く。
- `moon test src/layout/block/block_test.mbt --target js` の 7 failure は今回の回帰ではなく、`71eefab` の clean worktree でも同じ結果を確認済み。
- 回帰確認:
  - `block_card_like_nested_body_stacks_simple_block_children` は pass
  - `css-flexbox` は `289 / 289`
  - `css-grid` は `30 / 33` で既知の 3 failure のまま

---

## Simple Row Space-Between Fixed-Leaf Flex Fast Path (2026-03-10)

### Problem
`layout_only_large_card_footer_body` の footer は `display:flex; justify-content:space-between` で、direct child は固定サイズの leaf 2 個だけだった。それでも通常の flex item 構築、line 計算、space distribution を毎回フルで通るため、footer 側の cost がまだ残っていた。

### Solution
- `/Users/mz/ghq/github.com/mizchi/crater/src/layout/flex/flex.mbt`
  - `row + nowrap + space-between + direct fixed-size leaf children + zero margin/padding/border`
    に限定した narrow fast path を追加
  - `display: contents` 展開、flex-grow、order、auto margin、baseline などが入る場合は従来 path に fallback
- `/Users/mz/ghq/github.com/mizchi/crater/src/layout/flex/flex_test.mbt`
  - `flex_row_space_between_fixed_leaf_children_fast_path_shape` を追加

### Results Comparison

| Benchmark | Before | After | Improvement |
|-----------|--------|-------|-------------|
| `layout_only_large_card_footer_body` | 1.53 ms | 1.28 ms | **-16.3%** |
| `layout_only_large` | 2.40 ms | 2.39 ms | ~same |
| `render_large_2k5` | 6.25 ms | 5.53 ms | **-11.5%** |

### Notes

- footer 単体には明確に効いたが、`layout_only_large` 全体では text/body 側がまだ支配的なので改善幅は小さい。
- 回帰確認:
  - `flex_row_space_between_fixed_leaf_children_fast_path_shape` は pass
  - `flex_justify_space_between` は pass
  - `css-flexbox` は `289 / 289`
  - `css-grid` は `30 / 33` で既知の 3 failure のまま

---

## Empty Block Leaf Fixed-Height Fast Path (2026-03-10)

### Problem
`layout_only_large_card_text_body` の card body には、`children: []` で `height` が確定している block leaf が大量に並ぶ。`compute_nested()` には leaf fast path がある一方、通常の block layout 本体では measure 付き leaf しか早期 return しておらず、空の block leaf でも一般の block-flow 処理まで入っていた。

### Solution
- `/Users/mz/ghq/github.com/mizchi/crater/src/layout/block/block.mbt`
  - `empty static block/flow-root + definite height + no min/max + no auto margin`
    に限定した narrow fast path を追加
  - `width` は `auto | length | percent` のみ許可し、`padding` / `border` / `box-sizing` を反映
  - `aspect-ratio`、containment、vertical writing、measure/text leaf、複雑な constraint は従来 path に fallback
- `/Users/mz/ghq/github.com/mizchi/crater/src/layout/block/block_test.mbt`
  - `block_leaf_fixed_height_percent_width_keeps_box_model` を追加

### Results Comparison

| Benchmark | Before | After | Improvement |
|-----------|--------|-------|-------------|
| `layout_only_large_card_text_body` | 1.33 ms | 957.15 µs | **-28.0%** |
| `layout_only_large_card_body` | 1.93 ms | 1.56 ms | **-19.2%** |
| `layout_only_large_card_footer_body` | 1.23 ms | 1.22 ms | ~same |
| `layout_only_large` | 2.15 ms | 2.15 ms | variance |

### Notes

- `text_body` には明確に効いたが、`layout_only_large` 全体では grid shell や他 subtree の揺れに埋もれて横ばいに見える。
- 一度試した broad leaf fast path は `footer_body` を悪化させたため不採用にし、この narrow 版だけを残した。
- 回帰確認:
  - `block_leaf_fixed_height_percent_width_keeps_box_model` は pass
  - `block_card_like_nested_body_stacks_simple_block_children` は pass
  - `css-flexbox` は `289 / 289`
  - `css-grid` は `30 / 33` で既知の 3 failure のまま

---

## Skip Redundant Child Counter Style Compute (2026-03-10)

### Problem
`render_to_node_with_document()` の no-stylesheet tree では、child loop 内で counter 用の `child_style_for_counter` を毎回計算していた。ただし stylesheet が空のとき counter/pseudo 解決は無効なので、この style は使われず、その直後の recursion で同じ child style をもう一度計算していた。

### Solution
- `/Users/mz/ghq/github.com/mizchi/crater/src/renderer/renderer.mbt`
  - stylesheet が空のときは child loop 内の `compute_element_style_indexed()` を完全に skip
  - `compute_element_own_counters()` と `prev_sibling_counters` 更新も stylesheet 有効時だけ実行
  - 挙動は変えず、no-stylesheet tree の child style 二重計算だけを除去

### Results Comparison

| Benchmark | Before | After | Improvement |
|-----------|--------|-------|-------------|
| `node_build_large_2k5` | 1.28 ms | 1.01 ms | **-21.1%** |
| `node_only_large_2k5` | 2.08 ms | 1.69 ms | **-18.8%** |
| `render_large_2k5` | 5.53 ms | 4.27 ms | **-22.8%** |

### Notes

- large tree では no-stylesheet path が大半なので、そのまま `render_large_2k5` にも効いている。
- stylesheet ありの経路は条件分岐の外へ出していないので、counter/pseudo 挙動は維持される。
- 回帰確認:
  - `repeated inline styles do not reuse default cache across inherited font sizes` は pass
  - `render_to_node applies margin-trim from stylesheet` は pass
  - `css-flexbox` は `289 / 289`
  - `css-grid` は `30 / 33` で既知の 3 failure のまま

---

## Inline-Only Style Cache Without CSS Copy Key (2026-03-10)

### Problem
inline-only style cache は lookup ごとに `tag|root|viewport|inline_css` の 1 本キーを生成していた。大きい tree では `style=""` の長い文字列を毎回 `StringBuilder` で連結していて、cache hit 自体はしていても key 生成のコピーが残っていた。

### Solution
- `/Users/mz/ghq/github.com/mizchi/crater/src/renderer/renderer.mbt`
  - inline-only style cache を `Map[inline_css, Map[variant_key, Style]]` に変更
  - outer key は元の `inline_css` をそのまま使い、inner key は `tag|root|viewport` だけの短い variant key に変更
  - cache の保守的な適用条件
    - stylesheet なし
    - css var なし
    - inherited inline context が default
    はそのまま維持

### Results Comparison

| Benchmark | Before | After | Improvement |
|-----------|--------|-------|-------------|
| `node_build_large_2k5` | 1.01 ms | 997.07 µs | **-1.3%** |
| `node_only_large_2k5` | 1.69 ms | 1.73 ms | variance |
| `render_large_2k5` | 4.27 ms | 4.04 ms | **-5.4%** |

### Notes

- `node_build_large_2k5` は `969.24 µs .. 1.05 ms` で比較的安定して改善した。
- `node_only_large_2k5` は parse/warm-up を含むので差分は小さく、主指標にはしない。
- 途中で `collect_inline_content()` の no-stylesheet fast path も試したが、pre-scan コストで悪化したので採用していない。
- 回帰確認:
  - `repeated inline styles do not reuse default cache across inherited font sizes` は pass
  - `render_to_node applies margin-trim from stylesheet` は pass
  - `css-flexbox` は `289 / 289`
  - `css-grid` は `30 / 33` で既知の 3 failure のまま

---

## Static Snapshot VRT Trim Bench (2026-05-20)

### Problem
large no-script real-world snapshots can bypass runtime DOM setup, but they still need to keep the first viewport content small enough for direct MoonBit render. The previous static main excerpt was 35k chars; `mdn-wasm-text` remained layout-bound.

### Command

```bash
moon -C benchmarks bench -p mizchi/crater-benchmarks -f static_snapshot_bench.mbt --target js --release
```

### Results

| Benchmark | Mean |
|-----------|------|
| `static_snapshot_parse_mdn_full_snapshot` | 9.23 ms |
| `static_snapshot_parse_mdn_trimmed_viewport` | 3.42 ms |
| `static_snapshot_prepare_mdn_trimmed_viewport` | 3.70 ms |
| `static_snapshot_node_build_mdn_trimmed_viewport` | 46.58 ms |
| `static_snapshot_layout_mdn_trimmed_viewport` | 533.83 ms |
| `static_snapshot_render_mdn_trimmed_viewport` | 615.84 ms |

### Notes

- `CRATER_VRT_STATIC_HTML_MAIN_BUDGET` defaults to 4000 chars. This keeps the direct static VRT path materially faster while preserving an env override for wider first-viewport content.
- The same `mdn-wasm-text` VRT passes with `capturePaintData: node_layout=2127ms ... total=2216ms`; the browser path includes glyph/raster work and remains slower than the pure `moon bench` render phase.

### O(n^2) Probes

Command:

```bash
moon -C benchmarks bench -p mizchi/crater-benchmarks -f static_snapshot_bench.mbt --target js --release -i 12-32
```

MDN main excerpt scaling:

| Benchmark | Mean |
|-----------|------|
| `static_snapshot_node_build_mdn_main_1k` | 15.83 ms |
| `static_snapshot_node_build_mdn_main_4k` | 55.12 ms |
| `static_snapshot_node_build_mdn_main_16k` | 156.57 ms |
| `static_snapshot_layout_mdn_main_1k` | 24.04 ms |
| `static_snapshot_layout_mdn_main_2k` | 305.51 ms |
| `static_snapshot_layout_mdn_main_4k` | 588.61 ms |
| `static_snapshot_layout_mdn_main_8k` | 1.19 s |
| `static_snapshot_layout_mdn_main_16k` | 2.52 s |

Synthetic layout-shape probes:

| Benchmark | Mean |
|-----------|------|
| `static_snapshot_layout_long_text_500` | 143.89 µs |
| `static_snapshot_layout_long_text_1000` | 273.77 µs |
| `static_snapshot_layout_long_text_2000` | 585.54 µs |
| `static_snapshot_layout_inline_links_100` | 584.84 µs |
| `static_snapshot_layout_inline_links_200` | 1.19 ms |
| `static_snapshot_layout_inline_links_400` | 2.21 ms |
| `static_snapshot_layout_block_paragraphs_100` | 436.10 µs |
| `static_snapshot_layout_block_paragraphs_200` | 941.41 µs |
| `static_snapshot_layout_block_paragraphs_400` | 1.79 ms |
| `static_snapshot_layout_whitespace_nodes_200` | 142.57 µs |
| `static_snapshot_layout_whitespace_nodes_400` | 248.45 µs |
| `static_snapshot_layout_whitespace_nodes_800` | 504.43 µs |

Notes:

- The simple long text, inline link, block paragraph, and whitespace sibling probes are roughly linear at these sizes.
- `mdn-wasm-text` has a large 1k -> 2k step, then scales close to 2x per 2x budget. This points to a content-shape threshold rather than a broad O(n^2) pattern in the synthetic cases above.

## gfx Rasterization (CPU software backend, 800x600)

The gfx-backed renderer (`gfx_bridge` assembler -> `gfx_software` CPU
rasterizer -> RGBA pixels). Unlike the CSS-bound full-render pipeline, this
phase is dominated by per-pixel rasterization, not style computation.

| Benchmark | Before | After |
|-----------|--------|-------|
| `gfx_render_html_to_image_dashboard` (end-to-end) | 118.97 ms | ~57 ms |
| `gfx_phase_rasterize_dashboard` (paint tree -> pixels) | 90.73 ms | ~41 ms |
| `gfx_phase_rasterize_grid` | 47.27 ms | ~29 ms |
| `gfx_phase_rasterize_cards` (rounded backgrounds) | 79.13 ms | ~40 ms |

Optimizations (all bit-identical to the general path):

1. **Axis-aligned rect fast path.** An axis-aligned rectangle (the common case
   for backgrounds, borders, gradient strips, and rounded boxes) fills a
   contiguous pixel span, so the per-pixel edge-function test is pure overhead.
   `SoftwareDriver::rasterize` (and the JS `CpuBackend`) detect that case and
   fill the span directly, with an opaque straight-write path. For rounded
   rects, only the top/bottom corner-radius row bands run per-pixel coverage;
   the middle rows are fully covered and filled directly.
2. **Framebuffer overhead.** Profiling showed there is essentially *no*
   overdraw (a dashboard covers ~0.58x of the framebuffer; an empty grid writes
   0 pixels yet still cost ~34 ms). The fixed cost is the per-frame buffer:
   allocate + clear + read back ~1.9M ints. `clear()` now fills the buffer in a
   single pass for the common uniform clears (opaque white / transparent
   black), and full-frame `read_pixels` does one bulk copy instead of a
   per-pixel gather.

## Box-Model Resolution (2026-09-09)

### How this was measured

`moon bench` reports each benchmark once per invocation, so comparing a "before"
run of the whole suite against an "after" run charges every benchmark whatever
the machine happened to be doing while it ran. On this runner that is enough to
drown the signal: the suite diff for the change below came back 93 benchmarks
faster and 85 slower, with `parse_simple_10` moving +59% and `render_cards_24`
+301% — from a change that cannot touch either.

`benchmarks/scripts/ab-bench.mjs` alternates two prebuilt bundles benchmark by
benchmark and repeats the sweep, so both variants meet the same machine seconds
apart, and reports the median of each variant's per-run medians. Always include a
benchmark the change cannot affect and read its delta as the run's noise floor —
with 11 repetitions here, `parse_simple_100`, `match_non_idx_1k` and
`render_large_2k5` all landed inside ±1%.

```bash
moon -C benchmarks bench --target js --build-only
cp _build/js/release/bench/mizchi/crater-benchmarks/{crater-benchmarks.internal_test.js,package.json,__internal_test_info.json} /tmp/ab/after/
git stash && moon -C benchmarks bench --target js --build-only \
  && cp _build/js/release/bench/mizchi/crater-benchmarks/{crater-benchmarks.internal_test.js,package.json,__internal_test_info.json} /tmp/ab/before/ \
  && git stash pop
node benchmarks/scripts/ab-bench.mjs --before /tmp/ab/before --after /tmp/ab/after --reps 11 \
  --filter deep_flex --filter render_flex --filter parse_simple
```

### What the profile said

`node --cpu-prof` / `--heap-prof` on `render_large_2k5` (2.5k nodes):

- the garbage collector was the single largest CPU entry at **14.4%**;
- `@css.resolve_rect` was the largest allocator of the whole layout phase at
  **21%** of sampled bytes — 141k calls per 10 renders, each materializing a
  fresh `Rect[Double]`;
- **every one of those 141k calls** resolved a rect whose four sides were plain
  lengths, i.e. whose result did not depend on the containing-block width at all;
- flex's `(uid, quantized width)`-keyed resolved-rect cache hit **0 times in
  19,668 lookups** — but 58.6% of those lookups were repeat visits to a node it
  had already resolved, missing only because the width in the key differed. It
  was allocating a `ResolvedRects` plus a map entry per call for nothing.

### What changed

`Node::resolved_rects` resolves `padding`/`margin`/`border` once and memoizes the
result on the node whenever the three rects ignore the containing-block width.
`Node::style` is immutable, so a node-attached memo cannot go stale and needs no
reset discipline; a rect that genuinely reads the width is resolved every time,
as before. Flex, block and table now go through it instead of calling
`resolve_rect` directly. Two smaller allocation fixes rode along: the block-flow
cache key (five `Double::to_string()` calls and six concatenations) is now built
only where it is consulted rather than on every block child of every static
render, and `compute_block_child_memoized` stops rebuilding its result record
when scroll-snap hands the layout straight back.

Sampled workload allocation on `render_large_2k5` fell from **20.4 MB to 7.1 MB**
(excluding Node's own module loading), and the GC's CPU share from **14.4% to
8.8%**.

### Result

Final confirmation run, 9 interleaved repetitions, median of medians; the delta
range is across three separate sweeps (5, 11 and 9 repetitions), so it also shows
how much each figure still moves run to run.

| Benchmark | Before | After | Delta | Range over 3 sweeps |
|-----------|--------|-------|-------|---------------------|
| `render_flex_d5` | 8.10 ms | 6.02 ms | **-25.6%** | -23% … -28% |
| `deep_flex_d6` | 9.30 ms | 7.12 ms | **-23.5%** | -23% … -28% |
| `render_flex_d6` | 25.06 ms | 21.39 ms | **-14.6%** | -9% … -15% |
| `dashboard_layout` | 1.35 ms | 1.17 ms | **-13.9%** | -11% … -16% |
| `nested_flex_d4` | 683.25 µs | 630.67 µs | -7.7% | -8% … -13% |
| `render_large_2k5` | 30.20 ms | 29.35 ms | -2.8% | -3% … +0% |
| `parse_simple_100` (control) | 32.83 µs | 34.06 µs | +3.8% | -1% … +4% |
| `parse_simple_1000` (control) | 393.30 µs | 377.93 µs | -3.9% | — |
| `match_non_idx_1k` (control) | 31.79 µs | 30.63 µs | -3.7% | -4% … +2% |

The controls put this runner's noise floor at roughly ±4%, so the nested-flex and
dashboard figures are the real signal. The gain concentrates where intrinsic
sizing revisits the same node many times — nested flex, deep block nesting,
dashboard-shaped documents. Benchmarks bound by parsing, selector matching or
rasterization sit inside the noise floor, as expected: this change removes
allocation from layout, not work from any other phase.

## Zoom Walk and Enum Comparisons (2026-09-09)

Two follow-ups to the box-model work above, both aimed at work the renderer and
layout do on every node regardless of the document. Measured the same way
(`benchmarks/scripts/ab-bench.mjs`, interleaved), plus deterministic counters
obtained by instrumenting the built bundle, which do not move run to run.

### The zoom / transform walk deep-copied the layout tree

`apply_zoom_and_scale` rebuilds every `Layout` record it visits — a new record,
a new children array and three new `Rect[Double]` for margin/padding/border —
so a render always ended with a full copy of the layout tree. Instrumenting the
walk on `render_large_2k5` showed all 8,173 calls were the identity case:
inherited zoom 1, no zoom of its own, identity transform.

The walk cannot simply be skipped: it also shifts absolutely-positioned children
onto their real containing block. So the fast path is bottom-up — a node hands
`layout` straight back when it neither zooms nor transforms *and* every child
came back physically unchanged (`physical_equal`), which is exactly the case
where the record it would build equals the one it was given, field for field.

### `==` on a payload-less enum is a function call

`x == @types.Display::None` compiles to a call into the derived `Eq::equal`,
which is a switch over all 20 variants; `x != ...` costs two calls, through the
default `not_equal` wrapper. The pattern form `x is @types.Display::None`
compiles to `x === 17` — a plain integer comparison, inlined, in both debug and
release. `match` compiles the same way, so this is purely about the operator.

Attributing the calls to their callers on `render_large_2k5` showed 92% of them
came from 18 functions, so only those were converted (222 comparisons across
five files) rather than the ~1,200 sites in the workspace. The remaining sites
are colder by construction and are left alone deliberately: the tail is not
worth the diff.

### Deterministic counters (10 renders of `render_large_2k5`)

| Counter | Before | After | Delta |
|---------|--------|-------|-------|
| `Display::equal` calls | 407,352 | 175,186 | **-57.0%** |
| `Position::equal` calls | 364,430 | 34,386 | **-90.6%** |
| `Layout` records constructed | 58,971 | 50,798 | -13.9% |
| `Rect[Double]` constructed | 87,551 | 63,032 | -28.0% |

### Wall clock (21 interleaved repetitions, median of medians)

| Benchmark | Before | After | Delta |
|-----------|--------|-------|-------|
| `deep_flex_d6` | 6.71 ms | 6.51 ms | -3.0% |
| `dashboard_layout` | 1.13 ms | 1.11 ms | -1.8% |
| `render_flat_1000` | 25.30 ms | 25.16 ms | -0.6% |
| `render_dash_med` | 7.40 ms | 7.59 ms | +2.6% |
| `parse_simple_100` (control) | 36.90 µs | 36.33 µs | -1.6% |
| `parse_simple_1000` (control) | 397.24 µs | 397.79 µs | +0.1% |
| `match_non_idx_1k` (control) | 32.15 µs | 32.85 µs | +2.2% |

Read this honestly: the controls put the noise floor at about ±2%, and only
`deep_flex_d6` clears it. An earlier 11-repetition sweep of the same two changes
reported `dashboard_layout` at -10.8%; at 21 repetitions that collapsed to -1.8%,
which is a good reminder that a single sweep at low repetition count on this
runner will happily invent a double-digit result.

So: the work removed is real and large — three quarters of the enum-equality
calls and a whole tree copy per render — but at this document size it is worth
roughly one to three percent of wall clock, not more. Both changes are kept
because they are strictly less work for identical output, not because the
stopwatch shows much.

## Wasm Allocation Pass (2026-09-10)

First use of the repo's `moonbit-mem-profile` skill (`moon-pprof memprofile`) on
a wasm build. Everything above was measured on the JS backend; this pass looks at
allocations the JS backend mostly does not make.

### Setup

A throwaway `renderer/profmain` package renders one dashboard-shaped document
(161 boxes -- the shape of `render_dash_med`, sized so the instrumented wasm
finishes in about a second), built with `moon -C renderer build --target wasm`
(debug, linear-memory wasm, both required) and profiled with
`moon-pprof memprofile`. The package is deleted afterwards; only the library
change ships.

`moon-pprof summary` prints the top sites by bytes. Sort by *allocation count*
instead: a site with thousands of ~13-byte allocations is per-word or per-
character churn, while a handful of large ones is usually the output the render
actually has to produce.

### What the wasm backend charges for that the JS backend does not

- **A tuple return is a heap allocation.** Verified on a scratch module: a
  function returning `(Int, Int)`, called 200,000 times, allocates 200,000 times
  at 16 bytes; the same function writing into a mutable record allocates zero.
- **`String::iter` allocates**, both the iterator and (on wasm) a `Char` per
  step. An index scan over code units allocates nothing.
- **`String::trim` allocates a 128-bit ASCII character set per call**, since
  core gained the optional `chars` parameter -- so `trim().is_empty()` costs two
  allocations to answer a `Bool`.

### Result on one render

| Counter | Before | After | Delta |
|---------|--------|-------|-------|
| Total allocations | 102,744 | 100,923 | **-1.8%** |
| Total bytes | 3.14 MB | 3.11 MB | -1.2% |
| `place_word_with_wrap` (layout) | 54.4 kB | 37.7 kB | -30.8% |
| `place_word_with_wrap` (renderer) | 12.6 kB | 8.8 kB | -30.8% |
| `build_ascii_char_set` | 61.9 kB | 47.7 kB | -22.9% |
| `String::iter` | 54.5 kB | 43.8 kB | -19.5% |
| `Iter::new` | 33.2 kB | 27.3 kB | -17.8% |

The JS backend shows nothing, as expected: 21 interleaved repetitions of
`render_dash_med` put it at +2.1% against controls at -1.2% and +2.0%. Report
that honestly rather than hunting for a JS number to quote -- a wasm allocation
fix is a wasm win.

### The largest site is still unattributed

`block::compute_with_collapse` holds 12,342 allocations (12% of the render) at
22 bytes each. moon-pprof can name the function but not the line -- the wasm name
section carries no line numbers -- and that function is 4,700 lines, so stubbing
one suspect at a time is the only handle the skill offers. Next pass should
either shrink the function first or find a way to get line attribution; the
allocations are small and numerous, so the shape to look for is `Some(...)` of a
`Double` and small records built per child.

`Array` growth is worth a look at the same time: 3,592 allocations came from
`Array::realloc` on pushes with no reserved capacity, reached mostly from block
and inline layout. (The element type in the demangled name is not meaningful --
MoonBit shares one array implementation across reference element types and names
it after whichever instantiation was emitted first.)

## Splitting `compute_with_collapse` (2026-09-10)

The previous pass left `block::compute_with_collapse` holding 12,342 allocations
(12% of a render) with no way to say *where*: moon-pprof names the innermost
function, and that one was 4,740 lines. This splits it and re-profiles.

### The split

Three blocks lifted out verbatim, behaviour unchanged:

| Function | Lines | What it is |
|----------|-------|------------|
| `layout_no_principal_box` | 240 | the `display: contents` / table-internal path |
| `layout_measured_leaf` | 285 | the childless leaf with a `MeasureFunc` |
| `max_content_box_width` | 1,086 | the max-content sizing pass |

`compute_with_collapse` goes from 4,740 to 3,148 lines. `max_content_box_width`
takes 14 parameters because that is how much of the enclosing scope the block
read; nothing is captured implicitly, and it wrote back exactly one value.

### What the re-profile says

The split is real -- `max_content_box_width` appears as its own frame with 768
allocations of its own and 3,966 flowing through it -- but `compute_with_collapse`
still holds **11,670**, down only 672. So the allocations were never in the
blocks that came out. `layout_no_principal_box` and `layout_measured_leaf` do not
appear in a single stack: a dashboard has no `display: contents` and reaches its
text through the inline path.

No nested-function frame of `compute_with_collapse` appears either (MoonBit names
them, and they would show), so what is left is straight-line body code.

### Call shape

Counting invocations on the JS build of the same render (one dashboard, 161
boxes) with markers at each phase:

| Point | Reached |
|-------|---------|
| function entry | **400** |
| child classification + the 7 collections it needs | 400 |
| flow placement (`flow_children` onward) | **97** |

So the function runs 2.5 times per box, and **three quarters of those calls do
the box model and child classification and then return early** from one of the
intrinsic-sizing paths. Each of those 400 calls allocates seven collections
(`layout_map`, `absolute_static_positions`, and the five parallel
flow/float arrays); the later phases add six more on the 97 that get there.
That is ~3,400 of the 11,670 -- the remaining ~8,300, about 21 per call, is
diffuse: no single line, spread across the box-model and constraint code.

The seven cannot simply move below the early returns: the classification loop
that populates them runs before every one of those returns. Sharing one instance
across calls is not available either -- stubbing that in overflows the stack,
which is a fair reminder that they are genuinely per-call state of a recursive
walk.

### Cost of the split

Two 25-repetition interleaved sweeps against the unsplit build:

| Run | `render_large_2k5` | controls |
|-----|--------------------|----------|
| 1 | +2.0% | +0.7%, -0.0%, +0.2% |
| 2 | +3.8% | +3.5%, -2.2%, +4.7% |

Run 2's controls moved as far as its subject, so the honest reading is
0% to +2% on the heaviest render, not clearly a regression. A variant carrying
only the two small extractions measured neutral, so whatever cost exists belongs
to `max_content_box_width`.

### Where a next pass should look

Not at a hot line inside this function -- there isn't one. The lever is the call
shape: 303 of 400 calls exist only to answer an intrinsic-size question and
throw the rest away. Memoizing that answer per (node, constraint) is the same
move that worked for the box model in #339, and it would remove the allocations
rather than shrink them.

## Memoizing the repeated subtree walk (2026-09-10)

The lever proposed above was tried and **rejected**. It works — the repeats are
real and large — but paying for them in retained heap costs more than the
recomputation it saves. Recorded here so the next pass starts from the numbers
instead of the idea.

### The duplication is real

Keying every `compute_with_collapse` call of one dashboard render by
`(uid, available_width, available_height, sizing_mode, viewport, stretch)`:

| | |
|---|---|
| calls | 289 |
| distinct keys | 145 |
| repeats | 144 (**49.8%**) |
| multiplicity | every duplicated key appears exactly twice, never more |

Diffing the two stacks of each duplicate pair from the outermost frame, the
dominant divergence (72 of 144) is one level of flex:

```
flex.compute_internal.inner
  A: flex.compute_min_content_main_size ...
  B: flex.compute_nested.inner          ...
```

Sizing a box and laying it out are the same walk run twice. Grid does the same
thing when `adjust_block_tracks_for_content_items` re-lays a track's items.

### Where to put the cache

`@block.compute_with_collapse` is the wrong level -- it is entered thousands of
times per render, so a miss is charged constantly. `@dispatch.compute` is the
one boundary every layout mode recurses through, so a hit there skips a whole
mixed flex/grid/block subtree, and it is entered rarely:

| bench | dispatcher entries / render | repeats |
|---|---|---|
| `render_dash_med` | 102 | **47.1%** |
| `layout_only_dash` | 77 | **31.2%** |
| `layout_only_large` (2,500 boxes) | 140 | 0% |
| `grid_10x10` | **1** | 0% |

A per-render cache there (armed by `compute_layout_in_context`, keyed by `uid`
with the constraint matched field by field) cut real work on the dashboards
exactly as predicted.

### Why it was rejected

It also cost 3-5% on block-flow pages, and the cost is **retention, not
lookup**. Two isolation builds settle it:

| variant | `layout_only_large` | `layout_only_dash` |
|---|---|---|
| cache present, never armed | -0.7% | +0.0% |
| armed, lookups only (storage disabled) | **+0.1%** | +0.5% |
| armed, storing | **+5.1%** | -6.1% |

Storing is the whole cost. A CPU profile of `layout_only_large` agrees: +9.4%
samples spread diffusely across a dozen layout frames with GC up 12 --- the
signature of a bigger live heap, not a hot new path. Holding 140 subtree
layouts of a 2,500-box page alive for the duration of a render is what that
buys.

Four independent 21-25 rep interleaved sweeps: `layout_only_dash` -6 to -7%
every time, `layout_only_large` +2.7 to +5.1% every time, and the full-render
benchmarks moving no further than their own controls (`render_large_2k5` came
back -9.2%, -3.9% and +4.3% on different sweeps, against controls that moved up
to 4.1% -- it carries no signal here).

Two cautions from this round. `grid_10x10` reproduced +6.6% to +8.7% across
sweeps, and it is not real: that benchmark enters the dispatcher **once** per
render, a direct micro-benchmark puts the added work at 114 ns against its
153 us, and its CPU profile shows total samples *down* 5.8%. Benchmarks in the
100-200 us range produce reproducible double-digit artifacts under the per-process
harness -- pair them with a control of similar duration, or discount them.
And `render_*` benchmarks rebuild the node tree each iteration while
`layout_only_*` reuse one, so the two are not interchangeable readings of the
same tree.

### What would actually fix it

No cheap signal at the dispatcher separates "will be reused" from "won't":
display is `Block` for everything that reaches block layout, leaf calls never
repeat but barely reach the dispatcher, and gating on a flex/grid ancestor does
not discriminate at all (the 2,500-box page makes 138 of its 140 dispatcher
entries under a flex or grid container and repeats none of them).

So the fix belongs where the duplication is created, not behind a cache: flex
answering `compute_min_content_main_size` with a full child layout that
`compute_nested` then immediately repeats. Removing that second walk is free of
retention because there is nothing to retain.

## Browser compatibility and rendering (2026-12-02)

Base revision `f529efc9` and the compatibility changes were built in separate worktrees on the same Ryzen 7 7700, Linux x86-64 (WSL2), with Node 24.7.0 and MoonBit CLI 0.1.20261126. The two variants used logical CPUs 2–5, the same fixtures, and alternating order. All durations below are wall-clock milliseconds unless labelled otherwise.

The March 30 saved p50 is included to show movement since the last component and CLI baseline. All 21 component and 6 CLI p50 values exceeded their March relative budgets in both December builds. The saved CLI ran on macOS with Node 24.12.0. A March checkout uses a manifest format the current compiler rejects, so the March-to-December difference includes changes in the build and measurement environment.

### CLI and component VRT

CLI uses two warmups and nine measured invocations per variant, validating the output artifact on each run. Component VRT uses one warmup and five measured suites per variant. Its percentiles summarize per-suite means, so with five measurements its p95 is the slowest suite mean. The repository thresholds are defined in `benchmarks/scripts/{component-vrt,crater-cli}-bench-baseline.mjs`.

| Metric | March p50 | Parent p50 | Change p50 | Δ p50 | Parent p95 | Change p95 | Δ p95 |
|---|---:|---:|---:|---:|---:|---:|---:|
| `crater_cli_landmarks_selector_s` | 67.97 | 145.82 | 149.59 | +2.6% | 151.36 | 155.66 | +2.8% |
| `crater_cli_landmarks_selector_m` | 66.44 | 154.00 | 150.41 | -2.3% | 168.07 | 184.09 | +9.5% |
| `crater_cli_layout_selector_s` | 100.37 | 188.39 | 185.30 | -1.6% | 229.33 | 191.45 | -16.5% |
| `crater_cli_layout_selector_m` | 114.01 | 213.43 | 213.23 | -0.1% | 231.21 | 221.59 | -4.2% |
| `crater_cli_image_selector_s_file` | 130.31 | 220.57 | 226.42 | +2.7% | 230.34 | 239.40 | +3.9% |
| `crater_cli_image_selector_m_file` | 245.61 | 295.78 | 291.65 | -1.4% | 305.31 | 304.38 | -0.3% |
| `component_landmarks_xs` | 0.047 | 0.074 | 0.137 | +84.0% | 0.126 | 0.224 | +77.7% |
| `component_landmarks_s` | 0.104 | 0.187 | 0.381 | +103.8% | 0.582 | 0.586 | +0.8% |
| `component_landmarks_m` | 0.393 | 0.685 | 0.966 | +41.1% | 1.66 | 1.88 | +13.3% |
| `component_landmarks_l` | 0.579 | 1.17 | 1.35 | +15.4% | 3.14 | 3.12 | -0.6% |
| `component_layout_xs` | 1.58 | 20.19 | 14.58 | -27.8% | 32.11 | 27.35 | -14.8% |
| `component_layout_s` | 4.34 | 31.91 | 24.93 | -21.9% | 48.36 | 47.64 | -1.5% |
| `component_layout_m` | 24.94 | 63.00 | 64.95 | +3.1% | 108.86 | 91.48 | -16.0% |
| `component_layout_l` | 33.72 | 65.49 | 100.39 | +53.3% | 140.29 | 126.30 | -10.0% |
| `component_image_xs` | 2.74 | 17.74 | 18.78 | +5.9% | 35.75 | 28.62 | -19.9% |
| `component_image_s` | 7.86 | 38.47 | 40.92 | +6.4% | 50.41 | 62.44 | +23.9% |
| `component_image_m` | 36.26 | 86.32 | 110.40 | +27.9% | 195.74 | 164.05 | -16.2% |
| `component_image_l` | 49.30 | 205.22 | 219.29 | +6.9% | 239.37 | 246.87 | +3.1% |
| `component_phase_node_layout_m` | 22.04 | 52.23 | 47.79 | -8.5% | 99.45 | 87.17 | -12.3% |
| `component_phase_extract_m` | 0.00014 | 0.000222 | 0.000275 | +23.9% | 0.000527 | 0.000558 | +6.0% |
| `component_phase_layout_serialize_m` | 0.075 | 0.106 | 0.141 | +32.7% | 0.299 | 0.208 | -30.6% |
| `component_phase_aom_build_m` | 0.246 | 0.349 | 0.661 | +89.5% | 0.978 | 0.869 | -11.1% |
| `component_phase_landmark_extract_m` | 0.00108 | 0.00315 | 0.00472 | +49.8% | 0.00611 | 0.00832 | +36.2% |
| `component_phase_landmark_serialize_m` | 0.00019 | 0.000271 | 0.000407 | +50.0% | 0.000631 | 0.000685 | +8.6% |
| `component_phase_paint_m` | 0.018 | 0.097 | 0.147 | +50.8% | 0.301 | 0.202 | -33.1% |
| `component_phase_raster_m` | 9.01 | 14.36 | 20.74 | +44.4% | 33.49 | 40.21 | +20.1% |
| `component_phase_encode_m` | 3.06 | 26.51 | 19.59 | -26.1% | 45.64 | 25.97 | -43.1% |

All six CLI workloads stayed within their same-machine relative p50 and p95 budgets. For component VRT, 13 of 21 exceeded their relative p50 budget and three exceeded p95. Run-to-run variation was substantial. For example the parent component layout L suite means ranged from 43.86 to 140.29 ms. The generated component benchmark bundles differ only in the default-display switch for `rp`. The measured fixtures contain no `rp` elements.

### Renderer microbenchmarks

Nine interleaved runs per variant using `benchmarks/scripts/ab-bench.mjs`. Parser measurements provide controls for the renderer change.

| Metric | Parent (ms) | Change (ms) | Δ |
|---|---:|---:|---:|
| `render_large_2k5` | 31.71 | 36.05 | +13.7% |
| `layout_only_dash` | 1.34 | 1.83 | +37.1% |
| `parse_simple_10` | 0.00651 | 0.00629 | -3.3% |
| `parse_simple_100` | 0.064 | 0.058 | -8.5% |
| `parse_simple_500` | 0.317 | 0.327 | +3.1% |
| `parse_simple_1000` | 0.589 | 0.582 | -1.3% |

### CPU-time controls

Six permutations of parent, change, and a second instance of the parent bundle ran in one Node process after warmup. The standard MoonBit benchmark driver used the calling thread’s CPU clock for this diagnostic. Each table entry is the median of per-run medians. CPU time excludes time spent waiting for the host scheduler and excludes other V8 threads. The wall-clock budgets above remain the acceptance criterion.

| Metric | Parent (ms) | Change (ms) | Parent control (ms) | Change vs parent | Control vs parent |
|---|---:|---:|---:|---:|---:|
| `component_landmarks_s` | 0.229 | 0.236 | 0.227 | +3.1% | -0.8% |
| `component_layout_l` | 46.40 | 40.75 | 41.03 | -12.2% | -11.6% |
| `component_image_m` | 80.61 | 76.60 | 73.93 | -5.0% | -8.3% |
| `component_phase_aom_build_m` | 0.488 | 0.496 | 0.505 | +1.5% | +3.4% |
| `component_phase_paint_m` | 0.096 | 0.104 | 0.104 | +7.7% | +7.7% |
| `component_phase_raster_m` | 13.84 | 13.89 | 13.67 | +0.4% | -1.2% |
| `render_large_2k5` | 7.04 | 6.77 | 7.11 | -3.7% | +1.0% |
| `layout_only_dash` | 0.463 | 0.463 | 0.448 | +0.1% | -3.1% |
| `parse_simple_1000` | 0.433 | 0.422 | 0.440 | -2.7% | +1.6% |

The thread-clock sweep did not reproduce the wall-clock increases for the two flagged renderer cases. The largest increase among the six component controls was paint M (+7.7%). The identical-parent control moved by the same amount. The standard component gate is still over budget. Repeat the wall-clock comparison on a quiet runner before attributing a regression to the compatibility changes.

The standard suites can be repeated with `node benchmarks/scripts/component-vrt-bench-baseline.mjs check` and `node benchmarks/scripts/crater-cli-bench-baseline.mjs check`. For the renderer build both worktrees using `moon -C benchmarks bench -p mizchi/crater-benchmarks --target js --build-only`, then pass their package output directories to `ab-bench.mjs --before DIR --after DIR --filter parse_simple --filter layout_only_dash --filter render_large_2k5 --reps 9`.

## Ruby, flex whitespace and dependency updates (2026-12-02)

The before build includes the preceding browser compatibility changes on top of `f529efc9`. The after build adds ruby and flex whitespace handling and updates the released packages, including `mizchi/css 0.8.2`, `mizchi/layout 0.2.2` and `mizchi/font 0.8.0`. Both ran on the same Ryzen 7 7700 under WSL2, Node 24.7.0 and MoonBit CLI 0.1.20261126. The CLI executable changed from 2,279,369 to 2,238,841 bytes.

The initial wall-clock measurements used logical CPUs 2–5 and alternated the order of the two builds between rounds. The CLI ran two warmups and nine measured invocations per fixture and validated each output. Component VRT ran one warmup and five measured invocations per fixture, each in a fresh Node process. Its percentiles summarize invocation means. With five samples its p95 is the maximum. The preceding section ran all component fixtures in a shared process, so use the columns within this comparison to evaluate the update. Other workloads were active on the host during this sweep. The follow-up samples and thread-clock controls help assess scheduling variance. All durations below are milliseconds.

| Workload | Before p50 | After p50 | Δ p50 | Before p95 | After p95 | Δ p95 |
|---|---:|---:|---:|---:|---:|---:|
| `crater_cli_landmarks_selector_s` | 1118.39 | 1762.88 | +57.6% | 2892.89 | 3652.63 | +26.3% |
| `crater_cli_landmarks_selector_m` | 1288.88 | 1539.69 | +19.5% | 3763.50 | 3323.64 | -11.7% |
| `crater_cli_layout_selector_s` | 2191.05 | 1937.08 | -11.6% | 3171.97 | 4208.10 | +32.7% |
| `crater_cli_layout_selector_m` | 2184.53 | 1571.35 | -28.1% | 5274.66 | 3939.27 | -25.3% |
| `crater_cli_image_selector_s_file` | 2398.74 | 2323.83 | -3.1% | 6265.36 | 5692.83 | -9.1% |
| `crater_cli_image_selector_m_file` | 2962.68 | 3923.38 | +32.4% | 7886.12 | 7631.64 | -3.2% |
| `component_landmarks_xs` | 0.360 | 0.167 | -53.6% | 0.601 | 2.46 | +309.0% |
| `component_landmarks_s` | 1.28 | 0.867 | -32.4% | 1.53 | 1.62 | +6.5% |
| `component_landmarks_m` | 2.31 | 2.12 | -8.5% | 26.24 | 25.61 | -2.4% |
| `component_landmarks_l` | 4.13 | 3.94 | -4.6% | 21.21 | 29.40 | +38.6% |
| `component_layout_xs` | 55.38 | 46.38 | -16.2% | 61.95 | 61.80 | -0.2% |
| `component_layout_s` | 66.98 | 67.11 | +0.2% | 149.82 | 174.79 | +16.7% |
| `component_layout_m` | 129.77 | 105.52 | -18.7% | 380.82 | 215.21 | -43.5% |
| `component_layout_l` | 133.80 | 137.15 | +2.5% | 426.86 | 218.72 | -48.8% |
| `component_image_xs` | 28.24 | 28.82 | +2.1% | 77.89 | 71.54 | -8.1% |
| `component_image_s` | 58.53 | 65.65 | +12.2% | 96.06 | 97.74 | +1.7% |
| `component_image_m` | 205.66 | 199.19 | -3.2% | 239.46 | 254.65 | +6.3% |
| `component_image_l` | 253.73 | 375.84 | +48.1% | 426.39 | 625.74 | +46.8% |
| `component_phase_node_layout_m` | 145.12 | 132.50 | -8.7% | 178.74 | 140.94 | -21.1% |
| `component_phase_extract_m` | 0.000406 | 0.00031 | -23.7% | 0.000659 | 0.000768 | +16.4% |
| `component_phase_layout_serialize_m` | 0.251 | 0.278 | +11.0% | 0.376 | 0.321 | -14.5% |
| `component_phase_aom_build_m` | 1.30 | 1.44 | +10.9% | 1.59 | 2.82 | +77.4% |
| `component_phase_landmark_extract_m` | 0.00662 | 0.00952 | +44.0% | 0.023 | 0.024 | +3.2% |
| `component_phase_landmark_serialize_m` | 0.00066 | 0.000581 | -12.0% | 0.00171 | 0.0019 | +10.8% |
| `component_phase_paint_m` | 0.239 | 0.278 | +16.4% | 0.776 | 0.801 | +3.3% |
| `component_phase_raster_m` | 26.99 | 28.87 | +7.0% | 59.31 | 39.37 | -33.6% |
| `component_phase_encode_m` | 36.11 | 33.31 | -7.8% | 55.76 | 44.41 | -20.4% |

Against the same-machine before build, 3/6 CLI cases exceeded their relative p50 budget and 2/6 exceeded p95. For components, 6/21 exceeded p50 and 5/21 exceeded p95. Against the saved March baseline, 6/6 CLI and 21/21 component p50s exceeded their budgets. Both December builds also exceeded their absolute p50 and p95 ceilings on all six CLI fixtures and 12 component fixtures. The March CLI used macOS and a different Node version. The saved thresholds retain their original values.

### CLI repeat

The repeat used logical CPUs 8–11, two warmups and 17 fresh invocations per build. The CLI harness linearly interpolates p95 between adjacent ranked invocations.

| Workload | Before p50 | After p50 | Δ p50 | Before p95 | After p95 | Δ p95 |
|---|---:|---:|---:|---:|---:|---:|
| `crater_cli_landmarks_selector_s` | 533.79 | 459.47 | -13.9% | 721.08 | 876.60 | +21.6% |
| `crater_cli_landmarks_selector_m` | 439.88 | 465.10 | +5.7% | 869.11 | 896.94 | +3.2% |
| `crater_cli_layout_selector_s` | 655.98 | 710.66 | +8.3% | 1182.28 | 1156.03 | -2.2% |
| `crater_cli_layout_selector_m` | 652.51 | 856.17 | +31.2% | 1225.74 | 1248.34 | +1.8% |
| `crater_cli_image_selector_s_file` | 887.88 | 833.16 | -6.2% | 1396.48 | 1253.41 | -10.2% |
| `crater_cli_image_selector_m_file` | 1005.53 | 1036.99 | +3.1% | 1738.17 | 1517.89 | -12.7% |

During the same repeat, each CLI process recorded its user and system CPU time at exit. Each table entry is the median across the 17 measured invocations.

| Workload | Before CPU | After CPU | Δ |
|---|---:|---:|---:|
| `crater_cli_landmarks_selector_s` | 318.69 | 331.86 | +4.1% |
| `crater_cli_landmarks_selector_m` | 321.96 | 349.49 | +8.6% |
| `crater_cli_layout_selector_s` | 407.91 | 413.38 | +1.3% |
| `crater_cli_layout_selector_m` | 485.98 | 511.36 | +5.2% |
| `crater_cli_image_selector_s_file` | 573.94 | 587.38 | +2.3% |
| `crater_cli_image_selector_m_file` | 719.82 | 760.18 | +5.6% |

### Component repeat

A separate 17-round sweep on logical CPUs 8–11 repeated the two largest p50 increases and the two largest p95 increases. Nearest-rank p95 is the maximum of these 17 samples.

| Workload | Before p50 | After p50 | Δ p50 | Before p95 | After p95 | Δ p95 |
|---|---:|---:|---:|---:|---:|---:|
| `component_landmarks_xs` | 0.070 | 0.068 | -3.2% | 0.143 | 0.177 | +23.5% |
| `component_image_l` | 144.80 | 153.84 | +6.2% | 224.94 | 333.34 | +48.2% |
| `component_phase_landmark_extract_m` | 0.00284 | 0.00324 | +14.0% | 0.00409 | 0.00502 | +22.6% |
| `component_phase_aom_build_m` | 0.390 | 0.398 | +2.0% | 0.915 | 0.694 | -24.1% |

### Renderer and thread-clock controls

The renderer used nine interleaved repetitions of `ab-bench.mjs`, reversing the build order between rounds. Each result is the median of the per-run medians.

| Workload | Before | After | Δ |
|---|---:|---:|---:|
| `render_large_2k5` | 15.73 | 16.97 | +7.9% |
| `layout_only_dash` | 0.535 | 0.546 | +2.1% |
| `pipeline_current` | 0.530 | 0.533 | +0.5% |
| `parse_simple_1000` | 0.384 | 0.381 | -0.6% |

Thread-clock controls used logical CPUs 0–1 and six permutations of before, after and a second instance of the before bundle. Times measure CPU consumed by the calling thread. The standard acceptance budgets use wall-clock time.

| Workload | Before | After | Identical before control | Δ after | Δ control |
|---|---:|---:|---:|---:|---:|
| `pipeline_current` | 0.765 | 0.713 | 0.729 | -6.9% | -4.8% |
| `render_large_2k5` | 17.53 | 18.34 | 17.76 | +4.6% | +1.3% |
| `parse_simple_1000` | 0.662 | 0.659 | 0.659 | -0.4% | -0.4% |
| `layout_only_dash` | 0.923 | 0.927 | 0.834 | +0.5% | -9.6% |
| `component_landmarks_s` | 0.279 | 0.271 | 0.271 | -2.9% | -2.9% |
| `component_image_xs` | 7.20 | 7.24 | 7.04 | +0.5% | -2.3% |
| `component_image_m` | 75.16 | 74.55 | 76.11 | -0.8% | +1.3% |
| `component_phase_aom_build_m` | 0.579 | 0.572 | 0.595 | -1.3% | +2.7% |

Large-tree rendering took 7.9% longer by wall time and 4.6% more thread CPU time. The large image component exceeded its p95 budget on both sweeps (+46.8% and +48.2%). In the CLI repeat, all six p95s held their relative budgets. One p50 exceeded its budget (medium layout, +31.2%), and process CPU medians increased by 1.3–8.6% across the six cases. The large-tree and image measurements warrant follow-up on a quiet runner.

### BiDi canvas background

The preceding suites measured the dependency, ruby and flex changes. For the final canvas-color fix, two Deno servers ran the before (`ea464a98`) and after bundles on logical CPUs 2–5. Each sweep used three warmups and 25 alternating 800 × 600 PNG screenshots per build and fixture. The control has a white body. The second fixture has a green HTML canvas behind the white body. Each invocation verified the pixel outside the body. Times include capture and PNG transfer.

| Sweep | Fixture | Before p50 | After p50 | Before p95 | After p95 |
|---|---|---:|---:|---:|---:|
| 1 | body | 24.39 | 28.88 | 76.28 | 62.68 |
| 1 | canvas | 27.68 | 31.37 | 53.27 | 76.96 |
| 2 | body | 97.67 | 95.36 | 196.92 | 214.86 |
| 2 | canvas | 38.20 | 34.11 | 94.86 | 98.12 |

The median moved in opposite directions across the two sweeps on both fixtures. The green-canvas p95 rose in both, by 23.70 ms and 3.26 ms.
