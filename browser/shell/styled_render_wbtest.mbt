///|
/// One page view needs the cascade result in several passes. These tests pin when
/// it is shared, when it must be rebuilt, and that sharing it (or rendering an
/// unrelated page first) never changes the geometry.

///|
/// A flex row whose first item takes its width from its content.
fn styled_render_test_page(width : Int32) -> String {
  "<html><body style=\"margin:0\"><div style=\"display:flex;width:900px\">" +
  "<div style=\"display:flex\"><div style=\"height:10px;width:" +
  width.to_string() +
  "px\"></div></div><a href=\"/b\">Next</a></div></body></html>"
}

///|
fn styled_render_text_layout(browser : Browser, page : String) -> String {
  browser.set_html_content(page)
  browser.clear_render_cache()
  browser.layout_box_snapshot()
}

///|
test "text layout does not depend on a page shown earlier" {
  @layout.reset_intrinsic_cache()
  let page = styled_render_test_page(40)
  let want = styled_render_text_layout(Browser::new(900, 300), page)
  @layout.reset_intrinsic_cache()
  let browser = Browser::new(900, 300)
  let _ = styled_render_text_layout(browser, styled_render_test_page(400))
  inspect(styled_render_text_layout(browser, page) == want, content="true")
  // Nor on a page shown by another browser in the same process.
  let _ = styled_render_text_layout(
    Browser::new(900, 300),
    styled_render_test_page(400),
  )
  let fresh = Browser::new(900, 300)
  inspect(styled_render_text_layout(fresh, page) == want, content="true")
}

///|
fn styled_render_full_layout(browser : Browser, page : String) -> String {
  browser.set_html_content(page)
  browser.clear_render_cache()
  let _ = browser.render_text()
  let ctx = @browser_helpers.create_render_context(
    browser.viewport_width,
    browser.viewport_height,
    false,
  )
  match browser.parsed_doc {
    Some(doc) =>
      @vrt.collect_layout_boxes(
        browser.render_node_and_layout_from_document(doc, ctx, false).1,
      )
      .map(b => "\{b.id}:\{b.x},\{b.y},\{b.width},\{b.height}")
      .join(";")
    None => "no document"
  }
}

///|
test "accessibility layout on the shared node follows the current page" {
  @layout.reset_intrinsic_cache()
  let page = styled_render_test_page(40)
  let want = styled_render_full_layout(Browser::new(900, 300), page)
  @layout.reset_intrinsic_cache()
  let browser = Browser::new(900, 300)
  let _ = styled_render_full_layout(browser, styled_render_test_page(400))
  inspect(styled_render_full_layout(browser, page) == want, content="true")
}

///|
fn styled_node_of(browser : Browser) -> @layout.Node? {
  match browser.styled_render {
    Some(cached) => Some(cached.node)
    None => None
  }
}

///|
fn same_styled_node(a : @layout.Node?, b : @layout.Node?) -> Bool {
  match (a, b) {
    (Some(a), Some(b)) => physical_equal(a, b)
    _ => false
  }
}

///|
test "the text pass and the accessibility tree share one cascade" {
  let browser = Browser::new(900, 300)
  browser.set_html_content(styled_render_test_page(40))
  let _ = browser.render_text()
  let first = styled_node_of(browser)
  browser.build_accessibility_tree()
  inspect(same_styled_node(first, styled_node_of(browser)), content="true")
  let shared = match (first, browser.render_node) {
    (Some(a), Some(b)) => physical_equal(a, b)
    _ => false
  }
  inspect(shared, content="true")
}

///|
test "the shared cascade is rebuilt when its inputs change" {
  let browser = Browser::new(900, 300)
  browser.set_html_content(styled_render_test_page(40))
  let _ = browser.render_text()
  let initial = styled_node_of(browser)

  // Color scheme.
  browser.set_dark_mode(true)
  let _ = browser.render_text()
  let dark = styled_node_of(browser)
  inspect(same_styled_node(initial, dark), content="false")

  // Stylesheets.
  browser.set_external_css(["a { width: 300px }"])
  inspect(styled_node_of(browser) is None, content="true")
  browser.clear_render_cache()
  let _ = browser.render_text()
  let restyled = styled_node_of(browser)
  inspect(same_styled_node(dark, restyled), content="false")

  // Document.
  browser.set_html_content(styled_render_test_page(400))
  let _ = browser.render_text()
  inspect(same_styled_node(restyled, styled_node_of(browser)), content="false")
}
