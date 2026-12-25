///|
fn build_dom_tree_from_document(doc : @html.Document) -> @dom.DomTree {
  let dom = @dom.DomTree::new()
  let doc_id = dom.get_document()
  let root_id = build_dom_element(dom, doc.root)
  let _ = dom.append_child(doc_id, root_id)
  dom
}

///|
fn html_source_has_declarative_shadow_dom(html : String) -> Bool {
  @html.contains_ignore_ascii_case(html, "shadowrootmode")
}

///|
priv struct SourceHtmlFragment {
  attrs : Array[(String, String)]
  inner_html : String
}

///|
priv struct NormalizedShadowSourceHtml {
  render_html : String
  snapshot_html : String
  parsed_doc : @html.Document
}

///|
fn is_html_attr_whitespace(c : Char) -> Bool {
  c == ' ' || c == '\n' || c == '\r' || c == '\t' || c == '\u{0C}'
}

///|
fn parse_html_attributes(raw : String) -> Array[(String, String)] {
  let attrs : Array[(String, String)] = []
  let mut i = 0
  while i < raw.length() {
    while i < raw.length() && is_html_attr_whitespace(char_at(raw, i)) {
      i = i + 1
    }
    if i >= raw.length() {
      break
    }
    if char_at(raw, i) == '/' {
      i = i + 1
      continue
    }
    let name_start = i
    while i < raw.length() {
      let c = char_at(raw, i)
      if is_html_attr_whitespace(c) || c == '=' || c == '>' || c == '/' {
        break
      }
      i = i + 1
    }
    let name = raw.unsafe_substring(start=name_start, end=i).trim().to_owned()
    while i < raw.length() && is_html_attr_whitespace(char_at(raw, i)) {
      i = i + 1
    }
    let mut value = ""
    if i < raw.length() && char_at(raw, i) == '=' {
      i = i + 1
      while i < raw.length() && is_html_attr_whitespace(char_at(raw, i)) {
        i = i + 1
      }
      if i < raw.length() {
        let quote = char_at(raw, i)
        if quote == '"' || quote == '\'' {
          i = i + 1
          let value_start = i
          while i < raw.length() && char_at(raw, i) != quote {
            i = i + 1
          }
          value = raw.unsafe_substring(start=value_start, end=i)
          if i < raw.length() {
            i = i + 1
          }
        } else {
          let value_start = i
          while i < raw.length() {
            let c = char_at(raw, i)
            if is_html_attr_whitespace(c) || c == '>' {
              break
            }
            i = i + 1
          }
          value = raw.unsafe_substring(start=value_start, end=i)
        }
      }
    }
    if name.length() > 0 {
      attrs.push((name, value))
    }
  }
  attrs
}

///|
/// Whether the tag `needle` (`<name` or `</name`, in lower case) stands at `at`.
fn source_tag_at(lower : String, needle : String, at : Int32) -> Bool {
  let end = at + needle.length()
  guard end < lower.length() && lower[at:].has_prefix(needle) else {
    return false
  }
  let next = char_at(lower, end)
  next == '>' || next == '/' || is_html_attr_whitespace(next)
}

///|
/// The position of the `>` that ends the tag at `start`. One in a quoted
/// attribute value does not end it.
fn source_tag_end(source : String, start : Int32) -> Int32? {
  let mut at = start
  let mut value_follows = false
  while at < source.length() {
    let c = char_at(source, at)
    if c == '>' {
      return Some(at)
    }
    if value_follows && (c == '"' || c == '\'') {
      at = at + 1
      while at < source.length() && char_at(source, at) != c {
        at = at + 1
      }
      value_follows = false
    } else if c == '=' {
      value_follows = true
    } else if !is_html_attr_whitespace(c) {
      value_follows = false
    }
    at = at + 1
  }
  None
}

///|
/// Find the tag `needle` from `from` on. Comments, scripts, style sheets and
/// attribute values are passed over: what looks like a tag in them is text.
fn find_source_tag(lower : String, needle : String, from : Int32) -> Int32? {
  let mut at = from
  while lower[at:].find("<") is Some(offset) {
    at = at + offset
    if source_tag_at(lower, needle, at) {
      return Some(at)
    }
    if lower[at:].has_prefix("<!--") {
      guard lower[at:].find("-->") is Some(length) else { return None }
      at = at + length + 3
      continue
    }
    if !(lower[at + 1:] is ['a'..<='z', ..] ||
      lower[at + 1:] is ['/', 'a'..<='z', ..]) {
      at = at + 1
      continue
    }
    guard source_tag_end(lower, at) is Some(tag_end) else { return None }
    let raw_text_end = if source_tag_at(lower, "<script", at) {
      "</script"
    } else if source_tag_at(lower, "<style", at) {
      "</style"
    } else {
      ""
    }
    at = tag_end + 1
    if raw_text_end != "" {
      guard find_raw_text_end(lower, raw_text_end, at) is Some(end) else {
        return None
      }
      at = end
    }
  }
  None
}

///|
fn find_raw_text_end(lower : String, end_tag : String, from : Int32) -> Int32? {
  let mut at = from
  while lower[at:].find(end_tag) is Some(offset) {
    at = at + offset
    if source_tag_at(lower, end_tag, at) {
      return Some(at)
    }
    at = at + end_tag.length()
  }
  None
}

///|
/// The attributes and the content of the first `tag` element. Its end tag can be
/// left out: a head then goes on to the body, anything else to the end.
fn extract_source_html_fragment(
  html : String,
  lower : String,
  tag : String,
) -> SourceHtmlFragment? {
  let open_needle = "<" + tag
  guard find_source_tag(lower, open_needle, 0) is Some(start) else {
    return None
  }
  guard source_tag_end(html, start) is Some(open_end) else { return None }
  let attr_source = html
    .unsafe_substring(start=start + open_needle.length(), end=open_end)
    .trim()
    .to_owned()
  let end = match find_source_tag(lower, "</" + tag, open_end + 1) {
    Some(end) => end
    None if tag == "head" =>
      find_source_tag(lower, "<body", open_end + 1).unwrap_or(open_end + 1)
    None => html.length()
  }
  let inner_html = html.unsafe_substring(start=open_end + 1, end~)
  Some({ attrs: parse_html_attributes(attr_source), inner_html, })
}

///|
fn write_set_attributes_js(
  buf : StringBuilder,
  target_expr : String,
  attrs : Array[(String, String)],
) -> Unit {
  for pair in attrs {
    let (name, value) = pair
    buf.write_string(target_expr)
    buf.write_string(".setAttribute('")
    buf.write_string(escape_js_string(name))
    buf.write_string("', '")
    buf.write_string(escape_js_string(value))
    buf.write_string("');")
  }
}

///|
fn create_empty_html_dom_tree() -> @dom.DomTree {
  let dom = @dom.DomTree::new()
  let html = dom.create_element("html")
  let head = dom.create_element("head")
  let body = dom.create_element("body")
  let doc_id = dom.get_document()
  let _ = dom.append_child(doc_id, html)
  let _ = dom.append_child(html, head)
  let _ = dom.append_child(html, body)
  dom
}

///|
fn html_classes_from_attr(class_attr : String?) -> Array[String] {
  let classes : Array[String] = []
  match class_attr {
    Some(class_text) =>
      for part in class_text.split(" ") {
        let class_name = part.to_owned().trim()
        if !class_name.is_empty() {
          classes.push(class_name.to_owned())
        }
      }
    None => ()
  }
  classes
}

///|
fn html_element_from_dom_parts(
  tag : String,
  attrs : Map[String, String],
  children : Array[@html.Node],
) -> @html.Element {
  {
    tag,
    id: attrs.get("id"),
    classes: html_classes_from_attr(attrs.get("class")),
    style: attrs.get("style"),
    attributes: attrs,
    children,
  }
}

///|
fn dom_node_attributes(
  dom : @dom.DomTree,
  node_id : @dom.NodeId,
) -> Map[String, String] {
  let attrs : Map[String, String] = Map([])
  match dom.get_attributes(node_id) {
    Ok(pairs) =>
      for pair in pairs {
        let (name, value) = pair
        attrs[name] = value
      }
    Err(_) => ()
  }
  attrs
}

///|
fn stylesheet_with_media(css : String, media : String?) -> String {
  match media {
    Some(raw_media) => {
      let media_text = raw_media.trim().to_owned()
      let media_lower = media_text.to_lower()
      if media_text.is_empty() || media_lower == "all" {
        css
      } else {
        "@media " + media_text + " {\n" + css + "\n}"
      }
    }
    None => css
  }
}

///|
fn collect_render_document_resources(
  elem : @html.Element,
  stylesheets : Array[String],
  links : Array[String],
) -> Unit {
  let tag = elem.tag.to_lower()
  if tag == "noscript" {
    return
  }
  if tag == "style" {
    let css = html_element_text_content(elem)
    if !css.is_empty() {
      stylesheets.push(stylesheet_with_media(css, elem.attributes.get("media")))
    }
  } else if tag == "link" {
    match (elem.attributes.get("rel"), elem.attributes.get("href")) {
      (Some(rel), Some(href)) if rel.to_lower() == "stylesheet" =>
        links.push(href)
      _ => ()
    }
  }
  for child in elem.children {
    match child {
      @html.Node::Element(child_elem) =>
        collect_render_document_resources(child_elem, stylesheets, links)
      @html.Node::Text(_) => ()
    }
  }
}

///|
fn html_element_text_content(elem : @html.Element) -> String {
  let buf = StringBuilder()
  for child in elem.children {
    match child {
      @html.Node::Text(text) => buf.write_string(text)
      @html.Node::Element(child_elem) =>
        buf.write_string(html_element_text_content(child_elem))
    }
  }
  buf.to_string()
}

///|
fn build_render_nodes_from_dom_tree(
  dom : @dom.DomTree,
  node_id : @dom.NodeId,
  shadow_host : @dom.NodeId?,
) -> Array[@html.Node] {
  let nodes : Array[@html.Node] = []
  match dom.get_node_info(node_id) {
    Ok(info) =>
      match info.node_type {
        @dom.Document | @dom.DocumentFragment | @dom.ShadowRoot =>
          for child in dom.get_composed_children(node_id, shadow_host~) {
            let child_nodes = build_render_nodes_from_dom_tree(
              dom, child, shadow_host,
            )
            for child_node in child_nodes {
              nodes.push(child_node)
            }
          }
        @dom.Element => {
          if shadow_host != None && dom.is_slot_element(node_id) {
            for child in dom.get_composed_children(node_id, shadow_host~) {
              let child_nodes = build_render_nodes_from_dom_tree(
                dom, child, shadow_host,
              )
              for child_node in child_nodes {
                nodes.push(child_node)
              }
            }
            return nodes
          }
          let tag = dom.get_tag_name(node_id).unwrap_or(info.node_name)
          let attrs = dom_node_attributes(dom, node_id)
          // Carry this DOM node's stable id onto the derived render element so
          // the renderer can key incremental reflow by it (renderer strips it
          // from the cascade). Lives only on the render document, never on the
          // DomTree, so it is not serialized into html_content.
          attrs[@renderer.crater_dom_id_attr] = node_id.to_int().to_string()
          let child_shadow_host = match dom.get_shadow_root(node_id) {
            Ok(Some(_)) => Some(node_id)
            _ => shadow_host
          }
          let children : Array[@html.Node] = []
          for child in dom.get_composed_children(node_id, shadow_host~) {
            let child_nodes = build_render_nodes_from_dom_tree(
              dom, child, child_shadow_host,
            )
            for child_node in child_nodes {
              children.push(child_node)
            }
          }
          nodes.push(
            @html.Node::Element(
              html_element_from_dom_parts(tag, attrs, children),
            ),
          )
        }
        @dom.Text => nodes.push(@html.Node::Text(info.node_value))
        _ => ()
      }
    Err(_) => ()
  }
  nodes
}

///|
fn build_render_document_from_dom_tree(dom : @dom.DomTree) -> @html.Document {
  let nodes = build_render_nodes_from_dom_tree(dom, dom.get_document(), None)
  let root = if nodes.length() == 1 {
    match nodes[0] {
      @html.Node::Element(elem) if elem.tag.to_lower() == "html" => elem
      _ => html_element_from_dom_parts("html", {}, nodes)
    }
  } else {
    html_element_from_dom_parts("html", {}, nodes)
  }
  let stylesheets : Array[String] = []
  let stylesheet_links : Array[String] = []
  collect_render_document_resources(root, stylesheets, stylesheet_links)
  @html.assign_synthetic_ids({
    root,
    stylesheets,
    stylesheet_links,
    quirks_mode: false,
  })
}

///|
fn normalize_declarative_shadow_source_html_with_hint(
  html : String,
  has_declarative_shadow_dom : Bool,
) -> NormalizedShadowSourceHtml? {
  if !has_declarative_shadow_dom {
    return None
  }
  match build_dom_tree_from_source_html(html) {
    Some(dom) => {
      let render_html = @js.serialize_dom_to_html(dom)
      if render_html.length() == 0 {
        return None
      }
      let snapshot_html = @js.serialize_dom_to_snapshot_html(dom)
      let parsed_doc = build_render_document_from_dom_tree(dom)
      Some({ render_html, snapshot_html, parsed_doc, })
    }
    None => None
  }
}

///|
let crater_form_value_attr_name = "data-crater-form-value"

///|
let crater_form_state_attr_name = "data-crater-form-state-value"

///|
fn html_source_has_internal_form_restore_state(html : String) -> Bool {
  html.contains(crater_form_value_attr_name) ||
  html.contains(crater_form_state_attr_name)
}

///|
fn html_source_requires_runtime_rebuild(html : String) -> Bool {
  html_source_has_declarative_shadow_dom(html) ||
  html_source_has_internal_form_restore_state(html)
}

///|
fn consume_internal_form_restore_state_recursive(
  dom : @dom.DomTree,
  node_id : @dom.NodeId,
) -> Unit {
  let info = dom.get_node_info(node_id)
  guard info is Ok(info) else { return }
  if info.node_type == @dom.Element {
    let form_value = dom
      .get_attribute(node_id, crater_form_value_attr_name)
      .unwrap_or(None)
    let form_state_value = dom
      .get_attribute(node_id, crater_form_state_attr_name)
      .unwrap_or(None)
    if form_value != None || form_state_value != None {
      let _ = dom.set_form_associated_state(
        node_id, form_value, form_state_value,
      )
      let _ = dom.remove_attribute(node_id, crater_form_value_attr_name)
      let _ = dom.remove_attribute(node_id, crater_form_state_attr_name)
    }
  }
  match dom.get_children(node_id) {
    Ok(children) =>
      for child_id in children {
        consume_internal_form_restore_state_recursive(dom, child_id)
      }
    Err(_) => ()
  }
  match dom.get_shadow_root(node_id) {
    Ok(Some(shadow_root_id)) =>
      consume_internal_form_restore_state_recursive(dom, shadow_root_id)
    _ => ()
  }
}

///|
fn consume_internal_form_restore_state(dom : @dom.DomTree) -> Unit {
  consume_internal_form_restore_state_recursive(dom, dom.get_document())
}

///|
fn build_dom_tree_from_source_html(html : String) -> @dom.DomTree? {
  if html.length() == 0 {
    return None
  }
  let dom = create_empty_html_dom_tree()
  let ctx = @js.JsContext::new_deferred(dom)
  let lower = html.to_lower()
  let html_fragment = extract_source_html_fragment(html, lower, "html")
  let head_fragment = extract_source_html_fragment(html, lower, "head")
  let body_fragment = extract_source_html_fragment(html, lower, "body")
  let body_inner_html = match body_fragment {
    Some(fragment) => fragment.inner_html
    None => html
  }
  let source = StringBuilder()
  source.write_string("(function(){")
  source.write_string("const htmlEl=document.documentElement;")
  source.write_string("const headEl=document.head;")
  source.write_string("const bodyEl=document.body;")
  match html_fragment {
    Some(fragment) => write_set_attributes_js(source, "htmlEl", fragment.attrs)
    None => ()
  }
  match head_fragment {
    Some(fragment) => {
      write_set_attributes_js(source, "headEl", fragment.attrs)
      source.write_string("headEl.setHTMLUnsafe('")
      source.write_string(escape_js_string(fragment.inner_html))
      source.write_string("');")
    }
    None => source.write_string("headEl.setHTMLUnsafe('');")
  }
  match body_fragment {
    Some(fragment) => {
      write_set_attributes_js(source, "bodyEl", fragment.attrs)
      source.write_string("bodyEl.setHTMLUnsafe('")
      source.write_string(escape_js_string(fragment.inner_html))
      source.write_string("');")
    }
    None => {
      source.write_string("bodyEl.setHTMLUnsafe('")
      source.write_string(escape_js_string(body_inner_html))
      source.write_string("');")
    }
  }
  source.write_string("return 'ok';})()")
  try {
    let result = ctx.execute(source.to_string())
    if result.success {
      consume_internal_form_restore_state(dom)
      Some(dom)
    } else {
      None
    }
  } catch {
    _ => None
  }
}

///|
fn get_declarative_shadow_root_init(
  elem : @html.Element,
) -> @dom.ShadowRootInit? {
  if elem.tag.to_lower() != "template" {
    return None
  }
  match elem.attributes.get("shadowrootmode") {
    Some(mode) => {
      let mode = mode.to_lower()
      if mode != "open" && mode != "closed" {
        return None
      }
      Some(
        @dom.ShadowRootInit::new(
          mode~,
          delegates_focus=elem.attributes.contains("shadowrootdelegatesfocus"),
          slot_assignment=if elem.attributes.contains(
              "shadowrootslotassignment",
            ) {
            match elem.attributes.get("shadowrootslotassignment") {
              Some(value) if value.to_lower() == "manual" => "manual"
              _ => "named"
            }
          } else {
            "named"
          },
          clonable=elem.attributes.contains("shadowrootclonable"),
          serializable=elem.attributes.contains("shadowrootserializable"),
        ),
      )
    }
    None => None
  }
}

///|
fn build_dom_children(
  dom : @dom.DomTree,
  parent_id : @dom.NodeId,
  children : Array[@html.Node],
) -> Unit {
  for child in children {
    match child {
      @html.Node::Element(child_elem) =>
        match get_declarative_shadow_root_init(child_elem) {
          Some(shadow_init) =>
            match dom.get_shadow_root(parent_id) {
              Ok(None) => {
                let shadow_root = dom
                  .attach_shadow_with_init(parent_id, shadow_init)
                  .unwrap()
                build_dom_children(dom, shadow_root, child_elem.children)
              }
              _ => {
                let child_id = build_dom_element(dom, child_elem)
                let _ = dom.append_child(parent_id, child_id)
              }
            }
          None => {
            let child_id = build_dom_element(dom, child_elem)
            let _ = dom.append_child(parent_id, child_id)
          }
        }
      @html.Node::Text(text) =>
        if text.length() > 0 {
          let text_id = dom.create_text(text)
          let _ = dom.append_child(parent_id, text_id)
        }
    }
  }
}

///|
fn build_dom_element(dom : @dom.DomTree, elem : @html.Element) -> @dom.NodeId {
  let node_id = dom.create_element(elem.tag)
  match elem.id {
    Some(id) => {
      let _ = dom.set_attribute(node_id, "id", id)
    }
    None => ()
  }
  for name, value in elem.attributes {
    let _ = dom.set_attribute(node_id, name, value)
  }
  build_dom_children(dom, node_id, elem.children)
  node_id
}
