///|
/// A `LayoutTree` shares immutable nodes with the tree it was made from, and full
/// and incremental layouts share what they measured. Neither may ever show in the
/// result.

///|
fn shared_text(calls : Ref[Int32], width : Double) -> @node.Node {
  @node.Node::text(
    "#text",
    @style.Style::default(),
    {
      func: fn(_width, _height) {
        calls.val += 1
        {
          min_width: width,
          max_width: width,
          min_height: 10.0,
          max_height: 10.0,
        }
      },
    },
    "text",
  )
}

///|
/// A flex column of blocks, each around one text.
fn shared_page(calls : Ref[Int32], blocks : Int32) -> @node.Node {
  let column = {
    ..@style.Style::default(),
    display: @types.Flex,
    flex_direction: @types.Column,
  }
  let block = { ..@style.Style::default(), display: @types.Block, }
  @node.Node::new(
    "page",
    column,
    Array::makei(blocks, i => {
      @node.Node::new("block" + i.to_string(), block, [
        @node.Node::new("inner" + i.to_string(), block, [
          shared_text(calls, 20.0 + i.to_double()),
        ]),
      ])
    }),
  )
}

///|
fn shared_context(
  width : Double,
  height : Double,
) -> @layout_types.LayoutContext {
  {
    available_width: width,
    available_height: Some(height),
    sizing_mode: @layout_types.Definite,
    viewport_width: width,
    viewport_height: height,
    stretch_width: false,
    stretch_height: false,
  }
}

///|
fn shared_full_layout(root : @node.Node) -> @layout_types.Layout {
  @dispatch.reset_intrinsic_cache_for(root, 400.0, 300.0)
  @dispatch.compute_layout(root, shared_context(400.0, 300.0))
}

///|
fn shared_dump(layout : @layout_types.Layout) -> String {
  let children = layout.children.map(shared_dump).join(" ")
  "\{layout.id}(\{layout.x} \{layout.y} \{layout.width} \{layout.height})" +
  (if children == "" { "" } else { "[" + children + "]" })
}

///|
test "a full layout of a tree that was just laid out measures no text again" {
  @dispatch.setup()
  let calls = Ref(0)
  let root = shared_page(calls, 6)
  let drawn = @tree.LayoutTree::from_node(root, 400.0, 300.0).compute_incremental()
  let measured = calls.val
  let full = shared_full_layout(root)
  inspect(measured > 0, content="true")
  inspect(
    calls.val - measured,
    content=(
      #|12
    ),
  )
  assert_eq(shared_dump(full), shared_dump(drawn))
  // The same page as new nodes has nothing to share.
  let fresh_calls = Ref(0)
  let fresh = shared_full_layout(shared_page(fresh_calls, 6))
  inspect(fresh_calls.val > 0, content="true")
  assert_eq(shared_dump(fresh), shared_dump(full))
}

///|
test "changing a layout node leaves the node it was made from alone" {
  @dispatch.setup()
  let build = () => {
    @node.Node::new(
      "row",
      { ..@style.Style::default(), display: @types.Flex, },
      [
        @node.Node::leaf("a", recon_box_style(100.0, 40.0)),
        @node.Node::leaf("b", recon_box_style(80.0, 40.0)),
      ],
    )
  }
  let root = build()
  let tree = @tree.LayoutTree::from_node(root, 400.0, 300.0)
  let before = shared_dump(tree.compute_incremental())
  inspect(
    before,
    content=(
      #|row(0 0 400 40)[a(0 0 100 40) b(100 0 80 40)]
    ),
  )
  // Also when the node is already dirty, and after a conversion to a new node.
  let a = tree.find_node_by_id("a").unwrap()
  a.mark_dirty()
  ignore(a.set_width(150.0))
  inspect(
    shared_dump(tree.compute_full()),
    content=(
      #|row(0 0 400 40)[a(0 0 150 40) b(150 0 80 40)]
    ),
  )
  ignore(a.set_width(200.0))
  inspect(
    shared_dump(tree.compute_full()),
    content=(
      #|row(0 0 400 40)[a(0 0 200 40) b(200 0 80 40)]
    ),
  )
  assert_eq(shared_dump(shared_full_layout(root)), before)
}
