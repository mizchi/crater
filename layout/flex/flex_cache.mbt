///|
/// Flex layout cache and support records
///
/// Keeps intrinsic/resolved style caches out of the main flex algorithm file.

///|
/// Layout with DOM index for sorting
priv struct IndexedLayout {
  dom_index : Int32
  layout : @layout_types.Layout
}

///|
priv struct SimpleFixedLeafFlexItem {
  node : @node.Node
  width : Double
  height : Double
}

///|
/// Session-scoped cache for intrinsic size computation.
/// Key: (node_uid * 2 + is_row_flag)
/// This dramatically reduces redundant calculations in deep nesting.
priv struct IntrinsicCache {
  data : Map[Int32, Double]
}

///|
fn IntrinsicCache::new() -> IntrinsicCache {
  { data: {}, }
}

///|
/// Global intrinsic cache that persists across incremental layout updates.
/// This avoids recomputing intrinsic sizes for unchanged nodes.
let global_intrinsic_cache : Ref[Map[Int32, Double]] = { val: {}, }

///|
/// The size of a node on one axis for a given size on the other one.
priv struct ConstrainedIntrinsicSize {
  node : @node.Node
  is_row : Bool
  available_cross : Double
  size : Double
}

///|
/// Constrained intrinsic sizes, by node uid.
///
/// A flex container asks for the height of an item at a given width, and the
/// answer walks the whole subtree. Every container below asks again, so without
/// a memo a node is measured once per ancestor. A node is measured with very few
/// different inputs, so each uid has a short list to search. Entries compare the
/// node itself: a node never changes, so an entry cannot describe old content.
/// Like `nested_layout_cache`, it is used only with the default dispatcher
/// (`@node.with_default_dispatch`).
priv struct ConstrainedIntrinsicCache {
  mut data : Map[Int32, Array[ConstrainedIntrinsicSize]]
}

///|
let constrained_intrinsic_cache : ConstrainedIntrinsicCache = { data: Map([]), }

///|
fn ConstrainedIntrinsicCache::get(
  self : ConstrainedIntrinsicCache,
  node : @node.Node,
  is_row : Bool,
  available_cross : Double,
) -> Double? {
  guard @node.is_default_dispatch_running() &&
    self.data.get(node.uid) is Some(entries) else {
    return None
  }
  for entry in entries {
    if physical_equal(entry.node, node) &&
      entry.is_row == is_row &&
      entry.available_cross == available_cross {
      return Some(entry.size)
    }
  }
  None
}

///|
fn ConstrainedIntrinsicCache::set(
  self : ConstrainedIntrinsicCache,
  node : @node.Node,
  is_row : Bool,
  available_cross : Double,
  size : Double,
) -> Unit {
  if !@node.is_default_dispatch_running() {
    return
  }
  let entry : ConstrainedIntrinsicSize = {
    node,
    is_row,
    available_cross,
    size,
  }
  match self.data.get(node.uid) {
    Some(entries) => entries.push(entry)
    None => self.data[node.uid] = [entry]
  }
}

///|
/// Drop the constrained intrinsic sizes, so that they do not pile up across
/// layouts.
pub fn clear_constrained_intrinsic_cache() -> Unit {
  constrained_intrinsic_cache.data = Map([])
}

///|
/// Clear intrinsic cache entries for a specific node.
/// Call this when a node is marked dirty.
pub fn clear_intrinsic_cache_for_node(uid : Int32) -> Unit {
  let cache = global_intrinsic_cache.val
  // Clear both width and height entries (uid*2 and uid*2+1)
  cache.remove(uid * 2)
  cache.remove(uid * 2 + 1)
}

///|
/// Clear intrinsic cache for a node and all its descendants.
/// More efficient than clearing entries one by one.
pub fn clear_intrinsic_cache_for_subtree(node : @node.Node) -> Unit {
  clear_intrinsic_cache_for_node(node.uid)
  for child in node.children {
    clear_intrinsic_cache_for_subtree(child)
  }
}

///|
/// Reset the global intrinsic cache entirely.
/// Call this for a full re-layout.
pub fn reset_intrinsic_cache() -> Unit {
  global_intrinsic_cache.val = {}
  clear_constrained_intrinsic_cache()
}

///|
/// Detect whether a subtree contains a table element with percentage width.
/// Such descendants need a definite containing block width during flex base-size
/// resolution to avoid collapsing to border-box minimums.
fn has_percent_width_table_descendant(node : @node.Node) -> Bool {
  for child in node.children {
    let is_table = child.style.display == @types.Table ||
      child.style.display == @types.InlineTable
    let has_percent_width = match child.style.width {
      @types.Percent(_) => true
      _ => false
    }
    if is_table && has_percent_width {
      return true
    }
    if has_percent_width_table_descendant(child) {
      return true
    }
  }
  false
}

///|
fn has_flex_grow_descendant(node : @node.Node) -> Bool {
  for child in node.children {
    if child.style.flex_grow > 0.0 {
      return true
    }
    if has_flex_grow_descendant(child) {
      return true
    }
  }
  false
}

///|
fn IntrinsicCache::get(
  self : IntrinsicCache,
  node_uid : Int32,
  is_row : Bool,
) -> Double? {
  let key = node_uid * 2 + (if is_row { 1 } else { 0 })
  // Check session cache first, then global cache
  match self.data.get(key) {
    Some(v) => Some(v)
    None => global_intrinsic_cache.val.get(key)
  }
}

///|
fn IntrinsicCache::set(
  self : IntrinsicCache,
  node_uid : Int32,
  is_row : Bool,
  value : Double,
) -> Unit {
  let key = node_uid * 2 + (if is_row { 1 } else { 0 })
  // Update both session and global cache
  self.data.set(key, value)
  global_intrinsic_cache.val.set(key, value)
}

///|
/// The layout of a flex item's contents and the inputs it was computed from.
priv struct NestedLayoutEntry {
  node : @node.Node
  ctx : @layout_types.LayoutContext
  percent_base_width : Double
  result : @layout_types.Layout
}

///|
/// Latest `compute_nested` result per node uid: the counterpart for flex items of
/// the block-flow cache in `layout/block`.
///
/// It lets a full layout of a tree that an incremental layout has just drawn,
/// such as the one for the accessibility tree, reuse those results. Entries
/// compare the node itself: a node never changes, so an entry cannot describe old
/// content. The cache is populated only while an incremental layout is active;
/// other layouts have no later pass to save the results for.
let nested_layout_cache : Ref[Map[Int32, NestedLayoutEntry]] = { val: Map([]), }

///|
/// Drop the nested layouts of flex items (memory hygiene / test isolation).
pub fn clear_nested_layout_cache() -> Unit {
  nested_layout_cache.val = Map([])
}
