///|
/// Intrinsic sizes are cached by node uid, and uids stay the same across
/// re-renders. A layout must never pick up the size an element had before.

///|
fn cache_test_node(
  dom_id : Int32,
  style : @style.Style,
  children : Array[@node.Node],
) -> @node.Node {
  let node = @node.Node::new("n" + dom_id.to_string(), style, children)
  node.set_dom_id(Some(dom_id))
  node
}

///|
/// A flex row whose first item is sized by its content (`width` wide), followed
/// by a sibling that has to move when that content changes.
fn cache_test_row(width : Double) -> @node.Node {
  let flex = { ..@style.Style::default(), display: @types.Flex, }
  let box = fn(width : Double) {
    {
      ..@style.Style::default(),
      display: @types.Block,
      width: @types.Length(width),
      height: @types.Length(10.0),
    }
  }
  cache_test_node(1, flex, [
    cache_test_node(2, flex, [cache_test_node(3, box(width), [])]),
    cache_test_node(4, box(5.0), []),
  ])
}

///|
fn cache_test_dump(layout : @layout_types.Layout) -> String {
  let children = layout.children.map(cache_test_dump).join(" ")
  "\{layout.id}(\{layout.x} \{layout.width})" +
  (if children == "" { "" } else { "[" + children + "]" })
}

///|
test "full layout ignores intrinsic sizes from an earlier render" {
  let ctx : @layout_types.LayoutContext = {
    available_width: 900.0,
    available_height: None,
    sizing_mode: @layout_types.Definite,
    viewport_width: 900.0,
    viewport_height: 300.0,
    stretch_width: false,
    stretch_height: false,
  }
  let registry = @node.UidRegistry::new()
  let render = fn(width) {
    let root = cache_test_row(width)
    @node.stabilize_uids(root, registry)
    cache_test_dump(@crater-layout.compute_layout_in_context(root, ctx))
  }
  inspect(
    render(200.0),
    content=(
      #|n1(0 900)[n2(0 200)[n3(0 200)] n4(200 5)]
    ),
  )
  inspect(
    render(40.0),
    content=(
      #|n1(0 900)[n2(0 40)[n3(0 40)] n4(40 5)]
    ),
  )
}

///|
test "incremental layout resizes the ancestors of a changed node" {
  @crater-layout.setup()
  let registry = @node.UidRegistry::new()
  let before = cache_test_row(200.0)
  @node.stabilize_uids(before, registry)
  let prev = @tree.LayoutTree::from_node(before, 900.0, 300.0)
  inspect(
    cache_test_dump(prev.compute_incremental()),
    content=(
      #|n1(0 900)[n2(0 200)[n3(0 200)] n4(200 5)]
    ),
  )
  let after = cache_test_row(40.0)
  @node.stabilize_uids(after, registry)
  let changed = after.children[0].children[0].uid
  let next = prev.reconcile_from(
    after,
    prev.flow_dirty_uids([changed]),
    900.0,
    300.0,
  )
  inspect(
    cache_test_dump(next.compute_incremental()),
    content=(
      #|n1(0 900)[n2(0 40)[n3(0 40)] n4(40 5)]
    ),
  )
}
