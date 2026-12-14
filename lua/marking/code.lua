--- Treesitter syntax highlighting for fenced code blocks in the preview.
local M = {}

local LANG_ALIASES = {
  sh = "bash",
  shell = "bash",
  shellscript = "bash",
  zsh = "bash",
  js = "javascript",
  jsx = "javascript",
  ts = "typescript",
  py = "python",
  rb = "ruby",
  rs = "rust",
  yml = "yaml",
  md = "markdown",
  ps1 = "powershell",
}

---@param name string
---@return string
function M.resolve_lang(name)
  if type(name) ~= "string" then
    return ""
  end
  local lower = name:lower()
  -- Language names come from Markdown info strings; keep them to the
  -- characters used by real parser names so they cannot traverse runtime paths.
  if not lower:match("^[%w_+%-]+$") then
    return ""
  end
  local ok, registered = pcall(vim.treesitter.language.get_lang, lower)
  if ok and registered and registered ~= lower and tostring(registered):match("^[%w_+%-]+$") then
    return registered
  end
  return LANG_ALIASES[lower] or lower
end

---@param buf integer
---@param ns integer
---@param content table
function M.apply(buf, ns, content)
  for _, block in ipairs(content.code_blocks or {}) do
    local prefix_len = block.prefix_len or 0
    local code_lines = block.source_lines
    if not code_lines then
      code_lines = {}
      for i = block.start_line, block.end_line do
        local line = content.lines[i + 1] or ""
        code_lines[#code_lines + 1] = line:sub(prefix_len + 1)
      end
    end
    local code_text = table.concat(code_lines, "\n")
    local lang = M.resolve_lang(block.language)
    if lang == "" then
      goto continue
    end

    local ok_parser, parser = pcall(vim.treesitter.get_string_parser, code_text, lang)
    if not ok_parser or not parser then
      goto continue
    end
    local ok_parse, trees = pcall(parser.parse, parser)
    if not ok_parse or not trees or #trees == 0 then
      goto continue
    end
    local query = vim.treesitter.query.get(lang, "highlights")
    if not query then
      goto continue
    end

    for id, node in query:iter_captures(trees[1]:root(), code_text) do
      local name = query.captures[id]
      local sr, sc, er, ec = node:range()
      local buf_sr = block.start_line + sr
      local buf_sc = sc + prefix_len
      local buf_er = block.start_line + er
      local buf_ec = ec + prefix_len

      local start_line_text = content.lines[buf_sr + 1]
      if start_line_text and buf_sc > #start_line_text then
        if buf_sr == buf_er then
          goto skip_capture
        end
        buf_sr = buf_sr + 1
        buf_sc = prefix_len
      end
      local end_line_text = content.lines[buf_er + 1]
      if end_line_text and buf_ec > #end_line_text then
        buf_ec = #end_line_text
      end
      pcall(vim.api.nvim_buf_set_extmark, buf, ns, buf_sr, buf_sc, {
        end_row = buf_er,
        end_col = buf_ec,
        hl_group = "@" .. name .. "." .. lang,
        priority = 4200,
      })
      ::skip_capture::
    end
    ::continue::
  end
end

return M
