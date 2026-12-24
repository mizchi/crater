///|
#export_name("loadFont")
pub fn loadFont(data : Bytes) -> String {
  @font_js.loadFont(data)
}

///|
#export_name("glyphToSvgPath")
pub fn glyphToSvgPath(codepoint : Int32, font_size : Double) -> String {
  @font_js.glyphToSvgPath(codepoint, font_size)
}

///|
#export_name("glyphAdvance")
pub fn glyphAdvance(codepoint : Int32, font_size : Double) -> Double {
  @font_js.glyphAdvance(codepoint, font_size)
}

///|
#export_name("getFontInfo")
pub fn getFontInfo() -> String {
  @font_js.getFontInfo()
}

///|
#export_name("fontName")
pub fn fontName(name_id : Int32) -> String {
  @font_js.fontName(name_id)
}

///|
#export_name("kernAdvance")
pub fn kernAdvance(cp1 : Int32, cp2 : Int32, font_size : Double) -> Double {
  @font_js.kernAdvance(cp1, cp2, font_size)
}

///|
#export_name("layoutText")
pub fn layoutText(text : String, font_size : Double) -> String {
  @font_js.layoutText(text, font_size)
}

///|
#export_name("measureText")
pub fn measureText(text : String, font_size : Double) -> Double {
  @font_js.measureText(text, font_size)
}

///|
#export_name("fontWeightClass")
pub fn fontWeightClass() -> Int32 {
  @font_js.fontWeightClass()
}

///|
#export_name("isFixedPitch")
pub fn isFixedPitch() -> Bool {
  @font_js.isFixedPitch() != 0
}

///|
#export_name("codepointCoverage")
pub fn codepointCoverage() -> String {
  @font_js.codepointCoverage()
}

///|
#export_name("glyphIds")
pub fn glyphIds() -> String {
  @font_js.glyphIds()
}

///|
#export_name("tableSizes")
pub fn tableSizes() -> String {
  @font_js.tableSizes()
}
