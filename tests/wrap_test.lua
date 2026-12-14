-- Wrapping and kinsoku tests.
-- Run: nvim --headless -u NONE --noplugin -l tests/wrap_test.lua
local helper = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h") .. "/helper.lua")
local wrap = require("marking.wrap")
local T = helper
local s = T.suite("wrap_test")

local function texts(segs)
  local out = {}
  for _, seg in ipairs(segs) do
    out[#out + 1] = seg.text
  end
  return out
end

local function width_of(s)
  return vim.api.nvim_strwidth((s:gsub("\1", " ")))
end

s.test("word wrap at spaces", function()
  local segs = wrap.wrap_segments("hello world foo", 10)
  s.eq(texts(segs), { "hello", "world foo" }, "wrapped words")
  s.eq(segs[1].byte_start, 0, "first byte_start")
  s.eq(segs[1].byte_end, 5, "first byte_end")
  s.eq(segs[2].byte_start, 6, "second byte_start skips the space")
  s.eq(segs[2].byte_end, 15, "second byte_end")
end)

s.test("hard breaks split lines", function()
  local segs = wrap.wrap_segments("line one\2line two", 40)
  s.eq(texts(segs), { "line one", "line two" }, "two segments")
  s.eq(segs[2].byte_start, 9, "offset includes the hard-break byte")
  s.eq(segs[2].byte_end, 17, "second end")
end)

s.test("trailing hard break adds no blank line", function()
  local segs = wrap.wrap_segments("only\2", 20)
  s.eq(texts(segs), { "only" }, "single segment")
end)

s.test("consecutive hard breaks preserve blank lines", function()
  local segs = wrap.wrap_segments("a\2\2b", 20)
  s.eq(texts(segs), { "a", "", "b" }, "middle empty segment")
end)

s.test("CJK wraps between characters", function()
  local segs = wrap.wrap_segments("中文测试文本", 6)
  s.eq(texts(segs), { "中文测", "试文本" }, "three wide cells per line")
end)

s.test("kinsoku closing punctuation stays off line start", function()
  local segs = wrap.wrap_segments("你好，世界", 6)
  -- widths: 你=2 好=2 ，=2 -> first line exactly 6; punctuation remains attached
  s.eq(texts(segs), { "你好，", "世界" }, "comma attached to previous line")
  local segs2 = wrap.wrap_segments("你好，世界", 4)
  -- cannot start with "，", so "好，" sticks to "你" (overflow one line) or
  -- moves as a cluster; verify no line begins with the comma.
  for _, seg in ipairs(segs2) do
    s.ok(seg.text:sub(1, #"，") ~= "，", "no line starts with comma: " .. seg.text)
  end
end)

s.test("kinsoku opening bracket stays with following char", function()
  local segs = wrap.wrap_segments("「测试」", 4)
  s.eq(texts(segs), { "「测", "试」" }, "opening bracket not stranded at line end")
end)

s.test("inline placeholders are atomic", function()
  local segs = wrap.wrap_segments("ab\1\1\1\1cd", 4)
  s.eq(texts(segs), { "ab", "\1\1\1\1", "cd" }, "placeholder run kept whole")
  local segs2 = wrap.wrap_segments("x\1\1\1\1y", 5)
  s.eq(texts(segs2), { "x\1\1\1\1", "y" }, "placeholder stays intact and wraps as a unit")
end)

s.test("byte offsets are contiguous slices", function()
  local text = "alpha beta gamma delta"
  local segs = wrap.wrap_segments(text, 11)
  for _, seg in ipairs(segs) do
    s.eq(text:sub(seg.byte_start + 1, seg.byte_end), seg.text, "slice matches offsets")
    s.ok(width_of(seg.text) <= 11, "segment fits width")
  end
end)

s.test("long word splits at width", function()
  local segs = wrap.wrap_segments("abcdefghijklmnop", 5)
  s.eq(texts(segs), { "abcde", "fghij", "klmno", "p" }, "long ASCII word hard split")
end)

s.test("east asian wide classification", function()
  s.ok(wrap.is_east_asian_wide("中"), "CJK is wide")
  s.ok(wrap.is_east_asian_wide("，"), "CJK punctuation is wide for spacing")
  s.ok(not wrap.is_east_asian_wide("A"), "ASCII is not wide")
  s.ok(not wrap.is_east_asian_wide("\1"), "placeholder not wide")
end)

s.test("mixed CJK and ASCII", function()
  local segs = wrap.wrap_segments("中文abc中文", 6)
  for _, seg in ipairs(segs) do
    s.ok(width_of(seg.text) <= 6, "fits width: " .. seg.text)
  end
  s.eq(table.concat(texts(segs)), "中文abc中文", "no characters lost")
end)

s.finish()
