///|
/// The styles of siblings are computed once and shared between everything that
/// needs them: counters, the node itself, and the white space next to it.

///|
/// The nodes in document order: texts with their quotes, elements with their width.
fn sibling_style_dump(html : String) -> String {
  let out : Array[String] = []
  fn walk(node : @node.Node) -> Unit {
    out.push(
      match node.text {
        Some(text) => "'\{text}'"
        None => "\{node.id}=\{node.style.width}"
      },
    )
    for child in node.children {
      walk(child)
    }
  }

  walk(@renderer.render_to_node(html, @renderer.RenderContext::default()))
  out.join(" ")
}

///|
test "white space sees the style that its neighbors get from sibling selectors" {
  let html =
    #|<style>
    #|i { display: block }
    #|b + i, i:nth-child(3) { display: inline }
    #|</style>
    #|<p><b id="b1">x</b> <i id="i1">y</i> <i id="i2">z</i> <i id="i3">w</i></p>
  inspect(
    sibling_style_dump(html),
    content=(
      #|body=Auto p=Auto b#b1=Auto 'x' ' ' i#i1=Auto 'y' ' ' i#i2=Auto 'z' i#i3=Auto 'w'
    ),
  )
}

///|
test "elements after skipped ones and texts keep their place among the siblings" {
  let html =
    #|<style>
    #|p { width: 1px }
    #|p:nth-child(2) { width: 2px }
    #|p + p { width: 3px }
    #|p:last-child { width: 4px }
    #|</style>
    #|<div>text<p id="a"></p><script>1</script><span id="s">s</span> <p id="b"></p><p id="c"></p>
    #|<p id="d"></p></div>
  inspect(
    sibling_style_dump(html),
    content=(
      #|body=Auto div=Auto 'text' p#a=Length(1) span#s=Auto 's' p#b=Length(1) p#c=Length(3) p#d=Length(4)
    ),
  )
}

///|
test "elements that look alike share nothing across documents" {
  let page = fn(css : String) {
    sibling_style_dump(
      "<style>\{css}</style><div><span class=\"x\">a</span><span class=\"x\">b</span></div>",
    )
  }
  let inline = page("span { color: red }")
  let block = page(".x { display: block; width: 7px }")
  inspect(
    inline,
    content=(
      #|body=Auto div=Auto span.x=Auto 'a' span.x=Auto 'b'
    ),
  )
  inspect(
    block,
    content=(
      #|body=Auto div=Auto span.x=Length(7) 'a' span.x=Length(7) 'b'
    ),
  )
  assert_eq(page("span { color: red }"), inline)
}
