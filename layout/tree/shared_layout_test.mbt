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

///|
test "a layout with another dispatcher reuses nothing of an earlier one" {
  @dispatch.setup()
  // A flex item of a fixed size around one grid, and the same as a block.
  let page = fn(display : @types.Display) {
    @node.Node::new("page", { ..@style.Style::default(), display, }, [
      @node.Node::new("item", recon_box_style(100.0, 40.0), [
        @node.Node::new(
          "grid",
          { ..@style.Style::default(), display: @types.Grid, },
          [@node.Node::leaf("leaf", recon_box_style(30.0, 10.0))],
        ),
      ]),
    ])
  }
  // Moves the contents of every grid down.
  let moved = @node.DispatchFn(fn(node, ctx, dispatch) {
    let layout = @dispatch.compute(node, ctx, dispatch)
    if node.style.display is @types.Grid {
      {
        ..layout,
        children: layout.children.map(child => { ..child, y: child.y + 5.0, }),
      }
    } else {
      layout
    }
  })
  let layouts = fn(display : @types.Display) {
    let root = page(display)
    let ctx = shared_context(400.0, 300.0)
    let drawn = @tree.LayoutTree::from_node(root, 400.0, 300.0).compute_incremental()
    (
      shared_dump(drawn),
      shared_dump(@dispatch.compute(root, ctx, moved)),
      shared_dump(@dispatch.compute_layout(root, ctx)),
    )
  }
  debug_inspect(
    layouts(@types.Flex),
    content=(
      #|(
      #|  "page(0 0 400 40)[item(0 0 100 40)[grid(0 0 100 10)[leaf(0 0 30 10)]]]",
      #|  "page(0 0 400 40)[item(0 0 100 40)[grid(0 0 100 10)[leaf(0 5 30 10)]]]",
      #|  "page(0 0 400 40)[item(0 0 100 40)[grid(0 0 100 10)[leaf(0 0 30 10)]]]",
      #|)
    ),
  )
  debug_inspect(
    layouts(@types.Block),
    content=(
      #|(
      #|  "page(0 0 400 40)[item(0 0 100 40)[grid(0 0 100 10)[leaf(0 0 30 10)]]]",
      #|  "page(0 0 400 40)[item(0 0 100 40)[grid(0 0 100 10)[leaf(0 5 30 10)]]]",
      #|  "page(0 0 400 40)[item(0 0 100 40)[grid(0 0 100 10)[leaf(0 0 30 10)]]]",
      #|)
    ),
  )
}

///|
test "nodes made with one style object do not change each other" {
  @dispatch.setup()
  let measure : @layout_types.MeasureFunc = {
    func: fn(_width, _height) {
      { min_width: 10.0, max_width: 10.0, min_height: 10.0, max_height: 10.0, }
    },
  }
  let build : Array[(String, @style.Style) -> @tree.LayoutNode] = [
    (id, style) => @tree.LayoutNode::leaf(id, style),
    (id, style) => @tree.LayoutNode::new(id, style, []),
    (id, style) => @tree.LayoutNode::with_measure(id, style, measure),
  ]
  for make in build {
    let style = recon_box_style(100.0, 40.0)
    let a = make("a", style)
    let b = make("b", style)
    let root = @tree.LayoutNode::new(
      "row",
      { ..@style.Style::default(), display: @types.Flex, },
      [a, b],
    )
    let tree = @tree.LayoutTree::new(root, 400.0, 300.0)
    ignore(a.set_width(150.0))
    assert_eq(
      shared_dump(tree.compute_full()),
      "row(0 0 400 40)[a(0 0 150 40) b(150 0 100 40)]",
    )
  }
}
