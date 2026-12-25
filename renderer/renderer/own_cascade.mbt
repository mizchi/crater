// Cascade of an element on its own, without its ancestors and siblings.

///|
/// The inline flow checks look at elements before their place in the styled tree is
/// known, so they match the stylesheets against the tag, id, classes and attributes
/// only. The result is the same for every element that has these in common, and
/// several checks ask for the same element.
priv struct OwnCascades {
  stylesheets : Array[@css.Stylesheet]
  viewport_width : Double
  viewport_height : Double
  color_scheme : @css.ColorScheme
  results : Map[String, @css.CascadedValues]
}

///|
let own_cascades : Ref[OwnCascades?] = { val: None, }

///|
/// Must run before each document, because stylesheets may have changed in place.
fn reset_own_cascades() -> Unit {
  own_cascades.val = None
}

///|
fn own_cascades_for(
  stylesheets : Array[@css.Stylesheet],
  ctx : RenderContext,
) -> OwnCascades {
  if own_cascades.val is Some(current) &&
    physical_equal(current.stylesheets, stylesheets) &&
    current.viewport_width == ctx.viewport_width &&
    current.viewport_height == ctx.viewport_height &&
    current.color_scheme == ctx.color_scheme {
    return current
  }
  let fresh = {
    stylesheets,
    viewport_width: ctx.viewport_width,
    viewport_height: ctx.viewport_height,
    color_scheme: ctx.color_scheme,
    results: Map([]),
  }
  own_cascades.val = Some(fresh)
  fresh
}

///|
/// Everything the selector element below is made of. Each part starts with its
/// length, so different elements cannot give the same key.
fn own_cascade_key(elem : @html.Element) -> String {
  let key = StringBuilder()
  fn part(kind : Char, text : String) {
    key.write_char(kind)
    key.write_string(text.length().to_string())
    key.write_char(':')
    key.write_string(text)
  }

  part('t', elem.tag.to_lower())
  if elem.id is Some(id) {
    part('#', id)
  }
  for cls in elem.classes {
    part('.', cls)
  }
  elem.attributes.each((name, value) => {
    if name != crater_dom_id_attr {
      part('[', name)
      part('=', value)
    }
  })
  key.to_string()
}

///|
fn cascade_element_on_its_own(
  elem : @html.Element,
  stylesheets : Array[@css.Stylesheet],
  ctx : RenderContext,
) -> @css.CascadedValues {
  let { results, .. } = own_cascades_for(stylesheets, ctx)
  let key = own_cascade_key(elem)
  if results.get(key) is Some(cascaded) {
    return cascaded
  }
  let mut selector_elem = @css.Element::new(elem.tag.to_lower())
  if elem.id is Some(id) {
    selector_elem = selector_elem.set_id(id)
  }
  for cls in elem.classes {
    selector_elem = selector_elem.add_class(cls)
  }
  for name, value in elem.attributes {
    if name != crater_dom_id_attr {
      selector_elem = selector_elem.set_attribute(name, value)
    }
  }
  let cascaded = @css.cascade_element_with_media(
    selector_elem,
    stylesheets,
    [],
    Some(
      @css.MediaEnvironment::with_color_scheme(
        ctx.viewport_width,
        ctx.viewport_height,
        ctx.color_scheme,
      ),
    ),
  )
  results[key] = cascaded
  cascaded
}
