///|
/// Child clipping and recursive rendering for PaintNode rasterization.

///|
fn render_node_children_clipped(
  fb : Framebuffer,
  palette : DynamicPalette,
  node : @paint_model.PaintNode,
  abs_x : Double,
  abs_y : Double,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
  clip : ClipRect?,
) -> Unit {
  let child_clip = if node.clips_content() {
    // `overflow` clips at the padding box. The border widths are rounded in the
    // same way as where the borders are drawn, so that no gap opens between.
    let node_clip : ClipRect = if node.has_legacy_clip() {
      { x, y, w, h, }
    } else {
      let bt = node.paint.border_top_width.to_int()
      let br = node.paint.border_right_width.to_int()
      let bb = node.paint.border_bottom_width.to_int()
      let bl = node.paint.border_left_width.to_int()
      {
        x: x + bl,
        y: y + bt,
        w: @cmp.maximum(0, w - bl - br),
        h: @cmp.maximum(0, h - bt - bb),
      }
    }
    match clip {
      None => Some(node_clip)
      Some(parent_clip) => clip_intersect(parent_clip, node_clip)
    }
  } else {
    clip
  }

  match (node.clips_content(), child_clip) {
    (true, None) => return
    _ => ()
  }

  if node.paint.opacity < 1.0 {
    for child in node.children {
      let child_with_opacity = {
        ..child,
        paint: {
          ..child.paint,
          opacity: child.paint.opacity * node.paint.opacity,
        },
      }
      render_paint_node_clipped(
        fb, palette, child_with_opacity, abs_x, abs_y, child_clip,
      )
    }
  } else {
    for child in node.children {
      render_paint_node_clipped(fb, palette, child, abs_x, abs_y, child_clip)
    }
  }
}
