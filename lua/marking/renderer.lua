--- Block-level Markdown renderer.
---
--- Produces lines with byte-range highlights/links plus placements for images
--- and formulas. The layout, spacing, highlight groups and glyphs follow
--- md-render.nvim's preview style.
local callouts = require("marking.callouts")
local image = require("marking.image")
local markdown = require("marking.markdown")
local table_mod = require("marking.table")
local util = require("marking.util")
local wrap = require("marking.wrap")

local M = {}

local HEADING_ICONS = { "󰉫", "󰉬", "󰉭", "󰉮", "󰉯", "󰉰" }
local BULLETS = { "•", "◦", "▪" }
local IMAGE_EXTS = { png = true, jpg = true, jpeg = true, gif = true, webp = true, bmp = true, svg = true }

local function pad_icon(icon)
  if vim.api.nvim_strwidth(icon) == 1 then
    return icon .. " "
  end
  return icon
end

local function copy_list(t)
  local out = {}
  for i, v in ipairs(t or {}) do
    out[i] = v
  end
  return out
end

local function is_blank(line)
  return line == nil or line:match("^%s*$") ~= nil
end

local function trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Split one blockquote marker level off a line.
local function split_quote_marker(line)
  local content = line:match("^%s*>%s?(.*)$")
  return content
end

local function is_thematic_break(line)
  local stripped = line:gsub("%s", "")
  if #stripped < 3 then
    return false
  end
  local ch = stripped:sub(1, 1)
  if ch ~= "-" and ch ~= "*" and ch ~= "_" then
    return false
  end
  return stripped:match("^" .. vim.pesc(ch) .. "+$") ~= nil
end

--- Parse a fenced code block opener.
---@return { indent: string, char: string, len: integer, info: string, lang: string }?
local function fence_opening(line)
  local indent, marker, info = line:match("^([ \t]*)(`+)([^`]*)$")
  if not marker then
    indent, marker, info = line:match("^([ \t]*)(~+)(.*)$")
  end
  if not marker or #marker < 3 then
    return nil
  end
  info = trim(info or "")
  local lang = info:match("^(%S+)") or ""
  local colon = lang:find(":", 1, true)
  if colon then
    lang = lang:sub(1, colon - 1)
  end
  return {
    indent = indent:gsub("\t", "    "),
    char = marker:sub(1, 1),
    len = #marker,
    info = info,
    lang = lang,
  }
end

local function fence_closes(line, fence)
  local rest = line:match("^%s*(.*)$") or ""
  local count = 0
  while rest:sub(count + 1, count + 1) == fence.char do
    count = count + 1
  end
  if count < fence.len then
    return false
  end
  return rest:sub(count + 1):match("^%s*$") ~= nil
end

local function strip_indent(line, n)
  local i = 0
  while i < n and (line:sub(i + 1, i + 1) == " ") do
    i = i + 1
  end
  return line:sub(i + 1)
end

--- Parse a list item line.
local function parse_list_line(line)
  if is_thematic_break(line) then
    return nil
  end
  local indent, marker, rest = line:match("^([ \t]*)([-*+])%s+(.*)$")
  if marker then
    return { indent = indent:gsub("\t", "    "), marker = marker, ordered = false, rest = rest }
  end
  indent, marker, rest = line:match("^([ \t]*)(%d+[.)])%s+(.*)$")
  if marker then
    return { indent = indent:gsub("\t", "    "), marker = marker, ordered = true, rest = rest }
  end
  return nil
end

local function is_math_block_open(line)
  if line:match("^%s*%$%$%s*$") then
    return "$$"
  end
  if line:match("^%s*\\%[%s*$") then
    return "\\["
  end
  return nil
end

local function is_math_block_close(line, kind)
  if kind == "$$" then
    return line:match("^%s*%$%$%s*$") ~= nil
  end
  return line:match("^%s*\\%]%s*$") ~= nil
end

--- Join source lines into one paragraph, honouring hard breaks and CJK
--- spacing rules.
local function join_soft_lines(raw_lines)
  local text = ""
  for idx, raw in ipairs(raw_lines) do
    local hard = false
    if idx < #raw_lines then
      if raw:match("\\%s*$") and not raw:match("\\\\%s*$") then
        hard = true
        raw = raw:gsub("\\%s*$", "")
      elseif raw:match("  +$") then
        hard = true
        raw = raw:gsub("%s+$", "")
      end
    else
      raw = raw:gsub("%s+$", "")
    end
    local piece = raw:match("^%s*(.-)%s*$") or raw
    if piece ~= "" then
      if text ~= "" and text:sub(-1) ~= "\2" then
        local lc = wrap.last_char(text)
        local fc = wrap.first_char(piece)
        if not (lc and fc and wrap.is_east_asian_wide(lc) and wrap.is_east_asian_wide(fc)) then
          text = text .. " "
        end
      end
      text = text .. piece
      if hard then
        text = text .. "\2"
      end
    end
  end
  return (text:gsub("\2+$", ""))
end

--- Detect a standalone image line.
---@return string? alt
---@return string? src
local function detect_image_line(raw_line)
  local line = raw_line:gsub("(!%b[]%b())%s*%b{}", "%1")
  -- Headings whose only content is an image.
  local image_part = line:match("^%s*#+%s+(.-)%s*$") or line
  local stripped = trim(image_part)

  -- Linked image: [![alt](src)](url)
  local alt, src = stripped:match("^%[!%[([^%]]*)%]%((.-)%)%]%((.-)%)$")
  if alt and src then
    return alt, markdown._parse_destination(src)
  end
  -- Markdown image: ![alt](src)
  alt, src = stripped:match("^!%[([^%]]*)%]%((.-)%)$")
  if alt and src then
    return alt, markdown._parse_destination(src)
  end
  -- HTML img
  local tag = stripped:match("^(<img%s[^>]*>)$")
  if tag then
    src = tag:match('src%s*=%s*"([^"]*)"') or tag:match("src%s*=%s*'([^']*)'")
    alt = tag:match('alt%s*=%s*"([^"]*)"') or tag:match("alt%s*=%s*'([^']*)'") or ""
    if src then
      return alt, src
    end
  end
  -- Obsidian embed: ![[file|alt]]
  local embed = stripped:match("^!%[%[(.-)%]%]$")
  if embed then
    local target = embed:match("^([^|#]+)") or embed
    local caption = embed:match("|(.+)$")
    local ext = target:match("%.([%w]+)$")
    if ext and IMAGE_EXTS[ext:lower()] then
      return caption or (target:match("([^/]+)$") or target), target
    end
  end
  return nil
end

---@param raw_lines string[]
---@return boolean
local function is_table_start(lines, i)
  if i + 1 > #lines then
    return false
  end
  local first = lines[i]
  local second = lines[i + 1]
  if not first:find("|", 1, true) or is_blank(second) then
    return false
  end
  -- Fast check on the separator row before full parsing.
  if not second:match("^%s*|") then
    return false
  end
  return table_mod.parse({ first, second }) ~= nil
end

---@class Marking.Renderer
local Renderer = {}
Renderer.__index = Renderer

local function new_renderer(opts)
  opts = opts or {}
  local b = setmetatable({
    lines = {},
    highlights = {},
    links = {},
    code_blocks = {},
    placements = {},
    source_line_map = {},
    heading_anchors = {},
    max_width = opts.max_width or 80,
    base_indent = opts.indent or "  ",
    buf_dir = opts.buf_dir or vim.fn.getcwd(),
    images_enabled = opts.images_enabled ~= false,
    image_loader = opts.image_loader,
    image_max_rows = opts.max_image_rows or 25,
    math_fn = opts.math,
    cell = opts.cell,
    last_kind = nil,
    _src = 1,
    _hl_by_line = {},
  }, Renderer)
  return b
end

function Renderer:add_line(text, hls, src_line)
  self.lines[#self.lines + 1] = text
  self.source_line_map[#self.source_line_map + 1] = src_line or self._src
  local idx = #self.lines - 1
  if hls and #hls > 0 then
    local entry = { line = idx, groups = hls }
    self.highlights[#self.highlights + 1] = entry
    self._hl_by_line[idx] = entry
  end
end

function Renderer:add_hl(line_idx, group)
  local entry = self._hl_by_line[line_idx]
  if not entry then
    entry = { line = line_idx, groups = {} }
    self.highlights[#self.highlights + 1] = entry
    self._hl_by_line[line_idx] = entry
  end
  entry.groups[#entry.groups + 1] = group
end

--- Ensure exactly one blank line before a block following md-render.nvim's
--- spacing rules: headings get a blank line before them, and blocks directly
--- after a heading omit the blank line.
function Renderer:ensure_blank(kind)
  if #self.lines == 0 then
    return
  end
  local last = self.lines[#self.lines]
  if last:match("^%s*$") then
    return
  end
  local follows_heading_directly = self.last_kind == "heading"
    and kind ~= "heading"
    and kind ~= "hr"
    and kind ~= "table"
  if follows_heading_directly then
    return
  end
  self:add_line("", nil, self._src)
end

function Renderer:plain_container()
  return {
    prefix = self.base_indent,
    prefix_hls = {},
    trailing = {},
    is_quote = false,
  }
end

--- Create a math callback capped to the available body width.
function Renderer:math_callback(max_cols)
  if not self.math_fn then
    return nil
  end
  local engine = self
  return function(latex, display, info)
    local cap = math.max(2, (info and info.max_cols) or max_cols or 20)
    local ok, res = pcall(engine.math_fn, latex, display, { max_cols = cap, cell = engine.cell })
    if ok then
      return res
    end
    return nil
  end
end

--- Emit parsed inline content wrapped with prefixes.
---@param parsed table result of markdown.render_inline
---@param spec { prefix_first: string, prefix_cont: string, hls_first: table[], hls_cont: table[], trailing: table[] }
function Renderer:emit_wrapped(parsed, spec)
  local prefix_first = spec.prefix_first or ""
  local prefix_cont = spec.prefix_cont or prefix_first
  local prefix_w = math.max(util.width(prefix_first), util.width(prefix_cont))
  local wrap_width = math.max(1, self.max_width - prefix_w)
  local segments = wrap.wrap_segments(parsed.text, wrap_width)

  -- Map formulas to their wrapped segment and cell column.
  local formulas_by_seg = {}
  for _, f in ipairs(parsed.formulas or {}) do
    for si, seg in ipairs(segments) do
      if f.byte_start >= seg.byte_start and f.byte_start < seg.byte_end then
        local rel = f.byte_start - seg.byte_start
        local before = seg.text:sub(1, rel):gsub("\1", " ")
        formulas_by_seg[si] = formulas_by_seg[si] or {}
        formulas_by_seg[si][#formulas_by_seg[si] + 1] = { formula = f, col = util.width(before) }
        break
      end
    end
  end

  for si, seg in ipairs(segments) do
    local is_first = si == 1
    local prefix = is_first and prefix_first or prefix_cont
    local prefix_bytes = #prefix
    local prefix_hls = is_first and (spec.hls_first or {}) or (spec.hls_cont or {})
    local groups = copy_list(prefix_hls)

    for _, hl in ipairs(parsed.highlights or {}) do
      local s = math.max(hl.col, seg.byte_start)
      local e = math.min(hl.end_col, seg.byte_end)
      if e > s then
        groups[#groups + 1] = {
          col = prefix_bytes + (s - seg.byte_start),
          end_col = prefix_bytes + (e - seg.byte_start),
          hl = hl.hl,
        }
      end
    end

    local line_idx = #self.lines
    local text = seg.text:gsub("\1", " ")
    local line_text = prefix .. text
    for _, group in ipairs(spec.trailing or {}) do
      groups[#groups + 1] = group
    end
    for _, link in ipairs(parsed.links or {}) do
      local s = math.max(link.col_start, seg.byte_start)
      local e = math.min(link.col_end, seg.byte_end)
      if e > s then
        self.links[#self.links + 1] = {
          line = line_idx,
          col_start = prefix_bytes + (s - seg.byte_start),
          col_end = prefix_bytes + (e - seg.byte_start),
          url = link.url,
        }
      end
    end
    local seg_src
    if spec.source_for_segment then
      seg_src = spec.source_for_segment(seg, si)
    elseif spec.segment_sources then
      seg_src = spec.segment_sources[si]
    end
    self:add_line(line_text, groups, seg_src)

    local extra_rows = 0
    for _, finfo in ipairs(formulas_by_seg[si] or {}) do
      local f = finfo.formula
      self.placements[#self.placements + 1] = {
        kind = f.display and "math_inline_display" or "math_inline",
        line = line_idx,
        col = util.width(prefix) + finfo.col,
        cols = f.cols,
        rows = f.rows or 1,
        png_path = f.png_path,
        img_w = f.img_w,
        img_h = f.img_h,
        title = f.latex,
        latex = f.latex,
        key = f.key,
      }
      extra_rows = math.max(extra_rows, (f.rows or 1) - 1)
    end
    if extra_rows > 0 then
      local extra_text = prefix_cont:gsub("%s+$", "")
      for _ = 1, extra_rows do
        local extra_groups = copy_list(spec.hls_cont or {})
        for _, group in ipairs(spec.trailing or {}) do
          extra_groups[#extra_groups + 1] = group
        end
        self:add_line(extra_text, extra_groups, seg_src)
      end
    end
  end
end

--- Build a source-line lookup for wrapped paragraph segments. The joined text
--- has markers collapsed and is wrapped into contiguous slices, so segment
--- byte offsets are mapped proportionally onto the trimmed source line lengths.
local function paragraph_source_lookup(raw_lines, src_start, parsed_text)
  local n = #raw_lines
  if not src_start or n <= 1 then
    return nil
  end
  local weights = {}
  local total = 0
  for idx, raw in ipairs(raw_lines) do
    local piece = raw:gsub("^%s+", ""):gsub("%s+$", "")
    if idx < n then
      piece = piece:gsub("\\$", "")
    end
    local w = #piece
    if w < 1 then
      w = 1
    end
    total = total + w
    weights[idx] = total
  end
  local parsed_len = math.max(1, #parsed_text)
  return function(seg)
    if n == 1 then
      return src_start
    end
    local ratio = math.max(0, math.min(1, (seg.byte_start or 0) / parsed_len))
    local offset = ratio * total
    for idx, cumulative in ipairs(weights) do
      if offset < cumulative or idx == n then
        return src_start + idx - 1
      end
    end
    return src_start
  end
end

function Renderer:render_paragraph(raw_lines, container, src_start)
  local text = join_soft_lines(raw_lines)
  if text == "" then
    return
  end
  container = container or self:plain_container()
  local prefix_w = util.width(container.prefix)
  local wrap_width = math.max(1, self.max_width - prefix_w)
  local parsed = markdown.render_inline(text, {
    math = self:math_callback(wrap_width),
    max_math_cols = math.max(2, wrap_width - 1),
  })
  self:emit_wrapped(parsed, {
    prefix_first = container.prefix,
    prefix_cont = container.prefix,
    hls_first = container.prefix_hls,
    hls_cont = container.prefix_hls,
    trailing = container.trailing,
    source_for_segment = paragraph_source_lookup(raw_lines, src_start, parsed.text),
  })
end

function Renderer:render_heading(level, content)
  self:ensure_blank("heading")
  local container = self:plain_container()
  local wrap_width = math.max(1, self.max_width - util.width(container.prefix))
  local icon_prefix = pad_icon(HEADING_ICONS[level]) .. " "
  local icon_len = #icon_prefix

  local parsed = markdown.render_inline(trim(content), {
    math = self:math_callback(wrap_width),
    max_math_cols = math.max(2, wrap_width - util.width(icon_prefix) - 1),
  })
  -- Prepend the icon after inline parsing so its double padding (when the
  -- glyph is one cell wide) is not collapsed by inline space normalisation.
  for _, hl in ipairs(parsed.highlights) do
    hl.col = hl.col + icon_len
    hl.end_col = hl.end_col + icon_len
  end
  for _, link in ipairs(parsed.links) do
    link.col_start = link.col_start + icon_len
    link.col_end = link.col_end + icon_len
  end
  for _, f in ipairs(parsed.formulas) do
    f.byte_start = f.byte_start + icon_len
    f.byte_end = f.byte_end + icon_len
  end
  parsed.text = icon_prefix .. parsed.text

  local start_line = #self.lines
  table.insert(parsed.highlights, 1, { col = 0, end_col = #parsed.text, hl = "MarkingH" .. level })
  self:emit_wrapped(parsed, {
    prefix_first = container.prefix,
    prefix_cont = container.prefix,
    hls_first = container.prefix_hls,
    hls_cont = container.prefix_hls,
    trailing = container.trailing,
  })
  local slug = markdown.heading_slug(content)
  if slug ~= "" then
    self.heading_anchors[slug] = start_line
  end
end

function Renderer:render_code_block(content_lines, lang, opts)
  opts = opts or {}
  local container = opts.container or self:plain_container()
  local fence_indent = opts.fence_indent or ""
  local prefix = container.prefix .. fence_indent
  local plain_code = container.prefix == self.base_indent and #container.prefix_hls == 0
  local start_line = #self.lines
  local code_block_prefix = prefix

  for idx, raw in ipairs(content_lines) do
    local line_src = nil
    if opts.src_line_start then
      line_src = opts.src_line_start + idx - 1
    end
    local full = prefix .. raw
    local line_text, groups
    if util.width(full) > self.max_width then
      local allowed = math.max(1, self.max_width - util.width(prefix))
      local truncated, kept = util.truncate_to_width(raw, allowed)
      line_text = prefix .. truncated
      groups = copy_list(container.prefix_hls)
      if plain_code then
        groups = {
          { col = 0, end_col = #prefix + kept, hl = "String" },
          { col = #prefix + kept, end_col = #line_text, hl = "Underlined" },
        }
      else
        groups[#groups + 1] = { col = #prefix, end_col = #prefix + kept, hl = "String" }
        groups[#groups + 1] = { col = #prefix + kept, end_col = #line_text, hl = "Underlined" }
      end
    else
      line_text = full
      if plain_code then
        groups = {
          { col = 0, end_col = #line_text, hl = "String" },
        }
      else
        groups = copy_list(container.prefix_hls)
        groups[#groups + 1] = { col = #prefix, end_col = #line_text, hl = "String" }
      end
    end
    for _, group in ipairs(container.trailing or {}) do
      groups[#groups + 1] = group
    end
    self:add_line(line_text, groups, line_src)
  end

  local end_line = #self.lines - 1
  if lang and lang ~= "" and #content_lines > 0 then
    self.code_blocks[#self.code_blocks + 1] = {
      language = lang,
      start_line = start_line,
      end_line = end_line,
      prefix_len = #code_block_prefix,
      source_lines = content_lines,
    }
  end
end

function Renderer:render_image_header(icon, icon_hl, name, name_hl, container)
  container = container or self:plain_container()
  local icon_w = util.width(icon)
  local available = math.max(1, self.max_width - util.width(container.prefix) - icon_w - 1)
  local segments = wrap.wrap_segments(name, available)
  local cont_prefix = container.prefix .. string.rep(" ", icon_w + 1)
  for idx, seg in ipairs(segments) do
    local groups = copy_list(container.prefix_hls)
    local line
    if idx == 1 then
      line = container.prefix .. icon .. " " .. seg.text
      if icon_hl and icon_hl ~= "" then
        groups[#groups + 1] = {
          col = #container.prefix,
          end_col = #container.prefix + #icon,
          hl = icon_hl,
        }
      end
      local name_start = #container.prefix + #icon + 1
      if name_hl and #seg.text > 0 then
        groups[#groups + 1] = { col = name_start, end_col = #line, hl = name_hl }
      end
    else
      line = cont_prefix .. seg.text
      if name_hl and #seg.text > 0 then
        groups[#groups + 1] = { col = #cont_prefix, end_col = #line, hl = name_hl }
      end
    end
    for _, group in ipairs(container.trailing or {}) do
      groups[#groups + 1] = group
    end
    self:add_line(line, groups)
  end
end

function Renderer:render_image(alt, src)
  local display_name = (alt and alt ~= "") and alt or (src:match("([^/\\]+)$") or src)
  local icon, icon_hl = image.get_icon(src)
  local container = self:plain_container()

  if not self.images_enabled then
    -- Text-only fallback mirrors md-render.nvim when Kitty graphics are absent.
    self:render_image_header(icon, nil, display_name, "Underlined", container)
    return
  end

  local loader = self.image_loader or image.load
  local ok, res, err = pcall(loader, src, {
    base_dir = self.buf_dir,
    max_cols = math.max(1, self.max_width - 2),
    max_rows = self.image_max_rows,
    cell = self.cell,
  })
  if not ok then
    res, err = nil, tostring(res)
  end

  self:render_image_header(icon, icon_hl, display_name, "Comment", container)
  if not res then
    local msg = "Failed to load image (" .. tostring(err or "unknown error") .. ")"
    local line = util.truncate_to_width(self.base_indent .. msg, self.max_width)
    self:add_line(line, {
      { col = #self.base_indent, end_col = #line, hl = "MarkingImageError" },
    })
    return
  end

  local start_line = #self.lines
  local col = math.max(0, math.floor((self.max_width - res.cols) / 2))
  for _ = 1, res.rows do
    self:add_line("", nil)
  end
  self.placements[#self.placements + 1] = {
    kind = "image",
    line = start_line,
    col = col,
    rows = res.rows,
    cols = res.cols,
    png_path = res.png_path,
    img_w = res.img_w,
    img_h = res.img_h,
    title = display_name,
    src = src,
    alt = alt,
  }
end

function Renderer:render_math_block(latex)
  local res
  if self.math_fn then
    local ok, r = pcall(self.math_fn, latex, true, {
      max_cols = math.max(2, self.max_width - 2),
      cell = self.cell,
    })
    if ok then
      res = r
    end
  end
  if res and res.png_path and res.cols and res.rows then
    local start_line = #self.lines
    local col = math.max(0, math.floor((self.max_width - res.cols) / 2))
    for _ = 1, res.rows do
      self:add_line("", nil)
    end
    self.placements[#self.placements + 1] = {
      kind = "math_block",
      line = start_line,
      col = col,
      rows = res.rows,
      cols = res.cols,
      png_path = res.png_path,
      img_w = res.img_w,
      img_h = res.img_h,
      title = latex,
      latex = latex,
      key = res.key,
    }
    return
  end
  -- Fallback: plain highlighted TeX source, as md-render.nvim does.
  local display_lines = vim.split(latex, "\n", { plain = true })
  for _, l in ipairs(display_lines) do
    local text = self.base_indent .. l
    self:add_line(text, {
      { col = 0, end_col = #text, hl = "MarkingMath" },
    })
  end
end

function Renderer:render_table(table_lines, container)
  local parsed = table_mod.parse(table_lines, {})
  if not parsed then
    return false
  end
  container = container or self:plain_container()
  local in_quote = container.prefix ~= self.base_indent
  local table_indent = in_quote and "" or self.base_indent
  local budget = math.max(10, self.max_width - (in_quote and util.width(container.prefix) or 0))
  local res = table_mod.render(parsed, { indent = table_indent, max_width = budget })
  for idx, line in ipairs(res.lines) do
    local line_idx = #self.lines
    local groups, links
    if in_quote then
      local prefix = container.prefix
      local prefix_bytes = #prefix
      groups = copy_list(container.prefix_hls)
      for _, g in ipairs(res.highlights[idx] or {}) do
        groups[#groups + 1] = {
          col = g.col + prefix_bytes,
          end_col = (g.end_col == -1 and -1) or (g.end_col + prefix_bytes),
          hl = g.hl,
          hl_eol = g.hl_eol,
        }
      end
      for _, g in ipairs(container.trailing or {}) do
        groups[#groups + 1] = g
      end
      links = {}
      for _, link in ipairs(res.links[idx] or {}) do
        links[#links + 1] = {
          col_start = link.col_start + prefix_bytes,
          col_end = link.col_end + prefix_bytes,
          url = link.url,
        }
      end
      line = prefix .. line
    else
      groups = res.highlights[idx]
      links = res.links[idx] or {}
    end
    self:add_line(line, groups, self._src)
    for _, link in ipairs(links) do
      self.links[#self.links + 1] = {
        line = line_idx,
        col_start = link.col_start,
        col_end = link.col_end,
        url = link.url,
      }
    end
  end
  return true
end

--- Render blocks nested inside a blockquote or callout.
function Renderer:render_inner_blocks(inner, container)
  local i, n = 1, #inner
  local blocks = 0

  local function add_inner_blank()
    if blocks == 0 then
      return
    end
    local line = (container.prefix:gsub("%s+$", ""))
    local groups = copy_list(container.prefix_hls)
    for _, group in ipairs(container.trailing or {}) do
      groups[#groups + 1] = group
    end
    self:add_line(line, groups)
  end

  while i <= n do
    local line = inner[i]
    if is_blank(line) then
      i = i + 1
    else
      local nested_quote = line:match("^%s*>") ~= nil
      local fence = fence_opening(line)
      local list_item = parse_list_line(line)
      if nested_quote then
        local sub = {}
        while i <= n and inner[i]:match("^%s*>") do
          sub[#sub + 1] = split_quote_marker(inner[i])
          i = i + 1
        end
        add_inner_blank()
        local bar_hl = container.bar_hl or "FloatBorder"
        local new_prefix = container.prefix .. "│ "
        local new_hls = copy_list(container.prefix_hls)
        new_hls[#new_hls + 1] = {
          col = #container.prefix,
          end_col = #new_prefix,
          hl = bar_hl,
        }
        self:render_inner_blocks(sub, {
          prefix = new_prefix,
          prefix_hls = new_hls,
          trailing = container.trailing,
          is_quote = true,
          bar_hl = bar_hl,
        })
        blocks = blocks + 1
      elseif fence then
        local content = {}
        local j = i + 1
        while j <= n and not fence_closes(inner[j], fence) do
          content[#content + 1] = strip_indent(inner[j], #fence.indent)
          j = j + 1
        end
        add_inner_blank()
        self:render_code_block(content, fence.lang, { container = container, fence_indent = fence.indent })
        i = j <= n and (j + 1) or (n + 1)
        blocks = blocks + 1
      elseif is_table_start(inner, i) then
        local table_lines = {}
        local j = i
        while j <= n and not is_blank(inner[j]) and inner[j]:find("|", 1, true) do
          table_lines[#table_lines + 1] = inner[j]
          j = j + 1
        end
        add_inner_blank()
        self:render_table(table_lines, container)
        i = j
        blocks = blocks + 1
      elseif list_item then
        local sub = {}
        while i <= n do
          local l = inner[i]
          if is_blank(l) then
            local k = i
            while k <= n and is_blank(inner[k]) do
              k = k + 1
            end
            if k <= n and (parse_list_line(inner[k]) or select(2, util.leading_spaces(inner[k])) > 0) then
              sub[#sub + 1] = l
              i = i + 1
            else
              break
            end
          elseif parse_list_line(l) or select(2, util.leading_spaces(l)) > 0 then
            sub[#sub + 1] = l
            i = i + 1
          else
            break
          end
        end
        add_inner_blank()
        self:render_list_block(sub, container)
        blocks = blocks + 1
      else
        local raw = {}
        while
          i <= n
          and not is_blank(inner[i])
          and not inner[i]:match("^%s*>")
          and not fence_opening(inner[i])
          and not parse_list_line(inner[i])
        do
          raw[#raw + 1] = inner[i]
          i = i + 1
        end
        if #raw == 0 then
          raw[1] = line
          i = i + 1
        end
        add_inner_blank()
        self:render_paragraph(raw, container)
        blocks = blocks + 1
      end
    end
  end
end

--- Render a list block (top-level or nested inside a quote/callout).
function Renderer:render_list_block(list_lines, container)
  local i, n = 1, #list_lines
  while i <= n do
    local line = list_lines[i]
    if is_blank(line) then
      i = i + 1
    else
      local item = parse_list_line(line)
      if not item then
        local raw = { line }
        i = i + 1
        while i <= n and not is_blank(list_lines[i]) and not parse_list_line(list_lines[i]) do
          raw[#raw + 1] = list_lines[i]
          i = i + 1
        end
        self:render_paragraph(raw, container)
      else
        local indent_s = item.indent
        local marker_text, marker_hl, content
        if item.ordered then
          marker_text = item.marker .. " "
          marker_hl = "Special"
          content = item.rest
        else
          local cb, after = item.rest:match("^%[([xX %-])%]%s?(.*)$")
          if cb then
            local icon, hl
            if cb == " " then
              icon, hl = "󰄱", "Comment"
            elseif cb == "-" then
              icon, hl = "󰡖", "DiagnosticWarn"
            else
              icon, hl = "󰄲", "DiagnosticOk"
            end
            marker_text = pad_icon(icon) .. " "
            marker_hl = hl
            content = after
          else
            local level = math.floor(util.width(indent_s) / 2)
            marker_text = BULLETS[(level % #BULLETS) + 1] .. " "
            marker_hl = "Special"
            content = item.rest
          end
        end

        -- Collect continuation lines belonging to this item.
        local raw_parts = { content }
        local j = i + 1
        while j <= n do
          local l2 = list_lines[j]
          if is_blank(l2) or parse_list_line(l2) then
            break
          elseif select(2, util.leading_spaces(l2)) > #indent_s then
            raw_parts[#raw_parts + 1] = l2
            j = j + 1
          else
            break
          end
        end

        local combined = join_soft_lines(raw_parts)
        local first_prefix = container.prefix .. indent_s .. marker_text
        local cont_prefix = container.prefix .. string.rep(" ", util.width(indent_s .. marker_text))
        local hls_first = copy_list(container.prefix_hls)
        if #first_prefix > #container.prefix then
          hls_first[#hls_first + 1] = {
            col = #container.prefix,
            end_col = #first_prefix,
            hl = marker_hl,
          }
        end
        local wrap_width = math.max(1, self.max_width - util.width(first_prefix))
        local parsed = markdown.render_inline(combined, {
          math = self:math_callback(wrap_width),
          max_math_cols = math.max(2, wrap_width - 1),
        })
        self:emit_wrapped(parsed, {
          prefix_first = first_prefix,
          prefix_cont = cont_prefix,
          hls_first = hls_first,
          hls_cont = container.prefix_hls,
          trailing = container.trailing,
        })
        i = j
      end
    end
  end
end

--- Render a collected blockquote (plain or callout).
function Renderer:render_quote(inner)
  -- Find the callout header on the first line.
  local header_kind, header_fold, header_title
  if #inner > 0 then
    local kind = inner[1]:match("^%[!(%a+)%]")
    if kind then
      local rest = inner[1]:match("^%[!%a+%](.*)$") or ""
      local fold = rest:match("^([+%-])")
      if fold then
        rest = rest:sub(2)
      end
      header_kind = kind
      header_fold = fold
      header_title = trim(rest)
    end
  end

  if header_kind then
    local info = callouts.resolve(header_kind)
    local alert_hl, alert_bg = callouts.hl_names(info.style)
    local prefix = self.base_indent .. "│ "
    local prefix_hls = {
      { col = #self.base_indent, end_col = #prefix, hl = alert_hl },
    }
    local trailing = {
      { col = 0, end_col = -1, hl = alert_bg, hl_eol = true },
    }
    local title = header_title ~= "" and header_title or info.label
    -- Keep the icon spacing intact (the inline parser collapses spaces) by
    -- putting the icon into the header prefix.
    local header_prefix = prefix .. pad_icon(info.icon) .. " "
    local header_cont = prefix .. string.rep(" ", util.width(pad_icon(info.icon) .. " "))
    local header_hls_first = copy_list(prefix_hls)
    header_hls_first[#header_hls_first + 1] = {
      col = #prefix,
      end_col = #header_prefix,
      hl = alert_hl,
    }
    local header = markdown.render_inline(title, {})
    table.insert(header.highlights, 1, { col = 0, end_col = #header.text, hl = alert_hl })

    self:emit_wrapped(header, {
      prefix_first = header_prefix,
      prefix_cont = header_cont,
      hls_first = header_hls_first,
      hls_cont = prefix_hls,
      trailing = trailing,
    })

    local container = {
      prefix = prefix,
      prefix_hls = prefix_hls,
      trailing = trailing,
      is_quote = true,
      bar_hl = alert_hl,
      alert = info.style,
      fold = header_fold,
    }
    local body = {}
    for idx = 2, #inner do
      body[#body + 1] = inner[idx]
    end
    self:render_inner_blocks(body, container)
  else
    local prefix = self.base_indent .. "│ "
    local container = {
      prefix = prefix,
      prefix_hls = {
        { col = #self.base_indent, end_col = #prefix, hl = "FloatBorder" },
      },
      trailing = {},
      is_quote = true,
      bar_hl = "FloatBorder",
    }
    self:render_inner_blocks(inner, container)
  end
end

--- Render a document.
---@param lines string[]
---@param opts? table
---@return table content
function M.render(lines, opts)
  opts = opts or {}
  local b = new_renderer(opts)
  local n = #lines
  local i = 1

  while i <= n do
    local raw = lines[i]
    local line = util.expand_leading_tabs(raw)
    b._src = i

    if is_blank(line) then
      i = i + 1

    -- HTML comments.
    elseif line:match("^%s*<!%-%-") then
      if line:match("%-%->%s*$") then
        i = i + 1
      else
        i = i + 1
        while i <= n and not lines[i]:find("-->", 1, true) do
          i = i + 1
        end
        i = i + 1
      end

    -- Fenced code block.
    elseif fence_opening(line) then
      local fence = fence_opening(line)
      b:ensure_blank("code")
      local content = {}
      local j = i + 1
      while j <= n and not fence_closes(lines[j], fence) do
        content[#content + 1] = strip_indent(util.expand_leading_tabs(lines[j]), #fence.indent)
        j = j + 1
      end
      b:render_code_block(content, fence.lang, {
        container = b:plain_container(),
        fence_indent = fence.indent,
        src_line_start = i + 1,
      })
      b.last_kind = "code"
      i = j <= n and (j + 1) or (n + 1)

    -- Math blocks.
    elseif is_math_block_open(line) then
      local kind = is_math_block_open(line)
      local content = {}
      local j = i + 1
      while j <= n and not is_math_block_close(lines[j], kind) do
        content[#content + 1] = lines[j]
        j = j + 1
      end
      b:ensure_blank("math")
      b:render_math_block(table.concat(content, "\n"))
      b.last_kind = "math"
      i = j <= n and (j + 1) or (n + 1)

    -- Single-line $$...$$ or \[...\].
    elseif line:match("^%s*%$%$.-%$%$%s*$") or line:match("^%s*\\%[.-\\%]%s*$") then
      local latex = line:match("^%s*%$%$(.-)%$%$%s*$") or line:match("^%s*\\%[(.-)\\%]%s*$")
      b:ensure_blank("math")
      b:render_math_block(latex)
      b.last_kind = "math"
      i = i + 1

    -- HTML headings.
    elseif line:match("^%s*<h([1-6])[^>]*>.-</h%1>%s*$") then
      local level, content = line:match("^%s*<h([1-6])[^>]*>(.-)</h%1>%s*$")
      b:render_heading(tonumber(level), content)
      b.last_kind = "heading"
      i = i + 1

    -- ATX headings.
    elseif (function()
      local hashes = line:match("^%s*(#+)%s+")
      return hashes ~= nil and #hashes <= 6
    end)() then
      local hashes, content = line:match("^%s*(#+)%s+(.*)$")
      content = content:gsub("%s+#+%s*$", "")
      b:render_heading(#hashes, content)
      b.last_kind = "heading"
      i = i + 1

    -- Thematic breaks.
    elseif is_thematic_break(line) or line:match("^%s*<hr[^>]*>%s*$") then
      b:ensure_blank("hr")
      local rule = b.base_indent .. string.rep("─", math.max(1, b.max_width - util.width(b.base_indent)))
      b:add_line(rule, {
        { col = 0, end_col = #rule, hl = "FloatBorder" },
      })
      b.last_kind = "hr"
      i = i + 1

    -- Setext headings.
    elseif
      i + 1 <= n
      and (lines[i + 1]:match("^%s*=+%s*$") or lines[i + 1]:match("^%s*%-+%s*$"))
      and not line:match("^[#>%-%*|%d]")
    then
      local level = lines[i + 1]:match("^%s*=+%s*$") and 1 or 2
      b:render_heading(level, trim(line))
      b.last_kind = "heading"
      i = i + 2

    -- Tables.
    elseif is_table_start(lines, i) then
      local table_lines = {}
      local j = i
      while j <= n and not is_blank(lines[j]) and lines[j]:find("|", 1, true) do
        table_lines[#table_lines + 1] = lines[j]
        j = j + 1
      end
      b:ensure_blank("table")
      b:render_table(table_lines)
      b.last_kind = "table"
      i = j

    -- Blockquotes and callouts.
    elseif line:match("^%s*>") then
      local inner = {}
      local j = i
      while j <= n and lines[j]:match("^%s*>") do
        inner[#inner + 1] = split_quote_marker(util.expand_leading_tabs(lines[j]))
        j = j + 1
      end
      b:ensure_blank("quote")
      b:render_quote(inner)
      b.last_kind = "quote"
      i = j

    -- Lists.
    elseif parse_list_line(line) then
      local list_lines = {}
      local j = i
      while j <= n do
        local l = util.expand_leading_tabs(lines[j])
        if is_blank(l) then
          local k = j
          while k <= n and is_blank(lines[k]) do
            k = k + 1
          end
          if k <= n and parse_list_line(util.expand_leading_tabs(lines[k])) then
            for _ = j, k - 1 do
              list_lines[#list_lines + 1] = ""
            end
            j = k
          else
            break
          end
        elseif parse_list_line(l) or (#list_lines > 0 and select(2, util.leading_spaces(l)) > 0) then
          list_lines[#list_lines + 1] = l
          j = j + 1
        else
          break
        end
      end
      b:ensure_blank("list")
      b:render_list_block(list_lines, b:plain_container())
      b.last_kind = "list"
      i = j

    -- Standalone images.
    elseif detect_image_line(line) then
      local alt, src = detect_image_line(line)
      b:ensure_blank("image")
      b:render_image(alt, src)
      b.last_kind = "image"
      i = i + 1

    else
      -- Paragraph: collect until blank line or a block starter.
      local raw_lines = { line }
      local j = i + 1
      while j <= n do
        local l = util.expand_leading_tabs(lines[j])
        if is_blank(l) then
          break
        end
        local is_block = fence_opening(l) ~= nil
          or is_math_block_open(l) ~= nil
          or l:match("^%s*#+%s+") ~= nil
          or is_thematic_break(l)
          or l:match("^%s*>") ~= nil
          or parse_list_line(l) ~= nil
          or detect_image_line(l) ~= nil
          or is_table_start(lines, j)
        if is_block then
          break
        end
        raw_lines[#raw_lines + 1] = l
        j = j + 1
      end
      b:ensure_blank("paragraph")
      b:render_paragraph(raw_lines, b:plain_container(), i)
      b.last_kind = "paragraph"
      i = j
    end
  end

  return {
    lines = b.lines,
    highlights = b.highlights,
    links = b.links,
    code_blocks = b.code_blocks,
    placements = b.placements,
    source_line_map = b.source_line_map,
    heading_anchors = b.heading_anchors,
  }
end

M._join_soft_lines = join_soft_lines
M._detect_image_line = detect_image_line

return M
