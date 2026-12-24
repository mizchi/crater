///|
/// Build a run result from its JSON form
extern "js" fn run_result_from_json(json : String) -> JsRunResult =
  #| (json) => JSON.parse(json)

///|
extern "js" fn dom_op_from_json(json : String) -> JsDomOp =
  #| (json) => JSON.parse(json)

///|
/// Whitebox coverage for reading DOM ops from a run result.
test "read_run_result reads element / attribute / append ops" {
  let json =
    #|{"success":true,"value":"","logs":["a","b"],"domOps":[{"op":"createElement","id":7,"tagName":"div"},{"op":"setAttribute","id":7,"name":"class","value":"row item","hasName":true,"hasValue":true},{"op":"appendChild","parentId":0,"childId":7}]}
  let (result, ops) = read_run_result(run_result_from_json(json))
  inspect(result.success, content="true")
  debug_inspect(
    result.logs,
    content=(
      #|["a", "b"]
    ),
  )
  inspect(ops.length(), content="3")
  inspect(ops[0].op, content="createElement")
  inspect(ops[0].id, content="7")
  inspect(ops[0].tag_name, content="div")
  inspect(ops[1].op, content="setAttribute")
  inspect(ops[1].name, content="class")
  inspect(ops[1].value, content="row item")
  inspect(ops[1].has_name, content="true")
  inspect(ops[1].has_value, content="true")
  inspect(ops[2].op, content="appendChild")
  inspect(ops[2].parent_id, content="0")
  inspect(ops[2].child_id, content="7")
}

///|
test "read_dom_op handles escapes, negatives, and missing fields" {
  let json =
    #|{"op":"setAttribute","id":-3,"name":"data","value":"a\"b\\c","hasName":true}
  let op = read_dom_op(dom_op_from_json(json))
  inspect(op.op, content="setAttribute")
  inspect(op.id, content="-3")
  inspect(op.name, content="data")
  inspect(
    op.value,
    content=(
      #|a"b\c
    ),
  )
  inspect(op.has_name, content="true")
  // Absent fields keep their defaults.
  inspect(op.has_value, content="false")
  inspect(op.child_id, content="0")
  inspect(op.text, content="")
}

///|
test "read_run_result picks the value or the error" {
  let (ok, _) = read_run_result(
    run_result_from_json(
      (
        #|{"success":true,"value":"hello","error":"","logs":[],"domOps":[]}
      ),
    ),
  )
  inspect(ok.value, content="hello")
  let (failed, ops) = read_run_result(
    run_result_from_json(
      (
        #|{"success":false,"value":"","error":"boom"}
      ),
    ),
  )
  inspect(failed.value, content="boom")
  inspect(failed.success, content="false")
  inspect(failed.logs.length(), content="0")
  inspect(ops.length(), content="0")
}

///|
test "text that looks like JSON does not disturb the DOM ops around it" {
  let dom = @dom.DomTree::new()
  let html = dom.create_element("html")
  let body = dom.create_element("body")
  dom.append_child(dom.get_document(), html).unwrap()
  dom.append_child(html, body).unwrap()
  let ctx = JsContext::new(dom)
  let result = ctx.execute(
    (
      #|for (const text of ['{', 'kept', ']}', 'C:\\', '"}', 'end']) {
      #|  const p = document.createElement('p');
      #|  p.setAttribute('title', text);
      #|  p.appendChild(document.createTextNode(text));
      #|  document.body.appendChild(p);
      #|}
      #|console.log('a]', '{');
      #|'}'
    ),
  )
  inspect(result.value, content="}")
  debug_inspect(
    result.logs,
    content=(
      #|["a] {"]
    ),
  )
  let texts = dom
    .query_selector_all(dom.get_document(), "p")
    .unwrap()
    .map(p => {
      (dom.get_attribute(p, "title").unwrap(), dom.get_text_content(p).unwrap())
    })
  debug_inspect(
    texts,
    content=(
      #|[
      #|  (Some("{"), "{"),
      #|  (Some("kept"), "kept"),
      #|  (Some("]}"), "]}"),
      #|  (Some("C:\\"), "C:\\"),
      #|  (Some("\"}"), "\"}"),
      #|  (Some("end"), "end"),
      #|]
    ),
  )
}

///|
test "the contents of a style element are raw text" {
  let run = fn(code : String) -> @dom.DomTree raise {
    let dom = @dom.DomTree::new()
    let html = dom.create_element("html")
    let body = dom.create_element("body")
    dom.append_child(dom.get_document(), html).unwrap()
    dom.append_child(html, body).unwrap()
    let _ = JsContext::new(dom).execute(code)
    dom
  }
  let dom = run(
    (
      #|document.body.innerHTML = '<div><style>@property --p{syntax:"<percentage>"} @media (width<=9px){a > b{}} c::after{content:"&amp;"}</STYLE ><p>1 &lt; 2</p></div><style>d{}';
    ),
  )
  let expected =
    #|<html><body><div><style>@property --p{syntax:"<percentage>"} @media (width<=9px){a > b{}} c::after{content:"&amp;"}</style><p>1 &lt; 2</p></div><style>d{}</style></body></html>
  inspect(serialize_dom_to_html(dom) == expected, content="true")
  // Loading the serialized page again gives the same style sheet.
  let snapshot = serialize_dom_to_snapshot_html(dom)
  inspect(snapshot == expected, content="true")
  let body_html = snapshot
    .replace(old="<html><body>", new="")
    .replace(old="</body></html>", new="")
  let reloaded = run(
    "document.body.innerHTML = " + escape_js_string_literal(body_html),
  )
  inspect(serialize_dom_to_html(reloaded) == expected, content="true")
}

///|
test "style text that looks like a tag stays in its style element" {
  let run = fn(code : String) -> @dom.DomTree raise {
    let dom = @dom.DomTree::new()
    let html = dom.create_element("html")
    let body = dom.create_element("body")
    dom.append_child(dom.get_document(), html).unwrap()
    dom.append_child(html, body).unwrap()
    let _ = JsContext::new(dom).execute(code)
    dom
  }
  let dom = run(
    (
      #|const style = document.createElement('style');
      #|style.textContent = 'a::after{content:"</STYLE><p>x</p></body>"} /* <Body> <b */ @media (400px<width){}';
      #|document.body.append(style, 'end');
    ),
  )
  let snapshot = serialize_dom_to_snapshot_html(dom)
  let expected =
    #|<html><body><style>a::after{content:"\3c /STYLE><p>x\3c /p>\3c /body>"} /* \3c Body> <b */ @media (400px<width){}</style>end</body></html>
  assert_eq(snapshot, expected)
  assert_eq(serialize_dom_to_html(dom), expected)
  // Text nodes next to each other are one text once they are written.
  let split = run(
    (
      #|const style = document.createElement('style');
      #|style.append('/* <', '/style><bo', 'dy><', '/body> */');
      #|document.body.append(style, 'end');
    ),
  )
  let expected =
    #|<html><body><style>/* \3c /style>\3c body>\3c /body> */</style>end</body></html>
  assert_eq(serialize_dom_to_snapshot_html(split), expected)
  assert_eq(serialize_dom_to_html(split), expected)
}

///|
test "attribute names given as String objects reach the DOM" {
  let dom = @dom.DomTree::new()
  let html = dom.create_element("html")
  let body = dom.create_element("body")
  dom.append_child(dom.get_document(), html).unwrap()
  dom.append_child(html, body).unwrap()
  let result = JsContext::new(dom).execute(
    (
      #|const body = document.body;
      #|body.setAttributeNS(null, new String('title'), 'kept');
      #|body.setAttributeNS(null, 'lang', 'en');
      #|body.removeAttributeNS(null, new String('lang'));
      #|body.getAttributeNames().join()
    ),
  )
  inspect(result.value, content="title")
  inspect(
    serialize_dom_to_html(dom),
    content=(
      #|<html><body title="kept"></body></html>
    ),
  )
}

///|
extern "js" fn escape_js_string_literal(text : String) -> String =
  #| (text) => JSON.stringify(text)
