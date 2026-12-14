-- Inline Markdown parser tests.
-- Run: nvim --headless -u NONE --noplugin -l tests/markdown_test.lua
local helper = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h") .. "/helper.lua")
local T = helper
local markdown = require("marking.markdown")

local s = T.suite("markdown_test")

local function render(text, opts)
  return markdown.render_inline(text, opts or {})
end

local function has_link(result, col_start, col_end, url)
  for _, l in ipairs(result.links) do
    if l.col_start == col_start and l.col_end == col_end and l.url == url then
      return true
    end
  end
  return false
end

s.test("basic inline formatting", function()
  local r = render("Hello **bold** and *italic* and ~~gone~~ and `code` and ==mark==.")
  s.eq(r.text, "Hello bold and italic and gone and code and mark.", "markers stripped")
  s.ok(helper.has_hl(r.highlights, { col = 6, end_col = 10, hl = "Bold" }), "bold highlight")
  s.ok(helper.has_hl(r.highlights, { col = 15, end_col = 21, hl = "Italic" }), "italic highlight")
  s.ok(helper.has_hl(r.highlights, { col = 26, end_col = 30, hl = "DiagnosticDeprecated" }), "strike highlight")
  s.ok(helper.has_hl(r.highlights, { col = 35, end_col = 39, hl = "MarkingInlineCode" }), "inline code highlight")
  s.ok(helper.has_hl(r.highlights, { col = 44, end_col = 48, hl = "MarkingHighlight" }), "highlight group")
end)

s.test("nested bold and italic", function()
  local r = render("**bold _italic_** and ***both***")
  s.eq(r.text, "bold italic and both", "nested markers stripped")
  s.ok(helper.has_hl(r.highlights, { col = 0, end_col = 11, hl = "Bold" }), "outer bold")
  s.ok(helper.has_hl(r.highlights, { col = 5, end_col = 11, hl = "Italic" }), "inner italic")
  s.ok(helper.has_hl(r.highlights, { col = 16, end_col = 20, hl = "Bold" }), "triple bold")
  s.ok(helper.has_hl(r.highlights, { col = 16, end_col = 20, hl = "Italic" }), "triple italic")
end)

s.test("underscore intraword stays literal", function()
  local r = render("foo_bar_baz and _real italic_")
  s.eq(r.text, "foo_bar_baz and real italic", "intraword underscores untouched")
  s.ok(helper.has_hl(r.highlights, { col = 16, end_col = 27, hl = "Italic" }), "real italic highlighted")
end)

s.test("backslash escapes", function()
  local r = render("\\*not italic\\* and \\$5 and \\`code\\`")
  s.eq(r.text, "*not italic* and $5 and `code`", "escaped markers are literal")
  s.eq(#r.highlights, 0, "no highlights from escaped markers")
end)

s.test("code spans take precedence", function()
  local r = render("`**not bold** $x$` and **bold**")
  s.eq(r.text, "**not bold** $x$ and bold", "code span content preserved")
  s.ok(helper.has_hl(r.highlights, { col = 0, end_col = 16, hl = "MarkingInlineCode" }), "code highlight")
  s.ok(not helper.has_hl(r.highlights, { col = 0, end_col = 16, hl = "Bold" }), "no bold in code")
  s.ok(helper.has_hl(r.highlights, { col = 21, end_col = 25, hl = "Bold" }), "bold after code")
end)

s.test("double backtick code span", function()
  local r = render("``code with ` tick`` ok")
  s.eq(r.text, "code with ` tick ok", "double backtick span")
  s.ok(helper.has_hl(r.highlights, { col = 0, end_col = 16, hl = "MarkingInlineCode" }), "code span highlighted")
end)

s.test("links and autolinks", function()
  local r = render("[text](https://example.com \"title\") and <https://neovim.io>")
  s.eq(r.text, "text and https://neovim.io", "link text rendered")
  s.ok(has_link(r, 0, 4, "https://example.com"), "markdown link metadata")
  s.ok(has_link(r, 9, 26, "https://neovim.io"), "autolink metadata")
  s.ok(helper.has_hl(r.highlights, { col = 0, end_col = 4, hl = "Underlined" }), "link underlined")
end)

s.test("link with formatting inside", function()
  local r = render("[**bold** link](u)")
  s.eq(r.text, "bold link", "inner formatting stripped")
  s.ok(helper.has_hl(r.highlights, { col = 0, end_col = 4, hl = "Bold" }), "bold kept inside link")
  s.ok(helper.has_hl(r.highlights, { col = 0, end_col = 9, hl = "Underlined" }), "link underline")
  s.ok(has_link(r, 0, 9, "u"), "link metadata")
end)

s.test("inline image falls back to alt text link", function()
  local r = render("see ![my alt](pic.png) here")
  s.eq(r.text, "see my alt here", "alt text shown inline")
  s.ok(helper.has_hl(r.highlights, { col = 4, end_col = 10, hl = "Underlined" }), "alt underlined")
  s.ok(has_link(r, 4, 10, "pic.png"), "inline image link")
end)

s.test("wikilinks", function()
  local r = render("[[Page|Label]] and [[#My Heading]]")
  s.eq(r.text, "Label and My Heading", "wikilink display text")
  s.ok(helper.has_hl(r.highlights, { col = 0, end_col = 5, hl = "MarkingLinkObsidian" }), "obsidian highlight")
  s.ok(has_link(r, 0, 5, "obsidian://advanced-uri?filepath=Page"), "obsidian URI")
  s.ok(helper.has_hl(r.highlights, { col = 10, end_col = 20, hl = "MarkingLinkAnchor" }), "anchor highlight")
  s.ok(has_link(r, 10, 20, "#my-heading"), "heading anchor slug")
end)

s.test("bare URL truncation", function()
  local long = "https://github.com/neovim/neovim/blob/master/runtime/lua/vim/ui/img.lua"
  local r = render("see " .. long .. ".")
  s.ok(r.text:sub(-1) == ".", "trailing period stays outside URL")
  s.ok(r.text:find("…", 1, true) ~= nil, "long URL truncated with ellipsis")
  s.ok(has_link(r, 4, #r.text - 1, long), "full URL stored in link metadata")
end)

s.test("HTML inline tags and entities", function()
  local r = render('<b>bold</b> <a href="https://x.test">link</a> &amp; &#65; &#x41; &unknown;')
  s.eq(r.text, "bold link & A A &unknown;", "tags stripped and entities decoded")
  s.ok(helper.has_hl(r.highlights, { col = 0, end_col = 4, hl = "Bold" }), "b tag -> Bold")
  s.ok(has_link(r, 5, 9, "https://x.test"), "a tag -> link")
  s.ok(helper.has_hl(r.highlights, { col = 5, end_col = 9, hl = "Underlined" }), "a tag underlined")
end)

s.test("hard break tag", function()
  local r = render("line one<br>line two")
  s.eq(r.text, "line one\2line two", "br becomes hard-break marker")
end)

s.test("inline math text fallback", function()
  local r = render("$E = mc^2$ and \\(a+b\\) and $$x^2$$")
  s.eq(r.text, "E = mc^2 and a+b and x^2", "math delimiters stripped")
  s.ok(helper.has_hl(r.highlights, { col = 0, end_col = 8, hl = "MarkingMath" }), "first math highlighted")
  s.ok(helper.has_hl(r.highlights, { col = 13, end_col = 16, hl = "MarkingMath" }), "paren math highlighted")
  s.ok(helper.has_hl(r.highlights, { col = 21, end_col = 24, hl = "MarkingMath" }), "display math highlighted")
end)

s.test("inline math respects spacing and escapes", function()
  local r = render("costs $5 and $6, not math $ x $ and \\$9")
  s.eq(r.text, "costs $5 and $6, not math $ x $ and $9", "non-math dollar signs preserved")
  s.eq(#r.highlights, 0, "no math highlights")
end)

s.test("inline math placeholder from handler", function()
  local called = {}
  local r = render("before $x+y$ after", {
    max_math_cols = 20,
    math = function(latex, display, info)
      called[#called + 1] = { latex = latex, display = display, max_cols = info.max_cols }
      return { cols = 5, rows = 1, png_path = "/tmp/x.png", img_w = 20, img_h = 10, key = "k" }
    end,
  })
  s.eq(r.text, "before \1\1\1\1\1 after", "formula replaced by width-sized placeholder")
  s.eq(#r.formulas, 1, "one formula recorded")
  s.eq(r.formulas[1].byte_start, 7, "formula byte_start")
  s.eq(r.formulas[1].byte_end, 12, "formula byte_end")
  s.eq(r.formulas[1].cols, 5, "formula cols")
  s.eq(r.formulas[1].png_path, "/tmp/x.png", "formula image path")
  s.eq(called[1].latex, "x+y", "latex passed")
  s.eq(called[1].display, false, "inline display flag")
  s.eq(called[1].max_cols, 20, "max cols forwarded")
  s.eq(#r.highlights, 0, "no fallback math highlight when image is used")
end)

s.test("formula handler failure falls back to text", function()
  local r = render("$x$", { math = function()
    return nil, "latex error"
  end })
  s.eq(r.text, "x", "fallback content shown")
  s.ok(helper.has_hl(r.highlights, { col = 0, end_col = 1, hl = "MarkingMath" }), "fallback highlighted")
  s.eq(#r.formulas, 0, "no formula placement")
end)

s.test("CJK marker spacing closes up", function()
  local r1 = render("这是 **加粗** 文字。")
  s.eq(r1.text, "这是加粗文字。", "spaces around bold between CJK removed")
  local r2 = render("これは **強調** です。")
  s.eq(r2.text, "これは強調です。", "Japanese spaces removed")
  local r3 = render("这是 **API** 文字")
  s.eq(r3.text, "这是 API 文字", "spaces kept around Latin text")
end)

s.test("CJK marker spacing preserves highlight offsets", function()
  local r = render("这是 **加粗** 文字")
  s.eq(r.text, "这是加粗文字", "spaces removed")
  -- 这(3) 是(3) = 6 bytes, 加粗 = 6 bytes at 6..12
  s.ok(helper.has_hl(r.highlights, { col = 6, end_col = 12, hl = "Bold" }), "bold offsets adjusted")
end)

s.test("formula placeholder offsets survive CJK space removal", function()
  local r = render("这是 $x$ 文字", {
    math = function()
      return { cols = 3, rows = 1, png_path = "/tmp/x.png" }
    end,
  })
  -- "这是" 6 bytes + 3 placeholder bytes + "文字" 6 bytes
  s.eq(r.text, "这是\1\1\1文字", "spaces around inline formula between CJK removed")
  s.eq(r.formulas[1].byte_start, 6, "formula offset adjusted after space removal")
  s.eq(r.formulas[1].byte_end, 9, "formula end adjusted")
end)

s.test("space runs collapse and comments are removed", function()
  local r = render("a   b %%hidden%% c <!-- gone --> d")
  s.eq(r.text, "a b c d", "spaces collapsed, comments removed")
end)

s.test("heading slug", function()
  s.eq(markdown.heading_slug("Hello **World**! 100%"), "hello-world-100", "slug strips punctuation and markers")
end)

s.test("link destination parsing", function()
  s.eq(markdown._parse_destination(" <a b.png> \"title\" "), "a b.png", "angle destination with title")
  s.eq(markdown._parse_destination("https://example.com/a_(b) \"t\""), "https://example.com/a_(b)", "paren URL with title")
  s.eq(markdown._parse_destination("pic.png"), "pic.png", "plain destination")
end)

s.finish()
