-- Block renderer / layout style tests.
-- Run: nvim --headless -u NONE --noplugin -l tests/render_test.lua
local helper = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h") .. "/helper.lua")
local callouts = require("marking.callouts")
local renderer = require("marking.renderer")
local util = require("marking.util")
local T = helper
local s = T.suite("render_test")

local function pad_icon(icon)
  if vim.api.nvim_strwidth(icon) == 1 then
    return icon .. " "
  end
  return icon
end

local function render(lines, opts)
  opts = opts or {}
  opts.max_width = opts.max_width or 80
  opts.indent = opts.indent or "  "
  opts.buf_dir = opts.buf_dir or "/tmp"
  if opts.images_enabled == nil then
    opts.images_enabled = false
  end
  return renderer.render(lines, opts)
end

s.test("heading style, icons and blank-line spacing", function()
  local out = render({ "# One", "", "## Two", "", "### Three", "Text" })
  local i1 = pad_icon("󰉫") .. " "
  local i2 = pad_icon("󰉬") .. " "
  local i3 = pad_icon("󰉭") .. " "
  s.eq(out.lines, {
    "  " .. i1 .. "One",
    "",
    "  " .. i2 .. "Two",
    "",
    "  " .. i3 .. "Three",
    "  Text",
  }, "heading lines and spacing")
  local h1 = helper.line_hls(out, 0)
  s.ok(helper.has_hl(h1, { col = 2, end_col = #out.lines[1], hl = "MarkingH1" }), "H1 highlight")
  s.ok(helper.has_hl(helper.line_hls(out, 2), { col = 2, end_col = #out.lines[3], hl = "MarkingH2" }), "H2 highlight")
  s.ok(helper.has_hl(helper.line_hls(out, 4), { col = 2, end_col = #out.lines[5], hl = "MarkingH3" }), "H3 highlight")
  s.ok(out.heading_anchors["one"] == 0 and out.heading_anchors["two"] == 2, "heading anchors recorded")
end)

s.test("ATX closing hashes and setext headings", function()
  local out = render({ "Title", "=====", "", "Sub", "---" })
  s.eq(out.lines[1], "  " .. pad_icon("󰉫") .. " " .. "Title", "setext H1")
  s.eq(out.lines[3], "  " .. pad_icon("󰉬") .. " " .. "Sub", "setext H2")
  local out2 = render({ "## Closing ##" })
  s.eq(out2.lines[1], "  " .. pad_icon("󰉬") .. " " .. "Closing", "closing hashes stripped")
end)

s.test("paragraph inline style and wrapping", function()
  local src = "Paragraph with **bold**, *italic*, ~~strike~~, `inline code`, ==highlight==, [link](https://example.com), $E=mc^2$, and https://neovim.io."
  local out = render({ src })
  s.eq(out.lines, {
    "  Paragraph with bold, italic, strike, inline code, highlight, link, E=mc^2, and",
    "  https://neovim.io.",
  }, "wrapped paragraph lines")
  local hls = helper.line_hls(out, 0)
  s.ok(helper.has_hl(hls, { col = 17, end_col = 21, hl = "Bold" }), "bold")
  s.ok(helper.has_hl(hls, { col = 23, end_col = 29, hl = "Italic" }), "italic")
  s.ok(helper.has_hl(hls, { col = 31, end_col = 37, hl = "DiagnosticDeprecated" }), "strike")
  s.ok(helper.has_hl(hls, { col = 39, end_col = 50, hl = "MarkingInlineCode" }), "code")
  s.ok(helper.has_hl(hls, { col = 52, end_col = 61, hl = "MarkingHighlight" }), "highlight")
  s.ok(helper.has_hl(hls, { col = 63, end_col = 67, hl = "Underlined" }), "link underline")
  s.ok(helper.has_hl(hls, { col = 69, end_col = 75, hl = "MarkingMath" }), "math fallback")
  s.ok(helper.has_hl(helper.line_hls(out, 1), { col = 2, end_col = 19, hl = "Underlined" }), "wrapped URL link")
  s.eq(out.links[1].url, "https://example.com", "link url")
  s.eq(out.links[2].url, "https://neovim.io", "wrapped URL link url")
  s.eq(out.links[2].line, 1, "wrapped link line")
end)

s.test("paragraph continuation joining and hard breaks", function()
  local out = render({ "one line", "two line", "", "hard  ", "break", "", "back\\", "slash" })
  s.eq(out.lines, {
    "  one line two line",
    "",
    "  hard",
    "  break",
    "",
    "  back",
    "  slash",
  }, "soft joins and hard breaks")
end)

s.test("CJK paragraphs join and wrap without extra spaces", function()
  local out = render({
    "太陽系は約46億年前に形成されました。太陽を中心に8つの惑星、",
    "矮小惑星、そして無数の小天体で構成されています。",
  }, { max_width = 24 })
  s.eq(out.lines[1], "  太陽系は約46億年前に形", "first wrapped line")
  s.ok(table.concat(out.lines):find("。太陽", 1, true) ~= nil or table.concat(out.lines):find("惑星、", 1, true) ~= nil, "CJK text preserved")
  for _, line in ipairs(out.lines) do
    s.ok(util.width(line) <= 24, "line fits max width: " .. line)
  end
  local joined = table.concat(out.lines, "\n")
  s.ok(joined:find("、\n", 1, true) == nil, "closing punctuation never starts a wrapped line")
end)

s.test("lists, nesting and checkboxes", function()
  local out = render({
    "- Bullet one",
    "- **Bullet two** with `code`",
    "  - Nested bullet",
    "1. Ordered one",
    "2. Ordered two",
    "- [x] done task",
    "- [ ] todo task",
    "- [-] doing task",
  })
  s.eq(out.lines, {
    "  • Bullet one",
    "  • Bullet two with code",
    "    ◦ Nested bullet",
    "  1. Ordered one",
    "  2. Ordered two",
    "  " .. pad_icon("󰄲") .. " done task",
    "  " .. pad_icon("󰄱") .. " todo task",
    "  " .. pad_icon("󰡖") .. " doing task",
  }, "list lines")
  s.ok(helper.has_hl(helper.line_hls(out, 0), { col = 2, end_col = 6, hl = "Special" }), "bullet highlight")
  s.ok(helper.has_hl(helper.line_hls(out, 1), { col = 6, end_col = 16, hl = "Bold" }), "bold in item")
  s.ok(helper.has_hl(helper.line_hls(out, 2), { col = 2, end_col = 8, hl = "Special" }), "nested bullet highlight")
  s.ok(helper.has_hl(helper.line_hls(out, 3), { col = 2, end_col = 5, hl = "Special" }), "ordered marker highlight")
  s.ok(helper.has_hl(helper.line_hls(out, 5), { col = 2, end_col = #("  " .. pad_icon("󰄲") .. " "), hl = "DiagnosticOk" }), "done checkbox")
  s.ok(helper.has_hl(helper.line_hls(out, 6), { col = 2, end_col = #("  " .. pad_icon("󰄱") .. " "), hl = "Comment" }), "todo checkbox")
  s.ok(helper.has_hl(helper.line_hls(out, 7), { col = 2, end_col = #("  " .. pad_icon("󰡖") .. " "), hl = "DiagnosticWarn" }), "doing checkbox")
end)

s.test("multiline list item continuation aligns", function()
  local out = render({
    "- first line of the item",
    "  continues here",
    "- second item",
  }, { max_width = 26 })
  s.eq(#out.lines >= 2, true, "wrapped list output")
  s.eq(out.lines[1], "  • first line of the item", "first line")
  s.ok(out.lines[2]:match("^    continues here") ~= nil, "continuation joined into item and aligned")
  s.eq(out.lines[#out.lines], "  • second item", "next item after continuation")
end)

s.test("blockquote style", function()
  local out = render({ "> A blockquote line", "> second line" })
  s.eq(out.lines, { "  │ A blockquote line second line" }, "joined quote paragraph")
  s.ok(helper.has_hl(helper.line_hls(out, 0), { col = 2, end_col = 6, hl = "FloatBorder" }), "quote bar highlight")
end)

s.test("blockquote paragraphs", function()
  local out = render({ "> first", ">", "> second" })
  s.eq(out.lines, { "  │ first", "  │", "  │ second" }, "quote paragraph gap keeps the bar")
end)

s.test("callout style and colors", function()
  local out = render({
    "> [!NOTE] Custom title",
    "> Callout body with **bold**.",
    "> second line",
    "",
    "> [!WARNING]",
    "> Warning body",
  })
  local note_icon = pad_icon(callouts.resolve("NOTE").icon)
  local warn_icon = pad_icon(callouts.resolve("WARNING").icon)
  s.eq(out.lines, {
    "  │ " .. note_icon .. " Custom title",
    "  │ Callout body with bold. second line",
    "",
    "  │ " .. warn_icon .. " Warning",
    "  │ Warning body",
  }, "callout lines")
  local h0 = helper.line_hls(out, 0)
  s.ok(helper.has_hl(h0, { col = 2, end_col = 6, hl = "MarkingAlertNote" }), "note bar")
  s.ok(helper.has_hl(h0, { col = 0, end_col = -1, hl = "MarkingAlertNoteBg", hl_eol = true }), "note header bg")
  s.ok(helper.has_hl(helper.line_hls(out, 1), { col = 24, end_col = 28, hl = "Bold" }), "inline formatting in callout body")
  s.ok(helper.has_hl(helper.line_hls(out, 1), { col = 0, end_col = -1, hl = "MarkingAlertNoteBg", hl_eol = true }), "note body bg")
  s.ok(helper.has_hl(helper.line_hls(out, 3), { col = 2, end_col = 6, hl = "MarkingAlertWarning" }), "warning bar")
  s.ok(helper.has_hl(helper.line_hls(out, 4), { col = 0, end_col = -1, hl = "MarkingAlertWarningBg", hl_eol = true }), "warning body bg")
end)

s.test("unknown callout type falls back to Note style", function()
  local out = render({ "> [!FOO] Title", "> body" })
  s.eq(out.lines[1], "  │ " .. pad_icon("❝") .. " Title", "unknown callout header")
  s.ok(helper.has_hl(helper.line_hls(out, 0), { col = 2, end_col = 6, hl = "MarkingAlertNote" }), "uses Note alert highlight")
  s.ok(helper.has_hl(helper.line_hls(out, 1), { col = 0, end_col = -1, hl = "MarkingAlertNoteBg", hl_eol = true }), "uses Note bg")
end)

s.test("callout fold markers and default labels", function()
  local out = render({ "> [!TIP]- Collapsed", "> body", "", "> [!CAUTION]+", "> body" })
  s.eq(out.lines[1], "  │ " .. pad_icon(callouts.resolve("TIP").icon) .. " Collapsed", "fold marker stripped from title")
  s.eq(out.lines[4], "  │ " .. pad_icon(callouts.resolve("CAUTION").icon) .. " Caution", "default label when title empty")
end)

s.test("code blocks base style, highlights and truncation", function()
  local out = render({
    "```lua",
    "local function hello(name)",
    '  return "hi " .. name',
    "end",
    "```",
    "",
    "```lua",
    "local x = 123456789012345678901234567890",
    "```",
  }, { max_width = 30 })
  s.eq(out.lines[1], "  local function hello(name)", "code line")
  s.ok(helper.has_hl(helper.line_hls(out, 0), { col = 0, end_col = #out.lines[1], hl = "String" }), "code base highlight")
  s.ok(helper.has_hl(helper.line_hls(out, 1), { col = 0, end_col = #out.lines[2], hl = "String" }), "second code line")
  s.eq(out.code_blocks[1].language, "lua", "code block language")
  s.eq(out.code_blocks[1].start_line, 0, "code block start line")
  s.eq(out.code_blocks[1].end_line, 2, "code block end line")
  s.eq(out.code_blocks[1].prefix_len, 2, "code block prefix len")
  s.eq(out.code_blocks[1].source_lines, { "local function hello(name)", '  return "hi " .. name', "end" }, "code sources")
  local long_line = out.lines[5]
  s.ok(long_line ~= nil, "long code line present")
  s.ok(util.width(long_line) <= 30, "long code line truncated to width")
  s.ok(long_line:find("…", 1, true) ~= nil, "truncated with ellipsis")
  local long_hls = helper.line_hls(out, 4)
  s.ok(helper.has_hl(long_hls, { hl = "Underlined" }), "ellipsis underlined")
  s.eq(out.code_blocks[2].source_lines[1], "local x = 123456789012345678901234567890", "untruncated source retained")
end)

s.test("tables: borders, alignment, header bold", function()
  local out = render({
    "| Name | Value | Note |",
    "|:-----|:-----:|-----:|",
    "| alpha | 1 | left |",
    "| **beta** | 22 | right |",
  })
  s.eq(out.lines, {
    "  │ Name  │ Value │  Note │",
    "  │───────│───────│───────│",
    "  │ alpha │   1   │  left │",
    "  │ beta  │  22   │ right │",
  }, "table lines")
  s.ok(helper.has_hl(helper.line_hls(out, 0), { col = 2, end_col = 6, hl = "FloatBorder" }), "table border hl")
  s.ok(helper.has_hl(helper.line_hls(out, 0), { col = 6, end_col = 10, hl = "Bold" }), "header bold")
  s.ok(helper.has_hl(helper.line_hls(out, 1), { col = 2, end_col = #out.lines[2], hl = "FloatBorder" }), "separator full border")
  s.ok(helper.has_hl(helper.line_hls(out, 3), { col = 6, end_col = 10, hl = "Bold" }), "cell bold")
end)

s.test("table shrinks proportionally and truncates", function()
  local out = render({
    "| Feature | Description | Syntax |",
    "|---------|-------------|--------|",
    "| **Bold** | Inline formatting is rendered inside table cells that exceed width | **text** / ~~text~~ |",
  }, { max_width = 40 })
  s.eq(#out.lines, 3, "table rows kept")
  for _, line in ipairs(out.lines) do
    s.ok(util.width(line) <= 40, "table line fits max width: " .. line)
  end
  s.ok(out.lines[3]:find("…", 1, true) ~= nil, "cell truncated with ellipsis")
end)

s.test("table inside blockquote", function()
  local out = render({ "> | A | B |", "> |---|---|", "> | 1 | 2 |" })
  s.eq(out.lines[1], "  │ │ A │ B │", "quote bar before table")
  s.ok(helper.has_hl(helper.line_hls(out, 0), { col = 2, end_col = 6, hl = "FloatBorder" }), "quote bar hl")
  s.eq(#out.lines, 3, "separator and data row rendered")
end)

s.test("thematic break style and spacing", function()
  local out = render({ "before", "", "---", "", "after" }, { max_width = 20 })
  s.eq(out.lines[1], "  before", "before paragraph")
  s.eq(out.lines[2], "", "blank before rule")
  s.eq(out.lines[3], "  " .. string.rep("─", 18), "rule spans content width")
  s.eq(out.lines[4], "", "blank after rule")
  s.eq(out.lines[5], "  after", "after paragraph")
  s.ok(helper.has_hl(helper.line_hls(out, 2), { col = 0, end_col = #out.lines[3], hl = "FloatBorder" }), "rule highlight")
end)

s.test("image block placement and header", function()
  local seen_opts
  local out = render({ "![card](img.png)" }, {
    max_width = 40,
    images_enabled = true,
    buf_dir = "/base",
    image_loader = function(src, o)
      seen_opts = { src = src, o = o }
      return { png_path = "/tmp/fake.png", img_w = 80, img_h = 40, cols = 10, rows = 3 }
    end,
  })
  local icon = pad_icon("󰋩")
  s.eq(out.lines[1], "  " .. icon .. " card", "image header")
  s.ok(helper.has_hl(helper.line_hls(out, 0), { hl = "Comment" }), "image name Comment hl")
  s.eq(out.lines[2], "", "image placeholder line 1")
  s.eq(out.lines[3], "", "image placeholder line 2")
  s.eq(out.lines[4], "", "image placeholder line 3")
  s.eq(#out.lines, 4, "header + 3 rows")
  s.eq(#out.placements, 1, "one placement")
  local p = out.placements[1]
  s.eq(p.kind, "image", "image placement kind")
  s.eq(p.line, 1, "placement starts after header")
  s.eq(p.col, 15, "image centered horizontally")
  s.eq(p.rows, 3, "image rows")
  s.eq(p.cols, 10, "image cols")
  s.eq(p.title, "card", "image title is alt")
  s.eq(seen_opts.src, "img.png", "loader source")
  s.eq(seen_opts.o.base_dir, "/base", "loader base_dir")
  s.eq(seen_opts.o.max_cols, 38, "loader max_cols")
  s.eq(seen_opts.o.max_rows, 25, "loader max_rows")
end)

s.test("image block error and text fallback", function()
  local err_out = render({ "![bad](missing.png)" }, {
    max_width = 80,
    images_enabled = true,
    image_loader = function()
      return nil, "image not found: missing.png"
    end,
  })
  s.ok(err_out.lines[2]:find("Failed to load image (image not found: missing.png)", 1, true) ~= nil, "error text shown")
  s.eq(#err_out.placements, 0, "no placement on error")
  s.ok(helper.has_hl(helper.line_hls(err_out, 1), { hl = "MarkingImageError" }), "error highlighted")

  local fb = render({ "![alt](x.png)" }, { images_enabled = false })
  s.eq(#fb.placements, 0, "text fallback has no placement")
  s.ok(helper.has_hl(helper.line_hls(fb, 0), { hl = "Underlined" }), "fallback name underlined")
end)

s.test("inline formula placement and wrapping", function()
  local calls = {}
  local out = render({ "Value $x+y$ end." }, {
    max_width = 30,
    math = function(latex, display, info)
      calls[#calls + 1] = { latex = latex, display = display, max_cols = info.max_cols }
      return { cols = 6, rows = 1, png_path = "/tmp/f.png", img_w = 36, img_h = 12, key = "k1" }
    end,
  })
  s.eq(out.lines, { "  Value " .. string.rep(" ", 6) .. " end." }, "inline formula reserves blank cells")
  s.eq(#out.placements, 1, "one inline placement")
  local p = out.placements[1]
  s.eq(p.kind, "math_inline", "inline kind")
  s.eq(p.line, 0, "inline line")
  s.eq(p.line, 0, "inline line index")
  s.eq(p.col, 8, "inline column after 'Value '")
  s.eq(p.cols, 6, "inline cols")
  s.eq(p.rows, 1, "inline rows")
  s.eq(p.png_path, "/tmp/f.png", "inline image path")
  s.eq(calls[1].latex, "x+y", "latex text")
  s.eq(calls[1].display, false, "inline display false")
  s.eq(calls[1].max_cols, 27, "inline max_cols budget")
end)

s.test("inline formula wraps to next line and maps column", function()
  local out = render({ "1234567890 123456 $x$" }, {
    max_width = 24,
    math = function()
      return { cols = 4, rows = 1, png_path = "/tmp/f.png", img_w = 24, img_h = 12 }
    end,
  })
  -- body width 22: "1234567890 123456" is 17 wide; adding " " + 4 = 22 fits.
  s.eq(out.lines[1], "  1234567890 123456 " .. string.rep(" ", 4), "formula on the same line")
  s.eq(out.placements[1].line, 0, "placement line")
  s.eq(out.placements[1].col, 2 + 17 + 1, "placement column")
end)

s.test("multi-row inline formula reserves extra rows", function()
  local out = render({ "before $\\frac{a}{b}$ after", "", "next line" }, {
    max_width = 40,
    math = function()
      return { cols = 8, rows = 2, png_path = "/tmp/f.png", img_w = 48, img_h = 28 }
    end,
  })
  s.eq(out.lines[1], "  before " .. string.rep(" ", 8) .. " after", "inline line")
  s.eq(out.lines[2], "", "extra row reserved")
  s.eq(out.lines[3], "  next line", "following paragraph shifts down")
  s.eq(out.placements[1].rows, 2, "formula rows")
  s.eq(out.placements[1].line, 0, "formula starts on its line")
end)

s.test("block formula placement and text fallback", function()
  local out = render({
    "$$",
    "a+b",
    "$$",
  }, {
    max_width = 40,
    math = function(latex, display)
      s.eq(display, true, "display flag")
      return { cols = 12, rows = 2, png_path = "/tmp/b.png", img_w = 72, img_h = 32, key = "bk" }
    end,
  })
  s.eq(out.lines, { "", "" }, "two reserved rows")
  s.eq(#out.placements, 1, "one block placement")
  local p = out.placements[1]
  s.eq(p.kind, "math_block", "block kind")
  s.eq(p.line, 0, "block line")
  s.eq(p.col, 14, "block centered")
  s.eq(p.rows, 2, "block rows")
  s.eq(p.cols, 12, "block cols")

  local fb = render({ "$$", "\\int_0^1 x dx", "$$" }, { max_width = 40 })
  s.eq(fb.lines, { "  \\int_0^1 x dx" }, "fallback math source line")
  s.ok(helper.has_hl(helper.line_hls(fb, 0), { col = 0, end_col = #fb.lines[1], hl = "MarkingMath" }), "math fallback highlight")
  s.eq(#fb.placements, 0, "no placements in fallback")
end)

s.test("single-line math block forms", function()
  local out = render({ "$$a^2$$", "", "\\[b^2\\]" }, {
    max_width = 30,
    math = function(latex, display)
      s.eq(display, true, "display flag")
      return { cols = 6, rows = 1, png_path = "/tmp/" .. latex .. ".png", img_w = 36, img_h = 12 }
    end,
  })
  s.eq(#out.placements, 2, "both forms rendered")
  s.eq(out.placements[1].title, "a^2", "first formula")
  s.eq(out.placements[2].title, "b^2", "second formula")
end)

s.test("math block failure falls back cleanly", function()
  local out = render({ "$$", "\\bad{", "$$" }, {
    math = function()
      return nil, "latex failed"
    end,
  })
  s.eq(out.lines, { "  \\bad{" }, "fallback after handler failure")
  s.ok(helper.has_hl(helper.line_hls(out, 0), { hl = "MarkingMath" }), "fallback highlighted")
end)

s.test("HTML comments and headings", function()
  local out = render({
    "<!--",
    "hidden",
    "-->",
    "<h2>HTML Title</h2>",
    "<!-- single -->",
    "visible",
  })
  local idx, line = helper.find_line(out, "HTML Title")
  s.ok(idx ~= nil, "HTML heading rendered")
  s.eq(line, "  " .. pad_icon("󰉬") .. " HTML Title", "HTML heading styled as H2")
  for _, l in ipairs(out.lines) do
    s.ok(not l:find("hidden", 1, true), "comment body hidden")
    s.ok(not l:find("single", 1, true), "single-line comment hidden")
  end
  local vidx = helper.find_line(out, "visible")
  s.ok(vidx ~= nil, "content after comments rendered")
end)

s.test("list and code block inside callout", function()
  local out = render({
    "> [!TIP] Inside",
    "> - one",
    "> - two",
    "> ",
    "> ```lua",
    "> local a = 1",
    "> ```",
  })
  s.eq(out.lines[1], "  │ " .. pad_icon(callouts.resolve("TIP").icon) .. " Inside", "callout header")
  s.ok(out.lines[2]:match("^  │ • one$") ~= nil, "list item in callout: " .. out.lines[2])
  s.eq(out.lines[3], "  │ • two", "second list item")
  local code_idx, code_line = helper.find_line(out, "local a = 1")
  s.ok(code_idx ~= nil, "code line in callout")
  s.ok(code_line:match("^  │ local a = 1$") ~= nil, "code keeps the quote bar: " .. tostring(code_line))
  local hls = helper.line_hls(out, code_idx)
  s.ok(helper.has_hl(hls, { col = 2, end_col = 6, hl = "MarkingAlertTip" }), "callout code bar uses alert colour")
  local block = out.code_blocks[1]
  s.ok(block ~= nil, "code block recorded")
  if block then
    s.eq(block.start_line, code_idx, "code block start")
    s.eq(block.language, "lua", "code language")
    s.eq(block.prefix_len, #"  │ ", "code prefix includes quote bar")
  end
end)

s.finish()
