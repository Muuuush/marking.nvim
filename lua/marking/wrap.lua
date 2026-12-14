--- Display-width aware line wrapping with basic CJK kinsoku rules.
---
--- Rendered inline text uses two control bytes:
---   "\1" — placeholder cells for an inline image/formula (each byte = 1 cell)
---   "\2" — forced hard line break
--- Wrapped segments are contiguous byte slices of the input so highlight and
--- link byte ranges can be projected onto each line without drift.
local M = {}

local NO_BREAK_START = {}
for _, ch in ipairs {
  -- Closing brackets and punctuation that must not start a line.
  "）", "〕", "］", "｝", "〉", "》", "」", "』", "】", "｠", "〙", "〗", "»",
  "‐", "〜", "！", "？", "‼", "⁇", "⁈", "⁉", "・", "：", "；", "。", "．", "、", "，",
  "ゝ", "ゞ", "ヽ", "ヾ", "々", "〻", "ー",
  "ぁ", "ぃ", "ぅ", "ぇ", "ぉ", "っ", "ゃ", "ゅ", "ょ", "ゎ", "ゕ", "ゖ",
  "ァ", "ィ", "ゥ", "ェ", "ォ", "ッ", "ャ", "ュ", "ョ", "ヮ", "ヵ", "ヶ",
  "ㇰ", "ㇱ", "ㇲ", "ㇳ", "ㇴ", "ㇵ", "ㇶ", "ㇷ", "ㇸ", "ㇹ", "ㇺ", "ㇻ", "ㇼ", "ㇽ", "ㇾ", "ㇿ",
  "｡", "､", "｣", "ｧ", "ｨ", "ｩ", "ｪ", "ｫ", "ｯ", "ｬ", "ｭ", "ｮ", "ｰ",
  ")", "]", "}", "!", "?", ",", ".", ";", ":",
} do
  NO_BREAK_START[ch] = true
end

local NO_BREAK_END = {}
for _, ch in ipairs {
  "（", "〔", "［", "｛", "〈", "《", "「", "『", "【", "｟", "〘", "〖", "«", "｢",
  "(", "[", "{",
} do
  NO_BREAK_END[ch] = true
end

M.NO_BREAK_START = NO_BREAK_START
M.NO_BREAK_END = NO_BREAK_END

local function char_width(c)
  if c == "\1" then
    return 1
  end
  return vim.api.nvim_strwidth(c)
end

--- First UTF-8 character of a byte string (control bytes are single chars).
---@param s string
---@return string?
function M.first_char(s)
  return s:match("[%z\1-\127\194-\253][\128-\191]*")
end

--- Last UTF-8 character of a byte string.
---@param s string
---@return string?
function M.last_char(s)
  local last
  for c in s:gmatch("[%z\1-\127\194-\253][\128-\191]*") do
    last = c
  end
  return last
end

local function first_char_at(s, pos)
  return s:sub(pos):match("[%z\1-\127\194-\253][\128-\191]*")
end

local function char_ending_at(s, pos)
  if pos < 1 or pos > #s then
    return nil
  end
  local i = pos
  while i > 1 do
    local b = s:byte(i)
    if b < 0x80 or b >= 0xC0 then
      break
    end
    i = i - 1
  end
  return s:sub(i, pos)
end

M.first_char_at = first_char_at
M.char_ending_at = char_ending_at

--- Characters considered East Asian wide for soft-break spacing.
---@param c string?
---@return boolean
function M.is_east_asian_wide(c)
  if not c then
    return false
  end
  if c == "\1" or c == "\2" then
    return false
  end
  return vim.api.nvim_strwidth(c) >= 2 or NO_BREAK_START[c] == true or NO_BREAK_END[c] == true
end

--- Build unbreakable clusters for a chunk without hard breaks.
---@param chunk string
---@param max_width integer
---@return table[] clusters
local function build_clusters(chunk, max_width)
  local clusters = {}
  local i, n = 1, #chunk
  while i <= n do
    local b = chunk:byte(i)
    if b == 32 then
      i = i + 1
    elseif b == 1 then
      local s = i
      while i <= n and chunk:byte(i) == 1 do
        i = i + 1
      end
      clusters[#clusters + 1] = { s = s, e = i - 1, w = i - s, placeholder = true }
    elseif b < 128 and b ~= 9 then
      local s = i
      while i <= n do
        local bb = chunk:byte(i)
        if bb == 32 or bb == 1 or bb >= 128 then
          break
        end
        i = i + 1
      end
      clusters[#clusters + 1] = { s = s, e = i - 1, w = i - s }
    elseif b == 9 then
      -- Tabs are not expected in inline content, but keep them intact.
      clusters[#clusters + 1] = { s = i, e = i, w = 1 }
      i = i + 1
    else
      local c = first_char_at(chunk, i)
      local w = char_width(c)
      local prev = clusters[#clusters]
      -- Attach narrow non-ASCII letters (e.g. accented Latin) to the previous
      -- cluster so words like "café" stay together.
      if prev and prev.e == i - 1 and w == 1 and not prev.placeholder and not NO_BREAK_START[c] and not NO_BREAK_END[c] then
        prev.e = i + #c - 1
        prev.w = prev.w + w
      else
        clusters[#clusters + 1] = { s = i, e = i + #c - 1, w = w }
      end
      i = i + #c
    end
  end

  -- Kinsoku: glue closing punctuation to what precedes it and opening
  -- brackets to what follows, as long as there is no whitespace between.
  local merged = {}
  for _, c in ipairs(clusters) do
    local prev = merged[#merged]
    if prev then
      local gap = chunk:sub(prev.e + 1, c.s - 1)
      local merge = false
      if gap == "" and not prev.placeholder then
        local first = first_char_at(chunk, c.s)
        local prev_last = char_ending_at(chunk, prev.e)
        local ctext = chunk:sub(c.s, c.e)
        if #ctext == #first and NO_BREAK_START[first] then
          merge = true
        elseif not c.placeholder and prev_last and NO_BREAK_END[prev_last] then
          merge = true
        end
      end
      if merge then
        prev.e = c.e
        prev.w = prev.w + c.w
      else
        merged[#merged + 1] = c
      end
    else
      merged[#merged + 1] = c
    end
  end

  -- Split clusters that are wider than the whole line (long ASCII words).
  -- Placeholder runs are never split.
  local pieces = {}
  for _, c in ipairs(merged) do
    if not c.placeholder and c.w > max_width then
      local rel, cur_start, cur_w = 0, c.s, 0
      for ch in chunk:sub(c.s, c.e):gmatch("[%z\1-\127\194-\253][\128-\191]*") do
        local cw = char_width(ch)
        if cur_w > 0 and cur_w + cw > max_width then
          pieces[#pieces + 1] = { s = cur_start, e = c.s + rel - 1, w = cur_w }
          cur_start = c.s + rel
          cur_w = 0
        end
        cur_w = cur_w + cw
        rel = rel + #ch
      end
      if cur_w > 0 then
        pieces[#pieces + 1] = { s = cur_start, e = c.e, w = cur_w }
      end
    else
      pieces[#pieces + 1] = c
    end
  end
  return pieces
end

---@param chunk string
---@param base_offset integer 0-based byte offset of chunk in the source text
---@param max_width integer
---@return { text: string, byte_start: integer, byte_end: integer }[]
local function wrap_chunk(chunk, base_offset, max_width)
  if chunk == "" then
    return { { text = "", byte_start = base_offset, byte_end = base_offset } }
  end
  local clusters = build_clusters(chunk, max_width)
  if #clusters == 0 then
    return { { text = "", byte_start = base_offset, byte_end = base_offset } }
  end

  local segments = {}
  local cur_s, cur_e, cur_w = nil, nil, 0
  local function flush()
    if cur_s then
      segments[#segments + 1] = {
        text = chunk:sub(cur_s, cur_e),
        byte_start = base_offset + cur_s - 1,
        byte_end = base_offset + cur_e,
      }
      cur_s, cur_e, cur_w = nil, nil, 0
    end
  end

  for _, c in ipairs(clusters) do
    if cur_s == nil then
      cur_s, cur_e, cur_w = c.s, c.e, c.w
    else
      local gap = chunk:sub(cur_e + 1, c.s - 1)
      local gap_w = gap ~= "" and vim.api.nvim_strwidth(gap) or 0
      if cur_w + gap_w + c.w <= max_width then
        cur_e = c.e
        cur_w = cur_w + gap_w + c.w
      else
        flush()
        cur_s, cur_e, cur_w = c.s, c.e, c.w
      end
    end
  end
  flush()
  return segments
end

--- Wrap inline-rendered text into contiguous source slices.
---@param text string
---@param max_width integer
---@return { text: string, byte_start: integer, byte_end: integer }[]
function M.wrap_segments(text, max_width)
  max_width = math.max(1, math.floor(max_width or 1))
  local segments = {}
  local offset = 0
  local start = 1
  local n = #text
  while true do
    local hb = text:find("\2", start, true)
    if hb then
      local chunk = text:sub(start, hb - 1)
      for _, seg in ipairs(wrap_chunk(chunk, offset, max_width)) do
        segments[#segments + 1] = seg
      end
      offset = offset + #chunk + 1
      if hb >= n then
        break
      end
      start = hb + 1
    else
      local chunk = text:sub(start)
      for _, seg in ipairs(wrap_chunk(chunk, offset, max_width)) do
        segments[#segments + 1] = seg
      end
      break
    end
  end
  return segments
end

return M
