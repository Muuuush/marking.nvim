--- GFM pipe table parsing and rendering, styled after md-render.nvim:
--- box-drawing vertical borders, a separator under the header, per-column
--- alignment, and proportional column shrinking when the table is too wide.
local markdown = require("marking.markdown")
local util = require("marking.util")

local M = {}

---@param line string
---@return string[]? cells
local function split_row(line)
  local stripped = line:match("^%s*(.*)$") or line
  if stripped:sub(1, 1) ~= "|" then
    return nil
  end
  local inner = stripped:match("^|(.*)$")
  if not inner then
    return nil
  end
  if inner:sub(-1) == "|" and inner:sub(-2, -2) ~= "\\" then
    inner = inner:sub(1, -2)
  end
  local cells = {}
  local pos = 1
  while pos <= #inner do
    local parts = {}
    while pos <= #inner do
      local c = inner:sub(pos, pos)
      if c == "\\" and inner:sub(pos + 1, pos + 1) == "|" then
        parts[#parts + 1] = "|"
        pos = pos + 2
      elseif c == "|" then
        pos = pos + 1
        break
      else
        parts[#parts + 1] = c
        pos = pos + 1
      end
    end
    cells[#cells + 1] = vim.trim(table.concat(parts))
  end
  return cells
end

---@param line string
---@return string[]? alignments
local function parse_separator(line)
  local cells = split_row(line)
  if not cells or #cells == 0 then
    return nil
  end
  local aligns = {}
  for _, cell in ipairs(cells) do
    if not cell:match("^:?%-+:?$") then
      return nil
    end
    local left = cell:sub(1, 1) == ":"
    local right = cell:sub(-1) == ":"
    if left and right then
      aligns[#aligns + 1] = "center"
    elseif right then
      aligns[#aligns + 1] = "right"
    else
      aligns[#aligns + 1] = "left"
    end
  end
  return aligns
end

local function process_cell(text, inline_opts)
  local parsed = markdown.render_inline(text, inline_opts)
  parsed.text = parsed.text:gsub("\2", " "):gsub("\1", " ")
  return parsed
end

--- Parse table lines. Returns nil when lines are not a valid pipe table.
---@param lines string[]
---@param inline_opts? table
---@return table?
function M.parse(lines, inline_opts)
  inline_opts = inline_opts or {}
  if #lines < 2 then
    return nil
  end
  local header_cells = split_row(lines[1])
  if not header_cells or #header_cells == 0 then
    return nil
  end
  local aligns = parse_separator(lines[2])
  if not aligns or #header_cells ~= #aligns then
    return nil
  end
  local headers = {}
  for _, text in ipairs(header_cells) do
    headers[#headers + 1] = process_cell(text, inline_opts)
  end
  local rows = {}
  for i = 3, #lines do
    local cells = split_row(lines[i])
    if not cells then
      break
    end
    local row = {}
    for col = 1, #aligns do
      row[col] = process_cell(cells[col] or "", inline_opts)
    end
    rows[#rows + 1] = row
  end
  local widths = {}
  for col = 1, #aligns do
    local w = util.width(headers[col].text)
    for _, row in ipairs(rows) do
      w = math.max(w, util.width(row[col].text))
    end
    widths[col] = w
  end
  return {
    headers = headers,
    alignments = aligns,
    rows = rows,
    col_widths = widths,
  }
end

local function clip_cell(cell, max_width)
  local text = cell.text
  local clipped_hls, clipped_links = {}, {}
  local kept_len = #text
  if util.width(text) > max_width then
    local truncated, kept = util.truncate_to_width(text, max_width)
    text = truncated
    kept_len = kept
    for _, hl in ipairs(cell.highlights) do
      if hl.col < kept then
        clipped_hls[#clipped_hls + 1] = {
          col = hl.col,
          end_col = math.min(hl.end_col, kept),
          hl = hl.hl,
        }
      end
    end
    -- Underline the ellipsis to hint that content was truncated.
    clipped_hls[#clipped_hls + 1] = {
      col = kept,
      end_col = kept + #"…",
      hl = "Underlined",
    }
    for _, link in ipairs(cell.links) do
      if link.col_start < kept then
        clipped_links[#clipped_links + 1] = {
          col_start = link.col_start,
          col_end = math.min(link.col_end, kept),
          url = link.url,
        }
      end
    end
  else
    for _, hl in ipairs(cell.highlights) do
      clipped_hls[#clipped_hls + 1] = hl
    end
    for _, link in ipairs(cell.links) do
      clipped_links[#clipped_links + 1] = link
    end
  end
  return text, clipped_hls, clipped_links
end

local function pad_cell(text, width, align)
  local w = util.width(text)
  local total = math.max(0, width - w)
  if align == "right" then
    return string.rep(" ", total) .. text, total
  elseif align == "center" then
    local left = math.floor(total / 2)
    return string.rep(" ", left) .. text .. string.rep(" ", total - left), left
  end
  return text .. string.rep(" ", total), 0
end

--- Render a parsed table.
---@param parsed table
---@param opts { indent: string, max_width: integer }
---@return { lines: string[], highlights: table[][], links: table[][] }
function M.render(parsed, opts)
  opts = opts or {}
  local indent = opts.indent or ""
  local max_width = opts.max_width or 80
  local ncols = #parsed.col_widths
  local widths = vim.deepcopy(parsed.col_widths)
  local sep_width = util.width("│")
  local overhead = util.width(indent) + ncols * (sep_width + 2) + sep_width
  local content_sum = 0
  for _, w in ipairs(widths) do
    content_sum = content_sum + w
  end
  if overhead + content_sum > max_width then
    local budget = math.max(ncols, max_width - overhead)
    local capped_sum = 0
    for _, w in ipairs(widths) do
      capped_sum = capped_sum + math.max(1, w)
    end
    local assigned = 0
    local new_widths = {}
    for col = 1, ncols do
      local proportion = widths[col] / capped_sum
      local w = math.max(1, math.floor(proportion * budget))
      new_widths[col] = w
      assigned = assigned + w
    end
    local remaining = budget - assigned
    while remaining > 0 do
      local best_col, best_deficit = 1, 0
      for col = 1, ncols do
        local deficit = widths[col] - new_widths[col]
        if deficit > best_deficit then
          best_deficit = deficit
          best_col = col
        end
      end
      if best_deficit <= 0 then
        break
      end
      new_widths[best_col] = new_widths[best_col] + 1
      remaining = remaining - 1
    end
    widths = new_widths
  end

  local out_lines, out_hls, out_links = {}, {}, {}

  local function build_row(cells, is_header)
    local parts, hls, lnks = {}, {}, {}
    local byte_pos = #indent
    for col = 1, ncols do
      local cell = cells[col] or { text = "", highlights = {}, links = {} }
      local text, cell_hls, cell_links = clip_cell(cell, widths[col])
      local padded, left_pad = pad_cell(text, widths[col], parsed.alignments[col] or "left")

      local sep = "│ "
      hls[#hls + 1] = { col = byte_pos, end_col = byte_pos + #sep, hl = "FloatBorder" }
      byte_pos = byte_pos + #sep
      local cell_start = byte_pos + left_pad

      for _, hl in ipairs(cell_hls) do
        hls[#hls + 1] = {
          col = cell_start + hl.col,
          end_col = cell_start + hl.end_col,
          hl = hl.hl,
        }
      end
      if is_header and #text > 0 then
        hls[#hls + 1] = { col = cell_start, end_col = cell_start + #text, hl = "Bold" }
      end
      for _, link in ipairs(cell_links) do
        lnks[#lnks + 1] = {
          col_start = cell_start + link.col_start,
          col_end = cell_start + link.col_end,
          url = link.url,
        }
      end
      byte_pos = byte_pos + #padded
      parts[#parts + 1] = sep .. padded
      byte_pos = byte_pos + 1
      parts[#parts + 1] = " "
    end
    parts[#parts + 1] = "│"
    hls[#hls + 1] = { col = byte_pos, end_col = byte_pos + #"│", hl = "FloatBorder" }
    return indent .. table.concat(parts), hls, lnks
  end

  local function build_separator()
    local parts = {}
    for col = 1, ncols do
      parts[#parts + 1] = "│" .. string.rep("─", widths[col] + 2)
    end
    parts[#parts + 1] = "│"
    local line = indent .. table.concat(parts)
    return line, { { col = #indent, end_col = #line, hl = "FloatBorder" } }
  end

  local line, hls, lnks = build_row(parsed.headers, true)
  out_lines[#out_lines + 1], out_hls[#out_hls + 1], out_links[#out_links + 1] = line, hls, lnks
  local sline, shls = build_separator()
  out_lines[#out_lines + 1], out_hls[#out_hls + 1], out_links[#out_links + 1] = sline, shls, {}

  for _, row in ipairs(parsed.rows) do
    local l, h, k = build_row(row, false)
    out_lines[#out_lines + 1], out_hls[#out_hls + 1], out_links[#out_links + 1] = l, h, k
  end

  return { lines = out_lines, highlights = out_hls, links = out_links }
end

M._split_row = split_row
M._parse_separator = parse_separator

return M
