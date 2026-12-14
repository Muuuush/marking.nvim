--- Inline Markdown renderer.
---
--- Produces plain text plus byte-range highlights, link metadata and inline
--- formula placeholders. Style decisions (highlight groups, stripped markers,
--- CJK marker spacing, bare URL truncation) mirror md-render.nvim.
local wrap = require("marking.wrap")
local util = require("marking.util")

local M = {}

local MAX_URL_DISPLAY_WIDTH = 50
local ESCAPABLE_CHARS = [[!"#$%&'()*+,-./:;<=>?@[\]^_`{|}~]]

local HTML_ENTITIES = {
  amp = "&",
  lt = "<",
  gt = ">",
  quot = '"',
  apos = "'",
  nbsp = "\194\160",
  ndash = "–",
  mdash = "—",
  lsquo = "‘",
  rsquo = "’",
  ldquo = "“",
  rdquo = "”",
  bull = "•",
  hellip = "…",
  copy = "©",
  reg = "®",
  trade = "™",
  laquo = "«",
  raquo = "»",
  middot = "·",
  times = "×",
  divide = "÷",
  plusmn = "±",
  micro = "µ",
  para = "¶",
  sect = "§",
  deg = "°",
  frac14 = "¼",
  frac12 = "½",
  frac34 = "¾",
  larr = "←",
  rarr = "→",
  uarr = "↑",
  darr = "↓",
  harr = "↔",
  hearts = "♥",
  diams = "♦",
  clubs = "♣",
  spades = "♠",
  check = "✓",
  star = "☆",
}

local TAG_STYLES = {
  b = "Bold",
  strong = "Bold",
  i = "Italic",
  em = "Italic",
  s = "DiagnosticDeprecated",
  del = "DiagnosticDeprecated",
  strike = "DiagnosticDeprecated",
  u = "Underlined",
  code = "MarkingInlineCode",
  kbd = "MarkingInlineCode",
  mark = "MarkingHighlight",
}

local function is_ascii_word(c)
  return c ~= nil and #c == 1 and c:match("[%w_]") ~= nil
end

local function is_space_char(c)
  return c ~= nil and c:match("^%s$") ~= nil
end

--- Find the matching "]" for a "[" at `open_pos` (1-based).
local function find_closing_bracket(text, open_pos)
  local depth = 0
  local i = open_pos
  local n = #text
  while i <= n do
    local ch = text:sub(i, i)
    if ch == "\\" then
      i = i + 2
    elseif ch == "[" then
      depth = depth + 1
      i = i + 1
    elseif ch == "]" then
      depth = depth - 1
      if depth == 0 then
        return i
      end
      i = i + 1
    else
      i = i + 1
    end
  end
  return nil
end

--- Find the matching ")" for a "(" at `open_pos` (1-based).
local function find_closing_paren(text, open_pos)
  local depth = 0
  local i = open_pos
  local n = #text
  while i <= n do
    local ch = text:sub(i, i)
    if ch == "\\" then
      i = i + 2
    elseif ch == "(" then
      depth = depth + 1
      i = i + 1
    elseif ch == ")" then
      depth = depth - 1
      if depth == 0 then
        return i
      end
      i = i + 1
    else
      i = i + 1
    end
  end
  return nil
end

--- Extract a link/image destination from the text inside "(...)".
---@param raw string
---@return string
local function parse_destination(raw)
  local s = vim.trim(raw)
  if s:sub(1, 1) == "<" then
    local close = s:find(">", 2, true)
    if close then
      return s:sub(2, close - 1)
    end
  end
  -- Drop an optional title after whitespace: url "title" / url 'title' / url (title)
  local dest = s:match('^(%S+)%s+["\'].*["\']%s*$')
    or s:match("^(%S+)%s+%b()%s*$")
    or s
  return vim.trim(dest)
end

local function basename(path)
  local clean = (path or ""):gsub("[?#].*$", "")
  return clean:match("([^/\\]+)$") or clean
end

local function trim_url_trailing(url)
  local changed = true
  while changed and #url > 0 do
    changed = false
    local last = url:sub(-1)
    if last:match("[%.,;:!?]") then
      url = url:sub(1, -2)
      changed = true
    elseif last == ")" then
      local opens = select(2, url:gsub("%(", ""))
      local closes = select(2, url:gsub("%)", ""))
      if closes > opens then
        url = url:sub(1, -2)
        changed = true
      end
    elseif last == "]" then
      local opens = select(2, url:gsub("%[", ""))
      local closes = select(2, url:gsub("%]", ""))
      if closes > opens then
        url = url:sub(1, -2)
        changed = true
      end
    elseif last == "*" or last == "_" or last == "~" then
      url = url:sub(1, -2)
      changed = true
    end
  end
  return url
end

local function decode_entity(text, pos)
  local s = text:sub(pos)
  local hex = s:match("^&#[xX]([0-9a-fA-F]+);")
  if hex then
    local cp = tonumber(hex, 16)
    if cp and cp > 0 and cp <= 0x10FFFF then
      local ok, ch = pcall(vim.fn.nr2char, cp)
      if ok and ch then
        return ch, pos + #hex + 4
      end
    end
    return nil
  end
  local dec = s:match("^&#(%d+);")
  if dec then
    local cp = tonumber(dec)
    if cp and cp > 0 and cp <= 0x10FFFF then
      local ok, ch = pcall(vim.fn.nr2char, cp)
      if ok and ch then
        return ch, pos + #dec + 3
      end
    end
    return nil
  end
  local name = s:match("^&([%a][%w]+);")
  if name and HTML_ENTITIES[name] then
    return HTML_ENTITIES[name], pos + #name + 2
  end
  return nil
end

--- Drop spaces that existed only to separate CJK text from inline markers,
--- e.g. "这是 **加粗** 文字" -> "这是加粗文字".
local function drop_marker_spaces(result)
  local text = result.text
  if not text:find(" ", 1, true) then
    return result
  end
  local span_starts, span_ends = {}, {}
  for _, hl in ipairs(result.highlights) do
    span_starts[hl.col] = true
    span_ends[hl.end_col] = true
  end
  for _, link in ipairs(result.links) do
    span_starts[link.col_start] = true
    span_ends[link.col_end] = true
  end
  for _, f in ipairs(result.formulas) do
    span_starts[f.byte_start] = true
    span_ends[f.byte_end] = true
  end

  -- Look past inline formula placeholders ("\1" runs) so a space between CJK
  -- text and a formula is closed up just like one next to a styled span.
  local function char_before_visible(p)
    while p >= 1 do
      local ch = text:sub(p, p)
      if ch == "\1" or ch == " " then
        p = p - 1
      else
        break
      end
    end
    return wrap.char_ending_at(text, p)
  end
  local function char_after_visible(p)
    local n = #text
    while p <= n do
      local ch = text:sub(p, p)
      if ch == "\1" or ch == " " then
        p = p + 1
      else
        break
      end
    end
    return wrap.first_char_at(text, p)
  end

  local removals = {}
  local pos = text:find(" ", 1, true)
  while pos do
    local ends_before = span_ends[pos - 1] or false
    local starts_after = span_starts[pos] or false
    if ends_before ~= starts_after then
      local before = char_before_visible(pos - 1)
      local after = char_after_visible(pos + 1)
      if wrap.is_east_asian_wide(before) and wrap.is_east_asian_wide(after) then
        removals[#removals + 1] = { start = pos - 1, count = 1 }
      end
    end
    pos = text:find(" ", pos + 1, true)
  end
  if #removals == 0 then
    return result
  end

  local function adjust(p)
    local shift = 0
    for _, r in ipairs(removals) do
      if p >= r.start + r.count then
        shift = shift + r.count
      elseif p > r.start then
        shift = shift + (p - r.start)
      end
    end
    return p - shift
  end

  local parts, prev = {}, 1
  for _, r in ipairs(removals) do
    parts[#parts + 1] = text:sub(prev, r.start)
    prev = r.start + r.count + 1
  end
  parts[#parts + 1] = text:sub(prev)
  result.text = table.concat(parts)
  for _, hl in ipairs(result.highlights) do
    hl.col = adjust(hl.col)
    hl.end_col = adjust(hl.end_col)
  end
  for _, link in ipairs(result.links) do
    link.col_start = adjust(link.col_start)
    link.col_end = adjust(link.col_end)
  end
  for _, f in ipairs(result.formulas) do
    f.byte_start = adjust(f.byte_start)
    f.byte_end = adjust(f.byte_end)
  end
  return result
end

--- Render inline Markdown.
---@param text string
---@param opts? { math?: fun(latex: string, display: boolean, info: table): table?, max_math_cols?: integer }
---@return { text: string, highlights: table[], links: table[], formulas: table[] }
function M.render_inline(text, opts)
  opts = opts or {}
  local out = {}
  local out_len = 0
  local highlights = {}
  local links = {}
  local formulas = {}
  local math_handler = opts.math

  local out_last_is_space = false
  local function append(s)
    out[#out + 1] = s
    out_len = out_len + #s
    out_last_is_space = s ~= "" and s:sub(-1) == " "
  end

  local function add_hl(start_col, end_col, hl)
    if end_col > start_col then
      highlights[#highlights + 1] = { col = start_col, end_col = end_col, hl = hl }
    end
  end

  local function add_link(start_col, end_col, url)
    if end_col > start_col and url and url ~= "" then
      links[#links + 1] = { col_start = start_col, col_end = end_col, url = url }
    end
  end

  local function handle_math(latex, display)
    local res
    if math_handler then
      res = math_handler(latex, display, { max_cols = opts.max_math_cols })
    end
    if res and res.cols and res.cols > 0 then
      local start_col = out_len
      append(string.rep("\1", res.cols))
      formulas[#formulas + 1] = {
        byte_start = start_col,
        byte_end = out_len,
        cols = res.cols,
        rows = res.rows or 1,
        png_path = res.png_path,
        img_w = res.img_w,
        img_h = res.img_h,
        latex = latex,
        display = display,
        key = res.key,
      }
      return true
    end
    -- Text fallback, matching md-render.nvim's math highlight.
    local start_col = out_len
    append(latex)
    add_hl(start_col, out_len, "MarkingMath")
    return false
  end

  local function inline_image_alt(alt, src)
    local display = alt
    if not display or display == "" then
      display = basename(src)
    end
    -- Strip simple emphasis markers from alt text.
    display = display:gsub("%*%*", ""):gsub("~~", ""):gsub("==", ""):gsub("`", "")
    local start_col = out_len
    append(display)
    add_hl(start_col, out_len, "Underlined")
    add_link(start_col, out_len, src)
  end

  local function find_closing_marker(s, from, marker, allow_intraword)
    local pos = from
    while true do
      local cs, ce = s:find(marker, pos, true)
      if not cs then
        return nil
      end
      local ok = true
      if cs > 1 and s:sub(cs - 1, cs - 1) == "\\" then
        ok = false
      end
      local prev = wrap.char_ending_at(s, cs - 1)
      local nextc = wrap.first_char_at(s, ce + 1)
      if ok and (prev == nil or is_space_char(prev)) then
        ok = false
      end
      local first = marker:sub(1, 1)
      if ok and not allow_intraword then
        if is_ascii_word(nextc) then
          ok = false
        end
      end
      if ok and (first == "*" or first == "_") and #marker == 1 then
        if prev == first or nextc == first then
          ok = false
        end
      end
      if ok then
        return cs, ce
      end
      pos = cs + #marker
    end
  end

  local parse_segment

  --- Try emphasis markers starting at `i`.
  ---@return integer? next_i
  local function try_emphasis(s, i, depth)
    local c = s:sub(i, i)
    if c ~= "*" and c ~= "_" and c ~= "~" and c ~= "=" then
      return nil
    end
    local prev = i > 1 and wrap.char_ending_at(s, i - 1) or nil
    local allow_intraword = c ~= "_"
    if not allow_intraword and is_ascii_word(prev) then
      return nil
    end

    local function attempt(marker, hl_groups)
      local first_content = wrap.first_char_at(s, i + #marker)
      if first_content == nil or is_space_char(first_content) then
        return nil
      end
      if #marker == 2 and first_content == marker:sub(1, 1) then
        return nil
      end
      local cs, ce = find_closing_marker(s, i + #marker, marker, allow_intraword)
      if not cs then
        return nil
      end
      local inner = s:sub(i + #marker, cs - 1)
      if inner == "" then
        return nil
      end
      local start_col = out_len
      parse_segment(inner, depth + 1)
      for _, hl in ipairs(hl_groups) do
        add_hl(start_col, out_len, hl)
      end
      return ce + 1
    end

    -- Triple markers: ***text*** / ___text___.
    if (c == "*" or c == "_") and s:sub(i + 2, i + 2) == c then
      local marker = c .. c .. c
      local next_ok = true
      if not allow_intraword and is_ascii_word(prev) then
        next_ok = false
      end
      if next_ok then
        local r = attempt(marker, { "Bold", "Italic" })
        if r then
          return r
        end
      end
    end

    if c == "~" or c == "=" then
      local marker = c .. c
      local hl = c == "~" and "DiagnosticDeprecated" or "MarkingHighlight"
      local r = attempt(marker, { hl })
      return r
    end

    -- Double markers.
    if s:sub(i + 1, i + 1) == c then
      local marker = c .. c
      local r = attempt(marker, { "Bold" })
      if r then
        return r
      end
      return nil
    end

    -- Single marker.
    local r = attempt(c, { "Italic" })
    return r
  end

  --- Parse all inline constructs in `s` into the shared output state.
  parse_segment = function(s, depth)
    depth = depth or 0
    if depth > 24 then
      append(s)
      return
    end
    local i, n = 1, #s
    local style_stack = {}
    local link_stack = {}

    while i <= n do
      local c = s:sub(i, i)
      local b = s:byte(i)

      -- Normal spaces: collapse runs of spaces to one.
      if c == " " then
        local j = i + 1
        while j <= n and s:byte(j) == 32 do
          j = j + 1
        end
        if not out_last_is_space and out_len > 0 then
          append(" ")
        end
        i = j

      -- Control markers (hard break "\2" is inserted by the block joiner).
      elseif b == 2 then
        append("\2")
        i = i + 1

      -- Backslash escapes / \( \) \[ \] math.
      elseif c == "\\" then
        local nextc = s:sub(i + 1, i + 1)
        if nextc == "(" then
          local close = s:find("\\)", i + 2)
          if close then
            handle_math(s:sub(i + 2, close - 1), false)
            i = close + 2
          else
            append("\\")
            i = i + 1
          end
        elseif nextc == "[" then
          local close = s:find("\\]", i + 2)
          if close then
            handle_math(s:sub(i + 2, close - 1), true)
            i = close + 2
          else
            append("\\")
            i = i + 1
          end
        elseif nextc ~= "" and ESCAPABLE_CHARS:find(nextc, 1, true) then
          append(nextc)
          i = i + 2
        else
          append("\\")
          i = i + 1
        end

      -- Code spans.
      elseif c == "`" then
        local run = 0
        while s:byte(i + run) == 96 do
          run = run + 1
        end
        local marker = string.rep("`", run)
        local search = i + run
        local close_s, close_e
        while true do
          local cs, ce = s:find(marker, search, true)
          if not cs then
            break
          end
          local before_ok = s:byte(cs - 1) ~= 96
          local after_ok = s:byte(ce + 1) ~= 96
          if before_ok and after_ok then
            close_s, close_e = cs, ce
            break
          end
          search = cs + 1
        end
        if close_s then
          local content = s:sub(i + run, close_s - 1)
          content = content:gsub("\n", " "):gsub("\r", "")
          if #content >= 2 and content:sub(1, 1) == " " and content:sub(-1) == " " and content:match("%S") then
            content = content:sub(2, -2)
          end
          local start_col = out_len
          append(content)
          add_hl(start_col, out_len, "MarkingInlineCode")
          i = close_e + 1
        else
          append(marker)
          i = i + run
        end

      -- Math: $$...$$, $...$, or escaped-paren handled above.
      elseif c == "$" then
        if s:sub(i + 1, i + 1) == "$" then
          local close = s:find("$$", i + 2, true)
          if close then
            local content = s:sub(i + 2, close - 1)
            if content:match("%S") then
              handle_math(content, true)
              i = close + 2
            else
              append("$$")
              i = i + 2
            end
          else
            append("$")
            i = i + 1
          end
        else
          local j = i + 1
          local close
          while j <= n do
            local ch = s:sub(j, j)
            if ch == "\\" then
              j = j + 2
            elseif ch == "$" then
              close = j
              break
            else
              j = j + 1
            end
          end
          if close then
            local content = s:sub(i + 1, close - 1)
            local first = wrap.first_char_at(content, 1)
            local last = wrap.last_char(content)
            if #content > 0 and not is_space_char(first) and not is_space_char(last) and not content:find("\n", 1, true) then
              handle_math(content, false)
              i = close + 1
            else
              append("$")
              i = i + 1
            end
          else
            append("$")
            i = i + 1
          end
        end

      -- Images or links.
      elseif c == "!" and s:sub(i + 1, i + 1) == "[" and s:sub(i + 2, i + 2) ~= "[" then
        local close = find_closing_bracket(s, i + 1)
        if close and s:sub(close + 1, close + 1) == "(" then
          local close_p = find_closing_paren(s, close + 1)
          if close_p then
            local alt = s:sub(i + 2, close - 1)
            local src = parse_destination(s:sub(close + 2, close_p - 1))
            inline_image_alt(alt, src)
            i = close_p + 1
          else
            append("!")
            i = i + 1
          end
        else
          append("!")
          i = i + 1
        end

      elseif c == "[" and s:sub(i + 1, i + 1) == "[" then
        local close = s:find("]]", i + 2, true)
        if close then
          local inner = s:sub(i + 2, close - 1)
          local target, display = inner, inner
          local pipe = inner:find("|", 1, true)
          if pipe then
            target = inner:sub(1, pipe - 1)
            display = inner:sub(pipe + 1)
          else
            local page, heading = inner:match("^(.+)#(.+)$")
            if inner:sub(1, 1) == "#" then
              display = inner:sub(2)
            elseif page and heading then
              display = page .. " > " .. heading
            end
          end
          local url, hl
          if target:sub(1, 1) == "#" then
            url = "#" .. M.heading_slug(target:sub(2))
            hl = "MarkingLinkAnchor"
          else
            url = "obsidian://advanced-uri?filepath=" .. target
            hl = "MarkingLinkObsidian"
          end
          local start_col = out_len
          append(display)
          add_hl(start_col, out_len, hl)
          add_link(start_col, out_len, url)
          i = close + 2
        else
          append("[")
          i = i + 1
        end

      elseif c == "[" then
        local close = find_closing_bracket(s, i)
        if close and s:sub(close + 1, close + 1) == "(" then
          local close_p = find_closing_paren(s, close + 1)
          if close_p then
            local link_text = s:sub(i + 1, close - 1)
            local dest = parse_destination(s:sub(close + 2, close_p - 1))
            local start_col = out_len
            parse_segment(link_text, depth + 1)
            add_hl(start_col, out_len, "Underlined")
            add_link(start_col, out_len, dest)
            i = close_p + 1
          else
            append("[")
            i = i + 1
          end
        else
          append("[")
          i = i + 1
        end

      -- HTML tags, comments, autolinks.
      elseif c == "<" then
        local comment_end = s:match("^<!%-%-.-%-*%-*%-%->()", i)
        if comment_end then
          i = comment_end
        elseif s:sub(i, i + 3) == "<!--" then
          local ce = s:find("-->", i + 4, true)
          i = ce and (ce + 3) or (n + 1)
        else
          local auto = s:match("^<([%a][%w+.-]*:[^%s<>]+)>", i)
          local email = auto == nil and s:match("^<([%w.%%+_%-]+@[%w.%-]+%.[%a]+)>", i) or nil
          if auto or email then
            local target = auto or ("mailto:" .. email)
            local display = email or (auto:gsub("^mailto:", ""))
            local start_col = out_len
            append(display)
            add_hl(start_col, out_len, "Underlined")
            add_link(start_col, out_len, target)
            i = s:find(">", i + 1, true) + 1
          else
            local closing, name, attrs = s:match("^<(/?)([%a][%w-]*)([^>]*)>", i)
            if name then
              local next_i = i + 2 + #closing + #name + #attrs
              local lname = name:lower()
              local self_closing = attrs:match("/%s*$") ~= nil
              if lname == "br" then
                append("\2")
              elseif lname == "img" then
                local src = attrs:match('src%s*=%s*"([^"]*)"') or attrs:match("src%s*=%s*'([^']*)'") or ""
                local alt = attrs:match('alt%s*=%s*"([^"]*)"') or attrs:match("alt%s*=%s*'([^']*)'") or ""
                if src ~= "" then
                  inline_image_alt(alt, src)
                end
              elseif lname == "a" then
                if closing == "/" then
                  local st = table.remove(link_stack)
                  if st then
                    add_hl(st.start, out_len, "Underlined")
                    add_link(st.start, out_len, st.url)
                  end
                elseif not self_closing then
                  local href = attrs:match('href%s*=%s*"([^"]*)"') or attrs:match("href%s*=%s*'([^']*)'")
                  link_stack[#link_stack + 1] = { start = out_len, url = href }
                end
              elseif TAG_STYLES[lname] then
                if closing == "/" then
                  for idx = #style_stack, 1, -1 do
                    if style_stack[idx].name == lname then
                      local st = table.remove(style_stack, idx)
                      add_hl(st.start, out_len, st.hl)
                      break
                    end
                  end
                elseif not self_closing then
                  style_stack[#style_stack + 1] = { name = lname, start = out_len, hl = TAG_STYLES[lname] }
                end
              end
              i = next_i
            else
              append("<")
              i = i + 1
            end
          end
        end

      elseif c == "&" then
        local entity, next_i = decode_entity(s, i)
        if entity then
          append(entity)
          i = next_i
        else
          append("&")
          i = i + 1
        end

      -- Bare URLs.
      elseif c == "h" and (s:sub(i, i + 6) == "http://" or s:sub(i, i + 7) == "https://") then
        local prev = i > 1 and wrap.char_ending_at(s, i - 1) or nil
        if is_ascii_word(prev) or prev == "/" then
          append(c)
          i = i + 1
        else
          local url = trim_url_trailing(s:match("^https?://[^%s<>\"']+", i) or "")
          if url ~= "" then
            local display = util.truncate_to_width(url, MAX_URL_DISPLAY_WIDTH)
            local start_col = out_len
            append(display)
            add_hl(start_col, out_len, "Underlined")
            add_link(start_col, out_len, url)
            i = i + #url
          else
            append(c)
            i = i + 1
          end
        end

      -- Obsidian %% comments.
      elseif c == "%" and s:sub(i + 1, i + 1) == "%" then
        local close = s:find("%%", i + 2, true)
        if close then
          i = close + 2
        else
          append("%")
          i = i + 1
        end

      else
        -- Emphasis markers.
        local next_i = try_emphasis(s, i, depth)
        if next_i then
          i = next_i
        else
          local ch = wrap.first_char_at(s, i)
          if not ch then
            break
          end
          -- Avoid emitting an opening marker char alone when an emphasis
          -- attempt failed; it is literal text.
          append(ch)
          i = i + #ch
        end
      end
    end
  end

  parse_segment(text:gsub("\r", ""), 0)

  local result = {
    text = table.concat(out),
    highlights = highlights,
    links = links,
    formulas = formulas,
  }
  return drop_marker_spaces(result)
end

--- Turn heading text into a GitHub-compatible slug.
---@param text string
---@return string
function M.heading_slug(text)
  local s = text
  s = s:gsub("%*%*(.-)%*%*", "%1")
  s = s:gsub("%*(.-)%*", "%1")
  s = s:gsub("~~(.-)~~", "%1")
  s = s:gsub("==(.-)==", "%1")
  s = s:gsub("`(.-)`", "%1")
  s = s:gsub("%[(.-)%]%(.-%)", "%1")
  s = s:gsub("%[%[(.-)%]%]", function(inner)
    local pipe = inner:find("|", 1, true)
    return pipe and inner:sub(pipe + 1) or inner
  end)
  s = s:lower()
  s = s:gsub("[%p]", "")
  s = s:gsub("%s+", "-")
  s = s:gsub("%-+", "-")
  s = s:gsub("^%-+", ""):gsub("%-+$", "")
  return s
end

M._parse_destination = parse_destination

return M
