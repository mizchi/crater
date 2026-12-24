///|
test "trimming keeps everything but collapsible white space at the edges" {
  let texts = [
    "", " ", " \t\n\r", "a", " a b\n", "\u{3000}a\u{3000}", "\u{00A0}a ", " 😀 ",
  ]
  debug_inspect(
    texts.map(trim_leading_collapsible_whitespace),
    content=(
      #|["", "", "", "a", "a b\n", "　a　", " a ", "😀 "]
    ),
  )
  debug_inspect(
    texts.map(trim_trailing_collapsible_whitespace),
    content=(
      #|["", "", "", "a", " a b", "　a　", " a", " 😀"]
    ),
  )
}
