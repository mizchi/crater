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
