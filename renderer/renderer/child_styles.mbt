// Styles of the element children of one element, each computed once.

///|
/// The result of the cascade for one element: the winning declarations and the
/// style that follows from them.
priv struct ElementCascade {
  cascaded : @css.CascadedValues?
  style : @style.Style
}

///|
priv struct ChildStyle {
  selector : @css.Element
  cascade : ElementCascade
  /// Whether the element takes part in the inline flow of its parent. Kept apart
  /// because building the node may still change the display of the style.
  participates_inline : Bool
}

///|
/// Building the children of an element needs the style of a child for its
/// counters, for its node, for its custom properties, and to decide what happens to
/// the white space on either side of it. Matching all stylesheets is the expensive
/// part, so this remembers the result.
///
/// Only for documents with stylesheets.
priv struct ChildStyles {
  children : Array[@html.Node]
  parent_selector : @css.Element
  parent_style : @style.Style
  indexed_stylesheets : Array[@css.IndexedStylesheet]
  ctx : RenderContext
  css_vars : Map[String, String]
  element_count : Int32
  computed : Array[ChildStyle?]
  /// Selector elements of the first children, as far as they were needed.
  selectors : Array[@css.Element?]
  /// The number of siblings among those children, and the last one.
  mut element_index : Int32
  mut prev_selector : @css.Element?
}

///|
fn ChildStyles::new(
  children : Array[@html.Node],
  parent_selector : @css.Element,
  parent_style : @style.Style,
  indexed_stylesheets : Array[@css.IndexedStylesheet],
  ctx : RenderContext,
  css_vars : Map[String, String],
) -> ChildStyles {
  let mut element_count = 0
  for child in children {
    if child is @html.Node::Element(_) {
      element_count = element_count + 1
    }
  }
  {
    children,
    parent_selector,
    parent_style,
    indexed_stylesheets,
    ctx,
    css_vars,
    element_count,
    computed: Array::make(children.length(), None),
    selectors: [],
    element_index: 0,
    prev_selector: None,
  }
}

///|
/// The selector element of the child at `index`. `+`, `~` and `:nth-child()` depend
/// on the children before, so those get theirs first.
fn ChildStyles::selector(self : ChildStyles, index : Int32) -> @css.Element? {
  while self.selectors.length() <= index {
    let selector = match self.children[self.selectors.length()] {
      @html.Node::Element(elem) => {
        let selector = html_to_selector_element_with_parent(
          elem,
          self.parent_selector,
          self.element_index + 1,
          self.element_count,
          self.prev_selector,
        )
        // Elements without a node do not count as siblings.
        if !should_skip_element(elem.tag) {
          self.element_index = self.element_index + 1
          self.prev_selector = Some(selector)
        }
        Some(selector)
      }
      @html.Node::Text(_) => None
    }
    self.selectors.push(selector)
  }
  self.selectors[index]
}

///|
/// The style of the child at `index`, or `None` for a text.
fn ChildStyles::get(self : ChildStyles, index : Int32) -> ChildStyle? {
  if self.computed[index] is Some(_) {
    return self.computed[index]
  }
  guard self.children[index] is @html.Node::Element(elem) &&
    self.selector(index) is Some(selector) else {
    return None
  }
  let cascade = compute_element_cascade(
    selector,
    elem.style,
    self.indexed_stylesheets,
    false,
    self.ctx,
    Some(self.parent_style),
    self.css_vars,
  )
  let style = cascade.style
  let participates_inline = style.position != @types.Absolute &&
    style.position != @types.Fixed &&
    is_inline_participating_display(style.display)
  let child = Some({ selector, cascade, participates_inline, })
  self.computed[index] = child
  child
}
