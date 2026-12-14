--- Cursor position mapping between source Markdown lines and rendered lines.
local M = {}

local function clamp(v, lo, hi)
  if v < lo then
    return lo
  end
  if v > hi then
    return hi
  end
  return v
end

local function is_nonblank(text)
  return text ~= nil and text:match("%S") ~= nil
end

--- Map a 1-based source line to a 1-based rendered line.
--- Prefers a non-blank rendered line; lines inside a multi-line source block
--- resolve to the rendered block start when no exact line exists.
---@param content table renderer result
---@param src_line integer
---@param source_lines string[]
---@return integer rline
---@return boolean exact
function M.line_for_source(content, src_line, source_lines)
  local map = content.source_line_map or {}
  local lines = content.lines or {}
  local src_count = #source_lines
  if src_count > 0 then
    src_line = clamp(src_line, 1, src_count)
  else
    src_line = 1
  end

  local nonblank = {}
  for i = 1, #lines do
    if is_nonblank(lines[i]) then
      nonblank[#nonblank + 1] = i
    end
  end
  if #nonblank == 0 then
    return 1, false
  end

  local src_text = source_lines[src_line]
  if is_nonblank(src_text) then
    -- Exact rendered line for this source line.
    for _, i in ipairs(nonblank) do
      if map[i] == src_line then
        return i, true
      end
    end
    -- Inside a multi-line block: latest rendered block starting at or before.
    local best_le, best_src
    for _, i in ipairs(nonblank) do
      local m = map[i] or 0
      if m <= src_line and (best_src == nil or m > best_src) then
        best_le, best_src = i, m
      end
    end
    if best_le then
      return best_le, false
    end
  end

  -- Blank source line or before the first block: first rendered line at or
  -- after the source line.
  for _, i in ipairs(nonblank) do
    if (map[i] or 0) >= src_line then
      return i, false
    end
  end
  return nonblank[#nonblank], false
end

--- Map a 1-based rendered line back to a 1-based source line.
---@param content table
---@param rline integer
---@param src_count integer
---@return integer sline
function M.source_for_rendered(content, rline, src_count)
  local map = content.source_line_map or {}
  local n = #map
  if n == 0 then
    return 1
  end
  -- Rendered line counts can exceed source line counts (wrapping), so only the
  -- rendered line index is clamped to the mapping table here.
  rline = clamp(rline, 1, n)
  local function finish(v)
    if src_count and src_count > 0 then
      return clamp(v, 1, src_count)
    end
    return v
  end
  if map[rline] then
    return finish(map[rline])
  end
  for step = 1, n do
    local below = rline - step
    if below >= 1 and map[below] then
      return finish(map[below])
    end
    local above = rline + step
    if above <= n and map[above] then
      return finish(map[above])
    end
  end
  return 1
end

--- Choose the source line that best corresponds to a rendered line, taking an
--- anchor (the source cursor position when the preview was opened) into account
--- so an unmoved preview cursor restores the exact original line and column.
---@param view table
---@param rline integer
---@return integer sline
---@return integer? col 0-based byte column override (only for exact anchor)
function M.source_for_view(view, rline, src_count)
  if view.anchor_rline and rline == view.anchor_rline and view.anchor_source_line then
    local sline = view.anchor_source_line
    if src_count and src_count > 0 then
      sline = clamp(sline, 1, src_count)
    end
    return sline, view.anchor_source_col
  end
  return M.source_for_rendered(view.content, rline, src_count), nil
end

return M
