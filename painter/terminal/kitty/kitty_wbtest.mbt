///|
test "to_kitty encodes a single white pixel" {
  let fb = @raster.Framebuffer::new(1, 1)
  let palette = @raster.DynamicPalette::new()
  let encoded = to_kitty(fb, palette)
  inspect(encoded, content="\u001b_Ga=T,f=24,q=2,s=1,v=1,m=0;////\u001b\\")
}

///|
test "to_kitty splits large payload into multiple kitty chunks" {
  let pixels_per_chunk = @kitty_protocol.chunk_size() / 4
  let fb = @raster.Framebuffer::new(pixels_per_chunk + 1, 1)
  let palette = @raster.DynamicPalette::new()
  let encoded = to_kitty(fb, palette)
  assert_true(
    encoded.contains("\u001b_Ga=T,f=24,q=2,s=\{pixels_per_chunk + 1},v=1,m=1;"),
  )
  assert_true(encoded.contains("\u001b_Gm=0;"))
}

///|
async test "write_kitty streams the same bytes as to_kitty" {
  let fb = @raster.Framebuffer::new(3, 2)
  let palette = @raster.DynamicPalette::new()
  let (reader, writer) = @io.memory_pipe()
  let mut streamed = ""
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      defer writer.close()
      let text_writer = @io.Utf8Writer(writer)
      write_kitty(text_writer, fb, palette)
    })
    defer reader.close()
    let text_reader = @io.Utf8Reader(reader)
    streamed = text_reader.read_all()
  })
  assert_eq(streamed, to_kitty(fb, palette))
}
