-- Cursor mapping between source lines and rendered lines.
-- Run: nvim --headless -u NONE --noplugin -l tests/mapping_test.lua
local helper = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h") .. "/helper.lua")
local mapping = require("marking.mapping")
local renderer = require("marking.renderer")
local T = helper
local s = T.suite("mapping_test")

s.test("forward mapping prefers exact and non-blank rendered lines", function()
  local content = {
    lines = { "  Title", "", "  para one", "  para two", "", "  code A", "  code B" },
    source_line_map = { 1, 1, 3, 4, 4, 6, 7 },
  }
  local source = { "# Title", "", "para one", "para two", "", "```", "code A" } -- 7 lines
  s.eq(mapping.line_for_source(content, 3, source), 3, "exact source line")
  local r, exact = mapping.line_for_source(content, 4, source)
  s.eq(r, 4, "second exact source line")
  s.eq(exact, true, "exact flag")
  local r_blank = mapping.line_for_source(content, 5, source)
  s.eq(r_blank, 6, "blank source line maps to next non-blank rendered line")
  s.ok(r_blank ~= 5, "never returns the blank rendered separator line")
  local r_first = mapping.line_for_source(content, 1, source)
  s.eq(r_first, 1, "first source line")
end)

s.test("forward mapping inside a multi-line block", function()
  local content = {
    lines = { "  para start", "  para continuation", "", "  end" },
    source_line_map = { 1, 1, 1, 4 },
  }
  local source = { "para line 1", "para line 2", "para line 3", "end" }
  local r = mapping.line_for_source(content, 2, source)
  s.ok(r == 1 or r == 2, "unmapped source line resolves inside its block, got " .. tostring(r))
  s.ok(r ~= 0 and r ~= 4, "does not jump to an unrelated later block")
  local r_end = mapping.line_for_source(content, 4, source)
  s.eq(r_end, 4, "exact later block")
end)

s.test("forward mapping before first block / empty content", function()
  local content = {
    lines = { "", "  only block" },
    source_line_map = { 3, 3 },
  }
  local source = { "", "leading blank", "", "block" }
  s.eq(mapping.line_for_source(content, 1, source), 2, "maps to first non-blank rendered line")
  local empty = { lines = {}, source_line_map = {} }
  s.eq(mapping.line_for_source(empty, 2, { "a", "b" }), 1, "empty content falls back to line 1")
end)

s.test("backward mapping and clamping", function()
  local content = { source_line_map = { 1, 1, nil, 5, 6 } }
  s.eq(mapping.source_for_rendered(content, 1, 10), 1, "exact first line")
  s.eq(mapping.source_for_rendered(content, 4, 10), 5, "exact line 4")
  s.eq(mapping.source_for_rendered(content, 3, 10), 1, "unmapped line searches below")
  s.eq(mapping.source_for_rendered(content, 0, 10), 1, "lower clamp")
  s.eq(mapping.source_for_rendered(content, 99, 10), 6, "upper clamp to last mapped line")
  s.eq(mapping.source_for_rendered({ source_line_map = { 1, 2 } }, 2, 1), 1, "clamped to source line count")
end)

s.test("unmapped rendered line prefers nearest below then above", function()
  local content = { source_line_map = { 1, nil, 4 } }
  s.eq(mapping.source_for_rendered(content, 2, 10), 1, "prefers line below")
  local content2 = { source_line_map = { nil, 2, nil } }
  s.eq(mapping.source_for_rendered(content2, 1, 10), 2, "falls back to line above")
end)

s.test("anchor restores exact source line and column", function()
  local view = {
    content = { source_line_map = { 1, 1, 2, 3 } },
    anchor_rline = 2,
    anchor_source_line = 2,
    anchor_source_col = 7,
  }
  local line, col = mapping.source_for_view(view, 2, 3)
  s.eq(line, 2, "anchor line restored")
  s.eq(col, 7, "anchor column restored")
  local line2, col2 = mapping.source_for_view(view, 4, 3)
  s.eq(line2, 3, "other rendered line maps normally")
  s.eq(col2, nil, "no column override away from anchor")
end)

s.test("renderer maps wrapped paragraph and code lines to source lines", function()
  local lines = {}
  for i = 1, 12 do
    lines[#lines + 1] = string.format("Source paragraph line %02d with enough words to wrap in a narrow preview window.", i)
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "```lua"
  lines[#lines + 1] = "local a = 1"
  lines[#lines + 1] = "local b = 2"
  lines[#lines + 1] = "local c = 3"
  lines[#lines + 1] = "```"
  local content = renderer.render(lines, { max_width = 30, images_enabled = false })
  s.ok(#content.lines > 12, "narrow width wraps paragraph into many rendered lines")

  -- Paragraph source lines map to distinct rendered lines instead of all to 1.
  local r1 = mapping.line_for_source(content, 1, lines)
  local r6 = mapping.line_for_source(content, 6, lines)
  local r12 = mapping.line_for_source(content, 12, lines)
  s.eq(r1, 1, "first source line starts at first rendered line")
  s.ok(r6 > r1, "middle source line maps later than start: " .. tostring(r6))
  s.ok(r12 > r6, "later source line maps even later: " .. tostring(r12))

  -- Code block lines map exactly to their source lines.
  local code_start = 14 -- first code line (1-based) after blank line 13 and fence at 14? recalc below
  -- lines: 1..12 paragraphs, 13 blank, 14 fence, 15..17 code, 18 fence
  code_start = 15
  local code_rline = mapping.line_for_source(content, code_start, lines)
  s.eq(content.source_line_map[code_rline], code_start, "first code line exact")
  local code_rline2 = mapping.line_for_source(content, code_start + 1, lines)
  s.eq(content.source_line_map[code_rline2], code_start + 1, "second code line exact")
  s.eq(code_rline2, code_rline + 1, "adjacent code lines are adjacent in preview")
  local back = mapping.source_for_rendered(content, code_rline2, #lines)
  s.eq(back, code_start + 1, "backward mapping for code line")
end)

s.finish()
