///|
test "actual paint document dimensions ignore fixed node overflow" {
  let html = "<!DOCTYPE html><html><body style='margin:0;background:#ffffff;height:420px'><main style='height:420px;background:#ffffff'></main><div style='position:fixed;left:0;top:2500px;width:80px;height:20px;background:#000000'></div></body></html>"
  let ctx = @browser_helpers.create_render_context(320, 240, false)
  let (node, layout) = @renderer.render_to_node_and_layout_full_document(
    html, ctx,
  )
  let (width, height) = @rendering.actual_paint_document_dimensions_from_node_and_layout(
    node, layout, 320, 240,
  )
  assert_eq(width, 320)
  assert_eq(height, 420)
}

///|
test "actual paint document dimensions keep collapsed top margin overflow" {
  let html = "<!DOCTYPE html><html><body style='margin:0'><div style='margin-top:2000px'>foo</div></body></html>"
  let ctx = @browser_helpers.create_render_context(1024, 768, false)
  let (node, layout) = @renderer.render_to_node_and_layout_full_document(
    html, ctx,
  )
  let (_, height) = @rendering.actual_paint_document_dimensions_from_node_and_layout(
    node, layout, 1024, 768,
  )
  assert_true(height > 768)
}

///|
fn navigate_test_document(proto : BidiProtocol, html : String) -> Unit {
  let messages = [
    "{\"id\":1,\"method\":\"session.new\",\"params\":{}}",
    "{\"id\":2,\"method\":\"browsingContext.setViewport\",\"params\":{\"context\":\"session-1\",\"viewport\":{\"width\":64,\"height\":48}}}",
    "{\"id\":3,\"method\":\"browsingContext.navigate\",\"params\":{\"context\":\"session-1\",\"url\":\"" +
    js_test_build_html_data_url(html) +
    "\",\"wait\":\"complete\"}}",
  ]
  for message in messages {
    ignore(proto.process_message(message))
  }
  ignore(proto.take_messages())
}

///|
test "bidi captures a document whose body has no box as a blank page" {
  for
    html in [
      "<!DOCTYPE html><html><body style='display:none'>x</body></html>", "<!DOCTYPE html><html style='display:none'><body>x</body></html>",
    ] {
    let proto = BidiProtocol::new()
    navigate_test_document(proto, html)
    ignore(
      proto.process_message(
        "{\"id\":4,\"method\":\"browsingContext.capturePaintData\",\"params\":{\"context\":\"session-1\",\"origin\":\"viewport\"}}",
      ),
    )
    let result = extract_success_result(proto.take_messages())
    assert_true(result.get("width") is Some(Number(64, ..)))
    assert_true(result.get("height") is Some(Number(48, ..)))
    assert_true(
      result.get("visual") is Some(Object({ "isBlank": True, .. })),
      msg=html,
    )
    ignore(
      proto.process_message(
        "{\"id\":5,\"method\":\"browsingContext.capturePaintTree\",\"params\":{\"context\":\"session-1\"}}",
      ),
    )
    let tree = extract_success_result(proto.take_messages())
    assert_true(tree.get("width") is Some(Number(64, ..)))
  }
}

///|
test "bidi live document html keeps the doctype" {
  fn live_html(source : String) -> String {
    navigate_test_document(BidiProtocol::new(), source)
    @protocol.extract_string_value_from_evaluate_result(
      evaluate_js(serialize_live_document_html_expr()),
    )
  }

  assert_true(
    live_html("<!-- a --><!doctype html><html><body>x</body></html>").has_prefix(
      "<!DOCTYPE html><html",
    ),
  )
  assert_true(
    live_html("<html><body>x</body></html><!doctype html>").has_prefix("<html"),
  )
}

///|
test "bidi renderSelector does not match the blank page of a hidden document" {
  let proto = BidiProtocol::new()
  navigate_test_document(
    proto, "<!DOCTYPE html><html style='display:none'><body>x</body></html>",
  )
  for selector in ["html", "body", "div", "empty-document", "#document"] {
    ignore(
      proto.process_message(
        "{\"id\":4,\"method\":\"browsingContext.renderSelector\",\"params\":{\"context\":\"session-1\",\"selector\":\"\{selector}\"}}",
      ),
    )
    let response = proto.take_messages()[0].to_json()
    assert_true(response.contains("no such node"), msg=response)
  }
}

///|
test "bidi live document html reads many leading comments in linear time" {
  fn live_html(source : String) -> String {
    navigate_test_document(BidiProtocol::new(), source)
    @protocol.extract_string_value_from_evaluate_result(
      evaluate_js(serialize_live_document_html_expr()),
    )
  }

  // A backtracking match takes exponential time on the page without a doctype.
  let comments = "<!--x--> ".repeat(2000)
  let page = "<html><body>x</body></html>"
  assert_true(live_html(comments + page).has_prefix("<html"))
  assert_true(
    live_html("\{comments}<!DOCTYPE html>\{page}").has_prefix("<!DOCTYPE html>"),
  )
  assert_true(live_html("<!-- <!DOCTYPE html>" + page).has_prefix("<html"))
}
