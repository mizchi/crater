///|
// Table display-model regression tests split from table_render_test.mbt.

///|
test "quirks_table_cell_inline_size_preserves_table_display_model" {
  let html_str =
    #|<!~quirks>
    #|<style>
    #|  td {
    #|    width: 50px;
    #|    padding: 10px;
    #|    border: 1px solid black;
    #|    box-sizing: border-box;
    #|  }
    #|</style>
    #|<table>
    #|  <tr><td>A</td></tr>
    #|</table>
  let ctx = @renderer.RenderContext::default()
  let node_root = @renderer.render_to_node(html_str, ctx)
  let mut table_node : @node.Node? = None
  for child in node_root.children {
    if child.id == "table" {
      table_node = Some(child)
      break
    }
  }
  let table = match table_node {
    Some(node) => node
    None => {
      inspect(false, content="table_node_not_found")
      return
    }
  }
  let tbody = table.children[0]
  let tr = tbody.children[0]
  let td = tr.children[0]
  inspect(table.style.display, content="Table")
  inspect(table.style.width, content="Auto")
  inspect(tbody.style.display, content="TableRowGroup")
  inspect(tr.style.display, content="TableRow")
  inspect(td.style.display, content="TableCell")

  let layout_root = @renderer.render(html_str, ctx)
  let mut table_layout : @layout_types.Layout? = None
  for child in layout_root.children {
    if child.id == "table" {
      table_layout = Some(child)
      break
    }
  }
  let table_box = match table_layout {
    Some(node) => node
    None => {
      inspect(false, content="table_layout_not_found")
      return
    }
  }
  inspect(table_box.width, content="54")
}

///|
test "mixed_inline_and_table_child_keeps_table_shrink_width" {
  let html_str =
    #|<!doctype html>
    #|<a>Spec</a>
    #|<table><tr><td>A</td></tr></table>
  let ctx = @renderer.RenderContext::default()
  let layout_root = @renderer.render(html_str, ctx)
  let link = layout_root.children[0]
  let table = layout_root.children[1]

  inspect(link.id, content="a")
  inspect(
    link.width,
    content=(
      #|32
    ),
  )
  inspect(table.id, content="table")
  inspect(
    table.width,
    content=(
      #|14
    ),
  )
}

///|
/// Vertical position from the top of the page and height of the boxes `ids`.
fn table_probe(html : String, ids : Array[String]) -> String {
  let out : Array[String] = []
  fn visit(layout : @layout_types.Layout, y : Double) -> Unit {
    let y = y + layout.y
    if ids.contains(layout.id) {
      out.push("\{layout.id}: \{y} h=\{layout.height}")
    }
    for child in layout.children {
      visit(child, y)
    }
  }

  visit(@renderer.render(html, @renderer.RenderContext::default()), 0.0)
  out.join(", ")
}

///|
test "table cell content is aligned by its own height, not the cell height" {
  fn box_in_cell(cell_style : String, after : String) -> String {
    table_probe(
      "<!DOCTYPE html><style>body { margin: 0; } td { padding: 0; }</style><table cellspacing=\"0\"><tr><td style=\"\{cell_style}\"><div id=\"box\" style=\"width:40px;height:60px\"></div>\{after}</td></tr></table>",
      ["div#box"],
    )
  }

  // Taller than the cell: the cell grows and the content starts at its top.
  inspect(
    box_in_cell("height:20px", ""),
    content=(
      #|div#box: 0 h=60
    ),
  )
  inspect(
    box_in_cell("height:20px", "<br>"),
    content=(
      #|div#box: 0 h=60
    ),
  )
  inspect(
    box_in_cell("height:20px;max-height:20px", "<br>"),
    content=(
      #|div#box: 0 h=60
    ),
  )
  // Shorter: `vertical-align` places it.
  inspect(
    box_in_cell("height:200px", ""),
    content=(
      #|div#box: 70 h=60
    ),
  )
  inspect(
    box_in_cell("height:200px", "<br>"),
    content=(
      #|div#box: 60.4 h=60
    ),
  )
  inspect(
    box_in_cell("height:200px;vertical-align:top", "<br>"),
    content=(
      #|div#box: 0 h=60
    ),
  )
  inspect(
    box_in_cell("height:200px;vertical-align:bottom", "<br>"),
    content=(
      #|div#box: 120.8 h=60
    ),
  )
}

///|
test "table cell content is centered next to a taller cell" {
  inspect(
    table_probe(
      "<!DOCTYPE html><style>body { margin: 0; } td { padding: 0; }</style><table cellspacing=\"0\"><tr><td><span style=\"display:inline-block;width:10px;height:40px\" id=\"short\"></span></td><td><div id=\"tall\" style=\"width:10px;height:160px\"></div></td></tr></table>",
      ["span#short", "div#tall"],
    ),
    content=(
      #|span#short: 60 h=40, div#tall: 0 h=160
    ),
  )
}

///|
test "table cell percentage heights resolve against the cell height" {
  inspect(
    table_probe(
      "<!DOCTYPE html><style>body { margin: 0; } td { padding: 0; }</style><table cellspacing=\"0\"><tr><td style=\"height:100px\"><div id=\"half\" style=\"width:10px;height:50%\"></div></td><td style=\"height:100px\"><div id=\"full\" style=\"width:10px;height:100%\"></div></td></tr></table>",
      ["div#half", "div#full"],
    ),
    content=(
      #|div#half: 25 h=50, div#full: 0 h=100
    ),
  )
}

///|
test "table cells ignore min-height and keep the inset of absolute children" {
  inspect(
    table_probe(
      "<!DOCTYPE html><style>body { margin: 0; } td { padding: 0; }</style><table cellspacing=\"0\"><tr><td id=\"cell\" style=\"height:50px;min-height:70px\"><div style=\"width:10px;height:10px\"></div></td></tr></table>",
      ["td#cell"],
    ),
    content=(
      #|td#cell: 0 h=50
    ),
  )
  // `top` places the first box; the static position of the second is centered.
  inspect(
    table_probe(
      "<!DOCTYPE html><style>body { margin: 0; } td { padding: 0; position: relative; height: 50px; } div { position: absolute; width: 10px; height: 10px; }</style><table cellspacing=\"0\"><tr><td><div id=\"top\" style=\"top:5px\"></div><div id=\"static\"></div></td></tr></table>",
      ["div#top", "div#static"],
    ),
    content=(
      #|div#top: 5 h=10, div#static: 25 h=10
    ),
  )
}

///|
test "absolute children of table cells are placed against the cell" {
  fn placed(cell_style : String, content : String, inset : String) -> String {
    table_probe(
      "<!DOCTYPE html><style>body { margin: 0; } td { padding: 0; } #abs { position: absolute; width: 10px; height: 10px; }</style><table cellspacing=\"0\"><tr><td id=\"cell\" style=\"position:relative;\{cell_style}\">\{content}<div id=\"abs\" style=\"\{inset}\"></div></td><td><div style=\"width:10px;height:90px\"></div></td></tr></table>",
      ["td#cell", "div#flow", "div#abs"],
    )
  }

  let flow = "<div id=\"flow\" style=\"width:20px;height:20px\"></div>"
  for cell_style in ["", "height:50px"] {
    // The row is 90px tall; `vertical-align` centers only the content.
    assert_eq(
      placed(cell_style, flow, "top:5px"),
      "td#cell: 0 h=90, div#flow: 35 h=20, div#abs: 5 h=10",
    )
    assert_eq(
      placed(cell_style, flow, "bottom:5px"),
      "td#cell: 0 h=90, div#flow: 35 h=20, div#abs: 75 h=10",
    )
    assert_eq(
      placed(cell_style, "", "bottom:5px"),
      "td#cell: 0 h=90, div#abs: 75 h=10",
    )
  }
  inspect(
    placed("height:90px", flow, "top:50%"),
    content=(
      #|td#cell: 0 h=90, div#flow: 35 h=20, div#abs: 45 h=10
    ),
  )
  inspect(
    placed("height:90px", flow, "bottom:10%"),
    content=(
      #|td#cell: 0 h=90, div#flow: 35 h=20, div#abs: 71 h=10
    ),
  )
  inspect(
    placed("height:90px", flow, "top:5px;bottom:5px;height:auto"),
    content=(
      #|td#cell: 0 h=90, div#flow: 35 h=20, div#abs: 5 h=80
    ),
  )
  // They do not make the cell taller, whatever the content is.
  inspect(
    placed("height:90px", flow, "top:200px"),
    content=(
      #|td#cell: 0 h=90, div#flow: 35 h=20, div#abs: 200 h=10
    ),
  )
  inspect(
    placed("height:90px", "text", "top:200px;height:100%"),
    content=(
      #|td#cell: 0 h=90, div#abs: 200 h=90
    ),
  )
}

///|
test "table default border-spacing applies to both axes" {
  inspect(
    table_probe(
      "<!DOCTYPE html><style>body { margin: 0; } td { padding: 0; }</style><table><tr><td><div id=\"a\" style=\"width:10px;height:10px\"></div></td></tr><tr><td><div id=\"b\" style=\"width:10px;height:10px\"></div></td></tr></table>",
      ["table", "div#a", "div#b"],
    ),
    content=(
      #|table: 0 h=26, div#a: 2 h=10, div#b: 14 h=10
    ),
  )
}

///|
test "tables do not inherit the font size in quirks mode" {
  fn em_box(doctype : String, table_attrs : String) -> String {
    table_probe(
      "\{doctype}<style>body { margin: 0; font-size: 40px; } td { padding: 0; } .own { font-size: 20px; } .mono { font-family: monospace; }</style><table cellspacing=\"0\" \{table_attrs}><tr><td><div id=\"em\" style=\"width:1em;height:1em\"></div></td></tr></table>",
      ["div#em"],
    )
  }

  inspect(
    em_box("<!DOCTYPE html>", ""),
    content=(
      #|div#em: 0 h=40
    ),
  )
  inspect(
    em_box("", ""),
    content=(
      #|div#em: 0 h=16
    ),
  )
  inspect(
    em_box("", "class=\"own\""),
    content=(
      #|div#em: 0 h=20
    ),
  )
  // The default size of the generic monospace family is 13px.
  inspect(
    em_box("", "class=\"mono\""),
    content=(
      #|div#em: 0 h=13
    ),
  )
}

///|
test "monospace size keywords resolve before lengths relative to the font" {
  fn em_box(style : String, sheet : String) -> String {
    table_probe(
      "<!DOCTYPE html><style>body { margin: 0; } \{sheet}</style><div id=\"em\" style=\"\{style}\">x</div>",
      ["div#em"],
    )
  }

  // One em is 13px, in either order and from either source.
  inspect(
    em_box(
      "", "div { font-size: medium; font-family: monospace; height: 2em; }",
    ),
    content=(
      #|div#em: 0 h=26
    ),
  )
  inspect(
    em_box("font-size:medium;font-family:monospace;height:2em", ""),
    content=(
      #|div#em: 0 h=26
    ),
  )
  inspect(
    em_box("height:2em", "div { font-family: monospace; font-size: medium; }"),
    content=(
      #|div#em: 0 h=26
    ),
  )
  // Relative line heights follow the font size, absolute ones do not.
  inspect(
    em_box(
      "", "div { font: 20px monospace; font-size: medium; line-height: 2; }",
    ),
    content=(
      #|div#em: 0 h=26
    ),
  )
  inspect(
    em_box(
      "", "div { line-height: 20px; font-size: medium; font-family: monospace; }",
    ),
    content=(
      #|div#em: 0 h=20
    ),
  )
  // A length that overrides the keyword keeps its value.
  inspect(
    em_box("height:1em", "div { font-size: medium; font: 20px monospace; }"),
    content=(
      #|div#em: 0 h=20
    ),
  )
  inspect(
    em_box("font:20px monospace;height:1em", "div { font-size: medium; }"),
    content=(
      #|div#em: 0 h=20
    ),
  )
  // Other families use 16px.
  inspect(
    em_box("height:1em", "div { font-size: medium; font-family: serif; }"),
    content=(
      #|div#em: 0 h=16
    ),
  )
}
