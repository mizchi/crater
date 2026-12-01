# TODO

Last organized: 2026-12-02

このファイルは pkspec scenario の navigation index と、 scenario に reify していない backlog の置き場。

- **master**: `specs/crater.pkl` (Goal + Scenario)
- **個別バグ・契約**: GitHub issue
- **このファイル**: scenario への pointer + scenario 化対象外の運用メモ・外部依存

```sh
pkspec spec --goals specs/crater.pkl specs/tasks.Test.pkl   # 全 goal coverage
pkspec spec --next  specs/crater.pkl specs/tasks.Test.pkl   # 未実装 scenario を priority 順
pkf run spec-check                                          # contract が壊れていないか
```

## Now (P0) — pkspec scenarios

`compat.css-inline-baseline` は完了 (PR #250 / 10-of-11)。`mizchi/css` の上流 blocker は 0.4.x で解消済 (#260/#261)。残りは crater 内部の個別 bug + paint 側。

| scenario id | 概要 | link | 状態 |
|---|---|---|---|
| `compat.css-filter-effects` | filter-effects 残 failure 潰し | #284 | group-1 (filter が abspos/fixed CB を確立, inline ジオメトリ含む) は #64 でクローズ済 (PR #257 + 回帰テスト)。残りは backdrop-filter geometry ×4 + SVG subregion ×1 の paint 側で #284 に分離 |
| `paint.text-glyph-metrics` | glyph metrics / AA Chromium parity | #47 | `mizchi/kagura` blocker 解消: gfx-mbt 実フォント描画 (#276/#277) + Chromium-parity 形状 (#279) landed。残りは曲線/グリフエッジ AA parity + Luna VRT 再計測 |

## Next (P1) — pkspec scenarios

| scenario id | 概要 | link | 状態 |
|---|---|---|---|
| `compat.web-components-element-internals` | closed shadow / declarative SD / form-associated | #156 | crater 内部 |
| `compat.browser-shell-form-controls` | select popup / blur change / IME / caret | #159 | crater 内部 |
| `compat.native-form-control-appearance` | select / button native appearance 方針 | #160 | 方針判断含む |
| `protocol.playwright-shadow-aware` | Playwright / CDP / jsbidi shadow-aware | #157 | crater 内部 |
| `paint.real-world-snapshots` | built-in real-world snapshot 3-5 ページ | #161 | VRT fixture 整備 |
| `paint.github-residual-diff` | GitHub VRT 残差 (sticky nav / card border / list marker) | #162 | VRT 残差潰し |
| `paint.browser-shell-fixture-expansion` | browser shell fixture を実ページ寄りに | #163 | VRT fixture 整備 |
| `diagnostic.vrt-prescanner-tracker` | VRT prescanner benchmark tracker | #29 | 依存 API/修正は全 landed (#23/#24/#25/#26/#27, #22/#2/#17) → 再ベンチ可能 |
| `ci.parallel-vrt-bottleneck` | VRT shard 並列化 | #44 | 一部済: css-display 3分割 (PR #251), flexbox/box も分割済。残: paint-vrt の timing-driven rebalance |
| `ci.flaker-effectiveness` | flaker quarantine / fixture tighten | #79 | `paint-vrt-real-world-ci-latency` quarantine は 2026-06-30 へ延長済 (#256)。expiry gate / duckdb CI persistence / fixture commit は未対応 |

## Backlog (P2/P3) — pkspec scenarios

| scenario id | 概要 | link |
|---|---|---|
| `bug.border-radius-paint` | border-radius pixel diff (gfx で 50% circle 16.9%→1.9% / ellipse 8.9%→2.1%, #279。残: 曲線エッジ AA parity) | #19 |
| `bug.samesite.psl-required` | SameSite eTLD+1 は PSL が必要 (security review I3) | — |
| `bug.dom.html-form-element-submit-missing` | `HTMLFormElement.submit` / `requestSubmit` 未公開 | PR #132 |
| `bug.dom.document-forms-missing` | `document.forms` HTMLCollection 未公開 | PR #132 |
| `bug.bidi.navigate-wait-complete-returns-early` | `browsingContext.navigate` wait=complete が JS target で HTML fetch より先に解決 | PR #132 |
| `bug.runtime.fetch-no-partition-cookies` | runtime `fetch()` が partition cookie を自動付与しない | PR #132 |
| `bug.runtime.fetch-no-cors-gate` | runtime `fetch()` が `script_fetch_with_cors` を通らない | PR #132 |
| `tui.raster-image-display` | TUI JPEG / PNG / GIF | #16 |
| `ci.affected-required-check` | affected pkfire の required 化判断 | — |
| `ci.flaker-vrt-harness-contract` | vrt-harness consumer payload 接続 | — |

## Not reified — operational / refactor 残務

scenario 化していない (contract として書く粒度ではない) もの。 必要になったタイミングで issue 化するか、 該当 module の TODO コメントで管理する。

### Refactor

- `painter/paint/raster/paint_raster.mbt` の glyph 周辺責務整理 (bitmap font fallback と glyph path render の境界、 `mizchi/font` / `mizchi/svg` 委譲)
- `webdriver/server` の WebSocket transport (`bidi_server.mbt`) 移動 — `reset_runtime_js_state` / `reset_paint_provider` を callback 化してから (#71 続き)
- `scripts/crater_bidi_adapter.py` から transport 以外の実装責務を削る
- `scripts/wpt-webdriver-runner.ts` / `scripts/wpt-runner.ts` / `scripts/wpt-dom-runner.ts` の責務整理

### Workspace / Release

- 実 `mizchi/image` 依存時の JS export + Bytes 入力 shape 固定 (smoke test)
- `taffy_compat` failure を baseline 管理にするか段階潰しか方針決定
- `moon coverage analyze` の mixed-target workspace 扱い決定
- `benchmarks` / `testing` / adapter module の release note template と changelog 粒度
- root facade retirement 後の publish / release note 確認 (publish script / docs / downstream が retired facade を参照しないか)
- `browser/native` / `wasm` を CI required check にどこまで含めるか
- adapter module (`jsbidi`, `browser-native`, `js`, `wasm`) の公開サポート範囲

### VRT 運用

- low diff ページの pseudo / icon / border-radius 残差は font 差分除外 VRT の budget tighten 後に対応
- WPT VRT ベースラインを `just wpt-vrt-baseline-update` で随時更新
- fixture ごとの threshold を artifact を見ながら段階的に tighten
- Static snapshot scaling は `benchmarks/BASELINE.md` に記録済み。 synthetic probes は概ね linear、 `mdn-wasm-text` は 1k→2k の content-shape threshold を必要時に profiler 対象にする

## External / Blocker

- `mizchi/css`: mixed `calc()` (percentage + length) の Dimension 表現が無く `Auto` に落ちる → #67 (css-values), 設計メモ `docs/css-calc-and-border-longhand-design.md`
- `mizchi/css`: `sibling-index()` 未実装 → #68
- `mizchi/kagura`: SVG rasterizer alpha 問題 (テキスト色が薄い) → #19 / #47 関連
- `mizchi/kagura`: glyph mirror per-quad UV swap workaround の正しい層での解消
- CI: llvmpipe セットアップ判断 (`LIBGL_ALWAYS_SOFTWARE=1` / `mesa-vulkan-drivers`)
- realm モデル設計判断待ち: live cross-frame DOM → #200, 設計ドキュメント `docs/bidi-cross-frame-realm-model-design.md`

## 互換性ロードマップの進捗 (2026-12-02)

- CSS の全 28 モジュールを JS の必須 CI に含めた。Wasm は同じ 1,828 件を定期実行する。モジュール別の実測は README の互換性表を参照。
- `compat.css-images-baseline` の JS レイアウトは 6/7。残りは `linear-gradient-body-sibling-index.html` (#68)。描画の比較は画像・フィルター 7 件中 4 件が許容差内で、残る 3 件は勾配 1 件と backdrop-filter 2 件 (#284)。
- CSS 変数は両バックエンドで 107/107。公開版 `mizchi/css` は 0.8.2 を採用。0.8.3 の宣言間で border 幅が消える問題は上流で修正しマージ済み。修正版とのローカル結合では JS は 1614/1828（背景がさらに 2 件改善）。公開後に依存を更新する。[mizchi/css#16](https://github.com/mizchi/css/pull/16)
- CI が選ぶ VRT 145 件では 142 件が画像差の許容範囲内、保存済み基準からの後退は 0 件。XHTML を正しい MIME で読み込み、BiDi スクリーンショットで html 要素の背景色をキャンバスに反映。flex の匿名アイテムで整形済み空白を保持するよう修正。`flexbox-whitespace-handling-002.xhtml` の差分率は 5.69% から 0.37% に改善した（上限 2.88%）。
- ruby の終了タグ省略と注釈の既定フォントサイズを修正し、JS は 29/100、Wasm は 28/100。次は注釈の位置とベースの幅、text (15/35)、writing-modes (17/27) を確認する。open shadow 内での file chooser は Chromium と一致した。フォームでは次に form-associated custom elements と IME の fixture を拡張する。
- 性能の同一ホスト A/B では、大規模描画 `render_large_2k5` の中央値が 15.73 ms から 16.97 ms（+7.9%）、スレッド CPU 時間が +4.6%。大画像の p95 も 17 回の再測定で +48.2%。次回は専用ランナーで大規模描画と画像系の処理を再計測する。[全測定値](benchmarks/BASELINE.md#ruby-flex-whitespace-and-dependency-updates-2026-12-02)

## Recently landed (2026-06-07 セッション)

approved に flip 済 / landed の workstream。詳細は git history / 各 PR。

### CSS 上流 blocker 解消 (P0 をアンブロック)

- mixed `calc()` (percentage + length) を `mizchi/css` 0.4.2 で `Dimension::Calc(px, percent)` 化 (#260)。layout 側は既に `Calc` arm 配線済 → css-values の block 系 4 test (`calc-{max,min}-width-block-*`) pass。残 #67 は calc 無関係の `<table border>` 幅 bug。
- cascade を source order で適用し `border` shorthand が後続 `border-*-width` longhand を上書きする bug を修正、`mizchi/css` 0.4.4 (#261, #68 fix)。

### WPT css-values baseline 有効化

- `compat.css-values-baseline` を approved 化。`wpt.json` に css-values を modulePrefixes `["calc-"]` で登録し、`tests/wpt-baselines/css-values.env` に **34/46** を pin。calc サイジング系は 0.4.2 mixed calc (#67) + fixed-table 拡張 (#281) + abspos %height-vs-ICB 修正 (#282 cluster1 のうち calc-in-calc / parenthesis-stack) で回復。残 12 failure は table 余白分配 (#281) / max()・min() / calc-intrinsic / round() / ch-ex / gradient / transform-origin / vertical-align / min-* の別残差で **#282** に集約。
- **abspos 百分率高さ修正** (`layout/block`): 位置指定の祖先を持たない absolute 要素の包含ブロックは ICB（ビューポート）。静的親の auto(0) 高さではなく viewport 高さに対して % / top+bottom を解決するよう修正（CSS 2.1 §10.1）。layout 2435 + renderer 386 green。

### gfx / kagura レンダラ cluster (#272–#280)

crater 内製の gfx software backend を E2E オラクル精度まで引き上げた workstream。geometry-level の paint-tree VRT の上に pixel-level image VRT を追加。`paint.gfx-image-vrt` scenario approved。

- gfx-backed renderer を kagura-style wiring units (`gfx_frame`/`gfx_image`/`gfx_text`/`gfx_bridge`) から assemble + image VRT fixture (#272/#273)。
- overflow clipping を `dst_region` scissor で honor (#274)。
- paint 拡張: opacity / border-radius / box-shadow (#275)。
- 実フォントテキストを per-pixel coverage で描画 (#276) + vendored test font の image-VRT fixture (#277)。
- WebGPU host backend runtime + JS hook bridge、web==software を維持 (#278)。
- Chromium-parity 精度 (#279): paint node offset 累積 bug 0%、linear-gradient 描画、transform rotate 実クアッド、border-radius 50% circle 16.9%→1.9% / per-corner ellipse 8.9%→2.1%。軸並行コンテンツは Chromium と pixel 完全一致。rasterize 駆動の高速化で dashboard e2e -52% (ビット一致保証)。#19 / #47 の paint 側を大きく前進。
- CI: browser gate が js-package を hang させる問題を修正 (#280)。

## Recently landed (2026-05-30 セッション)

approved に flip 済の scenario と closed issue。詳細は git history / 各 PR。

- diagnostic-api クラスタ全完了: `diagnostic.paint-tree-diff` (#23), `diagnostic.css-property-mutation` (#24), `diagnostic.selector-scoped-render` (#25), `protocol.bidi-computed-style` (#26), `diagnostic.css-rule-usage-tracking` (#27) — PR #245/#246/#252/#254
- layout バグ verify-and-lock-in: `bug.flexbox-align-items` (#22), `bug.flexbox-min-width-justify` (#2), `bug.inline-abspos-width-ahem` (#17)
- `compat.css-inline-baseline` (#66 fix → baseline 有効化, PR #250)
- BiDi: auth Phase 2 (#147), async cross-evaluate iframe (#198) — 実装済を確認し close
- renderSelector の bbox を paint tree 由来に修正 (#253, PR #254)
- WPT runner の viewport-skeleton バグ修正 (PR #258): 大型 fixture の後半が skeleton 化され height=0 に潰れていた。`renderHtmlToJsonForWpt` を full-document render に変更 → css-overflow 209→229 (+20)、他モジュール回帰なし
- WPT runner のテキスト計測を Tinos フォント実測化 (#47, PR #267): `char × 0.5` 近似 → opentype.js 実グリフ advance。css-flexbox 261→272 / css-contain 274→282 / css-display 57→64 / css-overflow 229→232。baseline 固定済 (`compat.css-{flexbox,contain,display,overflow}-baseline`)
- filter on inline で abs CB 確立 (PR #257, #64 一部): renderer の `establishes_absolute_containing_block` に `has_filter` 追加
- flaker quarantine `paint-vrt-real-world-ci-latency` を 2026-06-30 へ延長 (PR #256, #79)

## WPT 精度 — 次の高レバレッジ (更新: 2026-06-01)

- **フォント供給は解決済** (#47, PR #267): `wpt-css` runner の `char × fontSize × 0.5` 近似 fallback を opentype.js による実グリフ advance 計測に置換。`CRATER_TEXT_FONT_PATH`/`loadFont` は死んだ経路で、実レバーは `globalThis.__craterMeasureTextIntrinsic` だった。Chromium の既定フォントは Times New Roman なのでメトリック互換の Tinos (OFL) を vendoring (`tests/wpt-fonts/`) — advance 誤差 33% → 0.3%。NotoSansMono (等幅) は既定の比例フォントと不一致で逆効果だったため不採用。
- 改善後の soft-fail モジュール pass率を per-module baseline に固定 (PR #267 由来、`compat.css-*-baseline` scenario / `tests/wpt-baselines/*.env`):

| module | pass (before → pinned) | 残りの主因 |
|---|---|---|
| css-flexbox | 261 → **272/289** | 非テキスト layout 残差 |
| css-contain | 274 → **282/303** | 非テキスト layout 残差 |
| css-display | 57 → **64/79** | 非テキスト layout 残差 |
| css-overflow | 229 → **232/243** | scroll-marker 個別 |
| css-sizing | 85/94 (変化なし) | — |

## Maintenance Rules

- pkspec scenario に reify したら、 該当行をこのファイルから削除する
- scenario の reviewStatus が `approved` になったら、 表の link 列に対応 test を追記する
- 古い計測値は再計測コマンドと日付を必ず添える
- 完了済タスクの実装履歴は git history / docs / issue に寄せる
