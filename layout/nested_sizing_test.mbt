///|
/// Sizing by content asks for the size of nested boxes several times per level.
/// These tests count how often the innermost text is measured: the count has to
/// grow with the depth of the nesting, not multiply at every level.

///|
/// `depth` boxes of the given style around one 30x10 text. `calls` counts how
/// often the text is measured.
fn nested_boxes(
  depth : Int32,
  style : @style.Style,
  calls : Ref[Int32],
) -> @node.Node {
  let mut node = @node.Node::text(
    "#text",
    @style.Style::default(),
    {
      func: fn(_width, _height) {
        calls.val += 1
        {
          min_width: 30.0,
          max_width: 30.0,
          min_height: 10.0,
          max_height: 10.0,
        }
      },
    },
    "text",
  )
  for i in 0..<depth {
    node = @node.Node::new("box" + i.to_string(), style, [node])
  }
  node
}

///|
/// Innermost width, total height and number of measurements for one layout
fn measure_nested(
  depth : Int32,
  style : @style.Style,
) -> (Double, Double, Int32) {
  let calls = Ref(0)
  let root = @node.Node::new(
    "root",
    { ..@style.Style::default(), display: @types.Block, },
    [nested_boxes(depth, style, calls)],
  )
  let layout = @crater-layout.compute_layout_in_context(root, {
    available_width: 900.0,
    available_height: None,
    sizing_mode: @layout_types.Definite,
    viewport_width: 900.0,
    viewport_height: 300.0,
    stretch_width: false,
    stretch_height: false,
  })
  let mut inner = layout
  while inner.children.length() > 0 {
    inner = inner.children[0]
  }
  (inner.width, layout.height, calls.val)
}

///|
test "nested grids are not laid out again for every sizing question" {
  let grid = { ..@style.Style::default(), display: @types.Grid, }
  debug_inspect(
    measure_nested(2, grid),
    content=(
      #|(900, 10, 54)
    ),
  )
  debug_inspect(
    measure_nested(4, grid),
    content=(
      #|(900, 10, 117)
    ),
  )
  debug_inspect(
    measure_nested(8, grid),
    content=(
      #|(900, 10, 117)
    ),
  )
}

///|
test "nested boxes sized by their content are measured once per constraint" {
  let shrink = { ..@style.Style::default(), display: @types.InlineBlock, }
  debug_inspect(
    measure_nested(2, shrink),
    content=(
      #|(24, 10, 14)
    ),
  )
  debug_inspect(
    measure_nested(4, shrink),
    content=(
      #|(24, 10, 26)
    ),
  )
  debug_inspect(
    measure_nested(8, shrink),
    content=(
      #|(24, 10, 50)
    ),
  )
}

///|
test "nested blocks in a flex column are not measured again at every level" {
  // Each level asks for the height of its content at a known width.
  let calls = fn(depth : Int32) {
    let calls = Ref(0)
    let block = { ..@style.Style::default(), display: @types.Block, }
    let column = {
      ..@style.Style::default(),
      display: @types.Flex,
      flex_direction: @types.Column,
    }
    let root = @node.Node::new("root", column, [
      nested_boxes(depth, block, calls),
    ])
    let layout = @crater-layout.compute_layout_in_context(root, {
      available_width: 900.0,
      available_height: None,
      sizing_mode: @layout_types.Definite,
      viewport_width: 900.0,
      viewport_height: 300.0,
      stretch_width: false,
      stretch_height: false,
    })
    (layout.height, calls.val)
  }
  debug_inspect(
    (calls(2), calls(4), calls(8), calls(16)),
    content=(
      #|((10, 7), (10, 7), (10, 7), (10, 7))
    ),
  )
}
