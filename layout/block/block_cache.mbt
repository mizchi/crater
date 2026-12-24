// Intrinsic-width and incremental block-flow caches and their lifecycle.

///|
/// Calculate max-content width of children for intrinsic sizing
/// This is used when min-width or max-width is max-content/min-content
// Per-render memoization of intrinsic widths. A node's min/max-content width is
// a pure function of (node subtree, parent_width [, parent_content_height]) and
// node.uid is process-unique, so a key of (uid, ...) is stable; the cache is
// only cleared for memory hygiene (see clear_block_intrinsic_caches), never for
// correctness. This collapses the otherwise exponential mutual recursion
// between min/max-content over deep trees (the dominant layout cost on
// text-heavy pages — see #316).
let min_intrinsic_width_cache : Ref[Map[String, Double]] = { val: Map([]), }

///|
let max_intrinsic_width_cache : Ref[Map[String, Double]] = { val: Map([]), }

///|
/// A child's max-content width and the inputs it was computed from.
priv struct MaxContentChildEntry {
  child : @node.Node
  parent_width : Double
  available_height : Double?
  viewport_width : Double
  viewport_height : Double
  width : Double
}

///|
/// Memo of `max_content_width_of_child`, by child uid. A child is measured with
/// very few different inputs, so each uid has a short list to search.
let max_content_child_cache : Ref[Map[Int32, Array[MaxContentChildEntry]]] = {
  val: Map([]),
}

///|
/// Reset the intrinsic-width memoization caches. Called once at the start of a
/// top-level layout so they don't accumulate across renders.
pub fn clear_block_intrinsic_caches() -> Unit {
  min_intrinsic_width_cache.val = Map([])
  max_intrinsic_width_cache.val = Map([])
  max_content_child_cache.val = Map([])
}

///|
/// Block-flow memoization: per-`uid` cache of an in-flow block child's
/// `compute_with_collapse` result (layout + escaping collapse margins), so an
/// incremental relayout can skip recomputing a child whose whole subtree is
/// unchanged. `compute_with_collapse(child, ctx)` is a pure function of the
/// child subtree and the constraint, so reusing it for a clean child under the
/// same constraint is exact — the parent's stacking / shift passes treat a
/// cached result identically to a freshly computed one.
///
/// Correctness gates (both required before reuse): the child is known to have the
/// content the entry was computed from, AND the constraint is the same. The first
/// holds when the incremental driver reports the child clean
/// (`@node.node_is_clean(uid)` — its subtree did not change; `uid`s are stabilized
/// across rebuilds by the reconcile registry, so an entry keeps tracking the same
/// element), or when it is the very node of the entry, because a node never
/// changes. The latter also serves a full layout of a tree that an incremental
/// layout has just drawn, such as the one for the accessibility tree.
///
/// The cache is populated only while an incremental layout is active
/// (`@node.node_incremental_active()`): other layouts have no later pass to save
/// the results for. It is used only with the default dispatcher
/// (`@node.with_default_dispatch`), which incremental layouts have too.
priv struct BlockFlowCacheEntry {
  child : @node.Node
  ctx : @layout_types.LayoutContext
  result : LayoutWithCollapse
}

///|
let block_flow_cache : Ref[Map[Int32, BlockFlowCacheEntry]] = { val: Map([]), }

///|
let block_flow_cache_hits : Ref[Int32] = { val: 0, }

///|
/// Number of in-flow block children served from the block-flow cache since the
/// last `reset_block_flow_cache_hits`. For tests / perf characterization.
pub fn block_flow_cache_hit_count() -> Int32 {
  block_flow_cache_hits.val
}

///|
/// Reset the block-flow cache hit counter (tests / perf characterization).
pub fn reset_block_flow_cache_hits() -> Unit {
  block_flow_cache_hits.val = 0
}

///|
/// Drop the whole block-flow memoization cache (memory hygiene / test isolation).
pub fn clear_block_flow_cache() -> Unit {
  block_flow_cache.val = Map([])
  block_flow_cache_hits.val = 0
}

///|
/// Compute an in-flow block child's layout, reusing the cached
/// `compute_with_collapse` result when the child's subtree is unchanged
/// (see `block_flow_cache`). On a miss it computes and (while incremental is
/// active) stores the result.
fn compute_block_child_memoized(
  child : @node.Node,
  ctx : @layout_types.LayoutContext,
  warnings : Array[@layout_types.LayoutWarning],
  dispatch : @node.DispatchFn,
) -> LayoutWithCollapse {
  match block_flow_cache.val.get(child.uid) {
    Some(entry) =>
      if @node.is_default_dispatch_running() &&
        (physical_equal(entry.child, child) || @node.node_is_clean(child.uid)) &&
        entry.ctx == ctx {
        block_flow_cache_hits.val = block_flow_cache_hits.val + 1
        return entry.result
      }
    None => ()
  }
  let warnings_before = warnings.length()
  let raw = compute_with_collapse(child, ctx, warnings, dispatch)
  let snapped = apply_initial_scroll_snap(child, raw.layout)
  // `apply_initial_scroll_snap` hands its input straight back for any child
  // without overflow alignment or mandatory scroll snap (nearly all of them),
  // so rebuilding the record unconditionally allocated one
  // `LayoutWithCollapse` per block child per render for no change at all.
  let result = if physical_equal(snapped, raw.layout) {
    raw
  } else {
    { ..raw, layout: snapped, }
  }
  // A cached result cannot report its warnings again, so one that has any is
  // computed every time.
  if @node.node_incremental_active() && warnings.length() == warnings_before {
    block_flow_cache.val[child.uid] = { child, ctx, result, }
  }
  result
}
