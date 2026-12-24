///|
/// Incremental layout computation with per-node caching

///|
/// Global cache for mapping uid -> LayoutNode during incremental computation
/// This enables child nodes to use their cached layouts
let layout_node_cache_map : Ref[Map[Int32, LayoutNode]] = { val: {}, }

///|
/// Global stats reference for cache tracking during dispatch
let global_cache_stats : Ref[CacheStats?] = { val: None, }

///|
/// Extended constraint space for cache comparison
pub struct ConstraintSpace {
  available_width : Double
  available_height : Double?
  sizing_mode : @layout_types.SizingMode
  // For percentage resolution
  parent_width : Double
  parent_height : Double?
  // Viewport dimensions for viewport-relative units
  viewport_width : Double
  viewport_height : Double
}

///|
pub fn ConstraintSpace::new(
  available_width : Double,
  available_height : Double?,
  sizing_mode : @layout_types.SizingMode,
  parent_width : Double,
  parent_height : Double?,
  viewport_width~ : Double = 0.0,
  viewport_height~ : Double = 0.0,
) -> ConstraintSpace {
  {
    available_width,
    available_height,
    sizing_mode,
    parent_width,
    parent_height,
    viewport_width,
    viewport_height,
  }
}

///|
/// Convert to LayoutContext for existing compute functions
pub fn ConstraintSpace::to_context(
  self : ConstraintSpace,
) -> @layout_types.LayoutContext {
  {
    available_width: self.available_width,
    available_height: self.available_height,
    sizing_mode: self.sizing_mode,
    viewport_width: self.viewport_width,
    viewport_height: self.viewport_height,
    stretch_width: false,
    stretch_height: false,
  }
}

///|
/// Convert to ConstraintKey for cache lookup
pub fn ConstraintSpace::to_key(self : ConstraintSpace) -> ConstraintKey {
  ConstraintKey::new(
    self.available_width,
    self.available_height,
    self.sizing_mode,
  )
}

///|
/// Check if node can use cached layout under given constraint
/// Returns true if:
/// 1. Node has cached layout
/// 2. Constraint matches (considering style dependencies)
fn can_use_cache(node : LayoutNode, constraint : ConstraintSpace) -> Bool {
  // If node is dirty, cannot use cache
  if node.dirty {
    return false
  }

  // Check if we have a cache
  let cache = match node.cached_layout {
    Some(c) => c
    None => return false
  }

  // Check constraint compatibility based on style
  let style = node.style

  // Fixed width doesn't depend on available width
  let width_ok = match style.width {
    @types.Length(_) => true
    @types.Percent(p) => {
      // Percent depends on parent width
      let cached_parent = cache.constraint.available_width
      (constraint.parent_width * p - cached_parent).abs() < 0.001
    }
    @types.Calc(px, p) => {
      let cached_parent = cache.constraint.available_width
      (constraint.parent_width * p + px - cached_parent).abs() < 0.001
    }
    @types.MathFn(__mop, __mterms) => {
      let cached_parent = cache.constraint.available_width
      (@types.apply_math_op(
        __mop,
        __mterms.map(fn(__t) { constraint.parent_width * __t.1 + __t.0 }),
      ) -
      cached_parent).abs() <
      0.001
    }
    @types.Auto =>
      // Auto depends on available width
      (constraint.available_width - cache.constraint.available_width).abs() <
      0.001
    @types.MinContent | @types.MaxContent | @types.FitContent(_) =>
      // Intrinsic sizing depends on available width for constraint
      (constraint.available_width - cache.constraint.available_width).abs() <
      0.001
  }
  if !width_ok {
    return false
  }

  // Fixed height doesn't depend on available height
  let height_ok = match style.height {
    @types.Length(_) => true
    @types.Percent(p) =>
      // Percent depends on parent height
      match (constraint.parent_height, cache.constraint.available_height) {
        (Some(ph), Some(ch)) => (ph * p - ch).abs() < 0.001
        (None, None) => true
        _ => false
      }
    @types.Calc(px, p) =>
      match (constraint.parent_height, cache.constraint.available_height) {
        (Some(ph), Some(ch)) => (ph * p + px - ch).abs() < 0.001
        (None, None) => true
        _ => false
      }
    @types.MathFn(__mop, __mterms) =>
      match (constraint.parent_height, cache.constraint.available_height) {
        (Some(ph), Some(ch)) =>
          (@types.apply_math_op(
            __mop,
            __mterms.map(fn(__t) { ph * __t.1 + __t.0 }),
          ) -
          ch).abs() <
          0.001
        (None, None) => true
        _ => false
      }
    @types.Auto =>
      // Auto may depend on available height
      match (constraint.available_height, cache.constraint.available_height) {
        (Some(a), Some(b)) => (a - b).abs() < 0.001
        (None, None) => true
        _ => false
      }
    @types.MinContent | @types.MaxContent | @types.FitContent(_) =>
      // Intrinsic sizing depends on available height
      match (constraint.available_height, cache.constraint.available_height) {
        (Some(a), Some(b)) => (a - b).abs() < 0.001
        (None, None) => true
        _ => false
      }
  }
  if !height_ok {
    return false
  }

  // Sizing mode must match
  constraint.sizing_mode == cache.constraint.sizing_mode
}

///|
/// Statistics for cache performance
pub struct CacheStats {
  mut cache_hits : Int32
  mut cache_misses : Int32
  mut nodes_computed : Int32
}

///|
pub fn CacheStats::new() -> CacheStats {
  { cache_hits: 0, cache_misses: 0, nodes_computed: 0, }
}

///|
pub fn CacheStats::hit_rate(self : CacheStats) -> Double {
  let total = self.cache_hits + self.cache_misses
  if total == 0 {
    0.0
  } else {
    self.cache_hits.to_double() / total.to_double()
  }
}

///|
/// Compute layout for a LayoutNode with caching
/// This wraps the existing compute functions with cache logic
pub fn compute_node(
  node : LayoutNode,
  constraint : ConstraintSpace,
  stats : CacheStats,
) -> @layout_types.Layout {
  stats.nodes_computed = stats.nodes_computed + 1

  // Fast path: no dirty flags and constraint matches cache
  if can_use_cache(node, constraint) && !node.children_dirty {
    stats.cache_hits = stats.cache_hits + 1
    match node.cached_layout {
      Some(cache) => return cache.result
      None => () // Shouldn't happen, but fallback to compute
    }
  }

  // Optimization: if constraint matches and children_dirty but
  // all children's cached sizes match cached layout's children sizes,
  // we can use the cached result (children didn't actually change size)
  if node.children_dirty && !node.dirty && can_use_cache(node, constraint) {
    match node.cached_layout {
      Some(cache) =>
        if children_sizes_match(node, cache.result) {
          stats.cache_hits = stats.cache_hits + 1
          // Clear children_dirty since we verified sizes match
          node.children_dirty = false
          return cache.result
        }
      None => ()
    }
  }
  stats.cache_misses = stats.cache_misses + 1

  // Convert to Node and compute using existing algorithm with cache-aware dispatch
  let immutable_node = node.to_node()
  let ctx = constraint.to_context()

  // Create a cache-aware dispatch function that checks LayoutNode cache
  fn make_cached_dispatch() -> @node.DispatchFn {
    @node.DispatchFn(fn(n, c, dispatch) {
      // Try cache by uid first
      match try_cache_by_uid(n.uid, c) {
        Some(cached) => cached
        None => {
          // Count cache miss for child nodes
          match global_cache_stats.val {
            Some(s) => s.cache_misses = s.cache_misses + 1
            None => ()
          }
          let result = @dispatch.compute(n, c, dispatch)
          // Update cache after computation
          update_cache_by_uid(n.uid, c, result)
          result
        }
      }
    })
  }

  let result = @node.with_default_dispatch(() => {
    @dispatch.compute(immutable_node, ctx, make_cached_dispatch())
  })

  // Cache the result
  node.cached_layout = Some({ constraint: constraint.to_key(), result, })

  // Sync child caches from computed result
  sync_child_caches(node, result)

  // Clear dirty flags
  node.clear_dirty()
  result
}

///|
/// Check if we can use cache for a node based on uid lookup
fn try_cache_by_uid(
  uid : Int32,
  ctx : @layout_types.LayoutContext,
) -> @layout_types.Layout? {
  let map = layout_node_cache_map.val
  match map.get(uid) {
    Some(layout_node) => {
      // Create constraint from context
      let constraint = ConstraintSpace::new(
        ctx.available_width,
        ctx.available_height,
        ctx.sizing_mode,
        ctx.available_width,
        ctx.available_height,
      )
      // Check cache
      if can_use_cache(layout_node, constraint) && !layout_node.children_dirty {
        match global_cache_stats.val {
          Some(stats) => stats.cache_hits = stats.cache_hits + 1
          None => ()
        }
        match layout_node.cached_layout {
          Some(cache) => return Some(cache.result)
          None => ()
        }
      }
    }
    None => ()
  }
  None
}

///|
/// Update cache for a node after computation
fn update_cache_by_uid(
  uid : Int32,
  ctx : @layout_types.LayoutContext,
  result : @layout_types.Layout,
) -> Unit {
  let map = layout_node_cache_map.val
  match map.get(uid) {
    Some(layout_node) => {
      let constraint_key = ConstraintKey::new(
        ctx.available_width,
        ctx.available_height,
        ctx.sizing_mode,
      )
      layout_node.cached_layout = Some({ constraint: constraint_key, result, })
      layout_node.clear_dirty()
    }
    None => ()
  }
}

///|
/// Cached dispatch function - wraps original dispatcher with cache logic
fn cached_dispatch(
  original : @node.LayoutDispatchFunc,
  node : @node.Node,
  ctx : @layout_types.LayoutContext,
) -> @layout_types.Layout {
  // Try cache first
  match try_cache_by_uid(node.uid, ctx) {
    Some(cached) => cached
    None => {
      // Cache miss - compute using original dispatcher
      match global_cache_stats.val {
        Some(stats) => stats.cache_misses = stats.cache_misses + 1
        None => ()
      }
      let @node.LayoutDispatchFunc(f) = original
      let result = f(node, ctx)
      // Update cache
      update_cache_by_uid(node.uid, ctx, result)
      result
    }
  }
}

///|
/// Drop the cached intrinsic sizes of every node that has to be laid out again.
///
/// An intrinsic size covers the whole subtree, so a change invalidates it for the
/// changed node and for all of its ancestors. `mark_dirty` only clears the changed
/// node; ancestors are the `children_dirty` ones. Nodes of a freshly built tree
/// all start dirty, which also covers a uid that an earlier page already used.
fn invalidate_stale_intrinsic_sizes(tree : LayoutTree) -> Unit {
  if !tree.root.needs_layout() {
    return
  }
  tree.node_map.each(fn(uid, node) {
    if node.dirty || node.children_dirty {
      @dispatch.clear_intrinsic_cache_for_node(uid)
    }
  })
  @dispatch.clear_block_intrinsic_caches()
}

///|
/// Check if all children's cached sizes match the given layout's children sizes
/// Returns true if sizes match AND no children are dirty
/// (dirty children might compute to different sizes)
fn children_sizes_match(
  node : LayoutNode,
  layout : @layout_types.Layout,
) -> Bool {
  if node.children.length() != layout.children.length() {
    return false
  }
  for i = 0; i < node.children.length(); i = i + 1 {
    let child_node = node.children[i]
    let expected_layout = layout.children[i]

    // If child or any of its descendants is dirty, sizes might change
    // Optimization: Use dirty flags directly instead of recursive traversal
    // children_dirty flag already tracks whether any descendant is dirty
    if child_node.dirty || child_node.children_dirty {
      return false
    }
    match child_node.cached_layout {
      Some(cache) =>
        if (cache.result.width - expected_layout.width).abs() > 0.001 ||
          (cache.result.height - expected_layout.height).abs() > 0.001 {
          return false
        }
      None => return false
    }
  }
  true
}

///|
/// Sync computed layout results back to LayoutNode child caches
/// This enables cache hits on subsequent computations
fn sync_child_caches(node : LayoutNode, layout : @layout_types.Layout) -> Unit {
  // Match children by index
  let len = if node.children.length() < layout.children.length() {
    node.children.length()
  } else {
    layout.children.length()
  }
  for i = 0; i < len; i = i + 1 {
    let child_node = node.children[i]
    let child_layout = layout.children[i]

    // Create constraint key based on computed size
    let child_key = ConstraintKey::new(
      child_layout.width,
      Some(child_layout.height),
      @layout_types.Definite,
    )

    // Update child cache
    child_node.cached_layout = Some({
      constraint: child_key,
      result: child_layout,
    })
    child_node.clear_dirty()

    // Recursively sync grandchildren
    sync_child_caches(child_node, child_layout)
  }
}

///|
/// Compute layout for entire tree with incremental optimization
/// Uses cached dispatcher to enable child-level cache hits
pub fn compute_tree_incremental(
  tree : LayoutTree,
  stats : CacheStats,
) -> @layout_types.Layout {
  // 1. Use tree's node_map directly instead of rebuilding
  // This is a major optimization: O(1) instead of O(n) tree traversal
  layout_node_cache_map.val = tree.node_map

  // 1b. Drop intrinsic sizes that may describe old content.
  invalidate_stale_intrinsic_sizes(tree)

  // 2. Set up global stats reference
  global_cache_stats.val = Some(stats)

  // 2b. Install the subtree-clean predicate so block-flow memoization
  // (layout/block) can reuse a clean child's cached `compute_with_collapse`
  // result. A node is reusable iff neither it nor any descendant changed —
  // `children_dirty` propagates descendant changes up, so `!dirty &&
  // !children_dirty` is exactly "whole subtree unchanged".
  let node_map = tree.node_map
  @node.set_node_clean_predicate(fn(uid) {
    match node_map.get(uid) {
      Some(n) => !n.dirty && !n.children_dirty
      None => false
    }
  })

  // 3. Save original dispatcher and set up cached dispatcher
  let original_dispatcher = @node.get_layout_dispatcher()
  match original_dispatcher {
    Some(original) => {
      let cached = @node.LayoutDispatchFunc(fn(node, ctx) {
        cached_dispatch(original, node, ctx)
      })
      @node.set_layout_dispatcher(cached)
    }
    None => ()
  }

  // 4. Compute layout
  let constraint = ConstraintSpace::new(
    tree.viewport_width,
    Some(tree.viewport_height),
    @layout_types.Definite,
    tree.viewport_width,
    Some(tree.viewport_height),
    viewport_width=tree.viewport_width,
    viewport_height=tree.viewport_height,
  )
  let misses_before = stats.cache_misses
  let result = compute_node(tree.root, constraint, stats)
  // Unless the root came from its cache, the intrinsic sizes now describe the
  // node it was converted to.
  if stats.cache_misses > misses_before && tree.root.source is Some(root) {
    @dispatch.note_sized_tree(root, tree.viewport_width, tree.viewport_height)
  }

  // 5. Restore original dispatcher and clean up
  match original_dispatcher {
    Some(d) => @node.set_layout_dispatcher(d)
    None => ()
  }
  @node.clear_node_clean_predicate()
  global_cache_stats.val = None
  layout_node_cache_map.val = {}
  result
}

///|
/// Compute with stats tracking (for testing/debugging)
pub fn LayoutTree::compute_with_stats(
  self : LayoutTree,
  stats : CacheStats,
) -> @layout_types.Layout {
  compute_tree_incremental(self, stats)
}
