// Memoization of nested grid layouts within one outermost grid layout.

///|
/// One computed grid layout together with everything it was computed from.
priv struct GridLayoutMemoEntry {
  node : @node.Node
  available_width : Double
  available_height : Double
  width_is_extrinsically_definite : Bool
  height_is_extrinsically_definite : Bool
  sizing_mode : @layout_types.SizingMode
  is_block_level : Bool
  viewport_width : Double
  viewport_height : Double
  result : @layout_types.Layout
}

///|
/// Layouts of the grids below the outermost grid being laid out, by node uid.
/// `None` while no grid layout is running.
///
/// Track sizing asks for the min- and max-content size of every item, several
/// times per item, and for an item that contains a grid each answer is a full
/// layout of that grid. Without a memo the work multiplies at every level of
/// nesting. Nodes do not change while a layout runs, so within the outermost
/// call a grid with the same inputs always has the same layout. Nothing is kept
/// after that call, so there is nothing to invalidate between renders.
let grid_layout_memo : Ref[Map[Int32, Array[GridLayoutMemoEntry]]?] = {
  val: None,
}

///|
/// Drop the memo. It is already empty between layouts, unless a layout was
/// aborted half-way; a top-level layout calls this so that it cannot see the
/// leftovers.
pub fn clear_grid_layout_memo() -> Unit {
  grid_layout_memo.val = None
}

///|
/// Internal grid layout computation with explicit definiteness flags
fn compute_grid_layout_internal(
  node : @node.Node,
  available_width : Double,
  available_height : Double,
  width_is_extrinsically_definite : Bool,
  height_is_extrinsically_definite : Bool,
  sizing_mode : @layout_types.SizingMode,
  is_block_level : Bool,
  viewport_width : Double,
  viewport_height : Double,
  dispatch : @node.DispatchFn,
) -> @layout_types.Layout {
  fn compute() {
    compute_grid_layout_uncached(
      node, available_width, available_height, width_is_extrinsically_definite, height_is_extrinsically_definite,
      sizing_mode, is_block_level, viewport_width, viewport_height, dispatch,
    )
  }

  guard grid_layout_memo.val is Some(memo) else {
    // Outermost grid: open a memo for the grids below it.
    grid_layout_memo.val = Some(Map([]))
    let result = compute()
    grid_layout_memo.val = None
    return result
  }
  let entries = match memo.get(node.uid) {
    Some(entries) => entries
    None => {
      let entries : Array[GridLayoutMemoEntry] = []
      memo[node.uid] = entries
      entries
    }
  }
  for entry in entries {
    if physical_equal(entry.node, node) &&
      entry.available_width == available_width &&
      entry.available_height == available_height &&
      entry.width_is_extrinsically_definite == width_is_extrinsically_definite &&
      entry.height_is_extrinsically_definite == height_is_extrinsically_definite &&
      entry.sizing_mode == sizing_mode &&
      entry.is_block_level == is_block_level &&
      entry.viewport_width == viewport_width &&
      entry.viewport_height == viewport_height {
      return entry.result
    }
  }
  let result = compute()
  entries.push({
    node,
    available_width,
    available_height,
    width_is_extrinsically_definite,
    height_is_extrinsically_definite,
    sizing_mode,
    is_block_level,
    viewport_width,
    viewport_height,
    result,
  })
  result
}
