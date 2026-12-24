///|

///|
fn output_mode_name(mode : @shell.OutputMode) -> String {
  match mode {
    @shell.OutputMode::Sixel => "Sixel"
    @shell.OutputMode::Kitty => "Kitty"
    @shell.OutputMode::Text => "Text"
    @shell.OutputMode::Json => "Json"
    @shell.OutputMode::Aom => "Aom"
    @shell.OutputMode::Arc90 => "Arc90"
    @shell.OutputMode::ExtractMain => "ExtractMain"
    @shell.OutputMode::Grounding => "Grounding"
  }
}

///|
test "parse_args_list: incremental reflow is on by default, --no- disables it" {
  let default_ = parse_args_list(["https://example.com"])
  inspect(default_.incremental_reflow, content="true")
  let off = parse_args_list(["--no-incremental-reflow", "https://example.com"])
  inspect(off.incremental_reflow, content="false")
}

///|
test "parse_args_list enables kitty output mode" {
  let options = parse_args_list(["--kitty", "https://example.com"])
  inspect(options.kitty, content="true")
  inspect(options.text, content="false")
  inspect(options.sixel, content="false")
  inspect(options.url, content="https://example.com")
}

///|
test "parse_args_list defaults to text when no output mode is provided" {
  let options = parse_args_list(["https://example.com"])
  inspect(options.kitty, content="false")
  inspect(options.text, content="true")
  inspect(options.url, content="https://example.com")
}

///|
test "parse_args_list enables tts output mode" {
  let options = parse_args_list(["--tts", "https://example.com"])
  inspect(options.tts, content="true")
  inspect(options.text, content="false")
  inspect(options.url, content="https://example.com")
}

///|
test "tts output requires full rendered content" {
  let options = parse_args_list(["--tts", "https://example.com"])
  inspect(needs_rendered_content_output(options), content="true")
}

///|
test "tts status message maps unsupported command" {
  debug_inspect(
    tts_status_message("unsupported:no-local-tts-command"),
    content="Some(\"TTS: no local speech command found.\")",
  )
  debug_inspect(tts_status_message("ok:say"), content="None")
}

///|
test "resolve_requested_output_mode keeps kitty when supported" {
  let options = parse_args_list(["--kitty", "https://example.com"])
  let support = { kitty: true, sixel: true, }
  inspect(
    output_mode_name(resolve_requested_output_mode(options, support)),
    content="Kitty",
  )
}

///|
test "resolve_requested_output_mode falls back from kitty to sixel" {
  let options = parse_args_list(["--kitty", "https://example.com"])
  let support = { kitty: false, sixel: true, }
  inspect(
    output_mode_name(resolve_requested_output_mode(options, support)),
    content="Sixel",
  )
}

///|
test "resolve_requested_output_mode falls back from kitty to text when no graphics are supported" {
  let options = parse_args_list(["--kitty", "https://example.com"])
  let support = { kitty: false, sixel: false, }
  inspect(
    output_mode_name(resolve_requested_output_mode(options, support)),
    content="Text",
  )
}

///|
test "graphics output modes require system glyph provider setup" {
  inspect(is_graphics_output_mode(@shell.OutputMode::Kitty), content="true")
  inspect(is_graphics_output_mode(@shell.OutputMode::Sixel), content="true")
  inspect(is_graphics_output_mode(@shell.OutputMode::Text), content="false")
  inspect(is_graphics_output_mode(@shell.OutputMode::Json), content="false")
}

///|
#cfg(target="js")
test "detect_terminal_graphics_support recognizes kitty envs" {
  let env : Map[String, String] = Map([])
  env["KITTY_WINDOW_ID"] = "1"
  env["TERM"] = "xterm-kitty"
  let support = detect_terminal_graphics_support_from_env(env)
  inspect(support.kitty, content="true")
  inspect(support.sixel, content="false")
}

///|
#cfg(target="js")
test "detect_terminal_graphics_support recognizes sixel envs" {
  let env : Map[String, String] = Map([])
  env["TERM"] = "xterm-sixel"
  let support = detect_terminal_graphics_support_from_env(env)
  inspect(support.kitty, content="false")
  inspect(support.sixel, content="true")
}

///|
test "images are skipped only for outputs that never draw them" {
  let draws = fn(args : Array[String]) {
    output_draws_images(parse_args_list([..args, "https://example.com"]))
  }
  inspect(draws(["--text"]), content="true")
  inspect(draws(["--sixel"]), content="true")
  inspect(draws(["--kitty"]), content="true")
  // The viewport snapshot overlays images on the text.
  inspect(draws(["--headless"]), content="true")
  inspect(draws(["--headless=full"]), content="false")
  inspect(draws(["--extract-main"]), content="false")
}

///|
test "the CSS report is opt-in and does not change the output mode" {
  let default_ = parse_args_list(["https://example.com"])
  inspect(default_.css_report, content="false")
  let report = parse_args_list(["--css-report", "https://example.com"])
  inspect(report.css_report, content="true")
  inspect(report.text, content="true")
}
