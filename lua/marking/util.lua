--- Small shared helpers.
local M = {}

---@param s string
---@return integer
function M.width(s)
  return vim.api.nvim_strwidth(s)
end

---@param s string
---@return string?
function M.first_char(s)
  return s:match("[%z\1-\127\194-\253][\128-\191]*")
end

---@param s string
---@return string?
function M.last_char(s)
  local last
  for c in s:gmatch("[%z\1-\127\194-\253][\128-\191]*") do
    last = c
  end
  return last
end

--- Split a string into UTF-8 characters (ASCII control bytes stay single chars).
---@param s string
---@return string[]
function M.chars(s)
  local out = {}
  for c in s:gmatch("[%z\1-\127\194-\253][\128-\191]*") do
    out[#out + 1] = c
  end
  return out
end

--- Truncate text to a display width, appending "…" when needed.
--- The second return value is the byte length of the kept text, excluding "…".
---@param text string
---@param max_width integer
---@return string truncated
---@return integer kept_bytes
function M.truncate_to_width(text, max_width)
  if max_width <= 0 then
    return "…", 0
  end
  if M.width(text) <= max_width then
    return text, #text
  end
  local ellipsis = "…"
  local target = max_width - M.width(ellipsis)
  if target <= 0 then
    return ellipsis, 0
  end
  local width, bytes = 0, 0
  for c in text:gmatch("[%z\1-\127\194-\253][\128-\191]*") do
    local cw = M.width(c)
    if width + cw > target then
      break
    end
    width = width + cw
    bytes = bytes + #c
  end
  return text:sub(1, bytes) .. ellipsis, bytes
end

---@param text string
---@return string
function M.rtrim(text)
  return (text:gsub("%s+$", ""))
end

---@param text string
---@return string
function M.ltrim(text)
  return (text:gsub("^%s+", ""))
end

---@param text string
---@return string
function M.trim(text)
  return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Leading whitespace, with tabs expanded to four spaces.
---@param line string
---@return string spaces
---@return integer count
function M.leading_spaces(line)
  local ws = line:match("^[ \t]*") or ""
  ws = ws:gsub("\t", "    ")
  return ws, #ws
end

--- Expand leading tabs to four spaces (keeps tabs after the indentation).
---@param line string
---@return string
function M.expand_leading_tabs(line)
  local ws = line:match("^[ \t]*") or ""
  if not ws:find("\t", 1, true) then
    return line
  end
  local rest = line:sub(#ws + 1)
  -- A tab advances to the next 4-column stop.
  local col = 0
  local out = {}
  for _, ch in ipairs(M.chars(ws)) do
    if ch == "\t" then
      local n = 4 - (col % 4)
      out[#out + 1] = string.rep(" ", n)
      col = col + n
    else
      out[#out + 1] = ch
      col = col + 1
    end
  end
  return table.concat(out) .. rest
end

---@param path string
---@return string? bytes
function M.read_file(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local data = f:read("*a")
  f:close()
  return data
end

---@param path string
---@param data string
---@return boolean ok
function M.write_file(path, data)
  local f = io.open(path, "wb")
  if not f then
    return false
  end
  local ok = f:write(data)
  f:close()
  return ok ~= nil
end

---@param dir string
function M.ensure_dir(dir)
  if dir and dir ~= "" and vim.fn.isdirectory(dir) == 0 then
    vim.fn.mkdir(dir, "p")
  end
end

---@param s string
---@return string
function M.sha256(s)
  return vim.fn.sha256(s)
end

--- Run a command synchronously and return its result table.
---@param cmd string[]
---@param opts? table vim.system opts with timeout support
---@return vim.SystemCompleted
function M.run(cmd, opts)
  opts = opts or {}
  local wait_timeout = opts.wait_timeout
  local sys_opts = vim.deepcopy(opts)
  sys_opts.wait_timeout = nil
  local ok, obj = pcall(vim.system, cmd, sys_opts)
  if not ok then
    return { code = 127, signal = 0, stdout = "", stderr = tostring(obj) }
  end
  local res_ok, res = pcall(obj.wait, obj, wait_timeout)
  if not res_ok then
    pcall(obj.close, obj)
    return { code = 124, signal = 0, stdout = "", stderr = tostring(res) }
  end
  return res
end

--- Last non-empty lines of command output, for compact error messages.
---@param res vim.SystemCompleted
---@param max_lines? integer
---@return string
function M.command_error(res, max_lines)
  local text = table.concat({ res.stdout or "", res.stderr or "" }, "\n")
  local lines = vim.split(text, "\n", { plain = true, trimempty = true })
  max_lines = max_lines or 3
  if #lines > max_lines then
    lines = vim.list_slice(lines, #lines - max_lines + 1)
  end
  local msg = vim.trim(table.concat(lines, " | "))
  if #msg > 240 then
    msg = msg:sub(1, 237) .. "..."
  end
  if msg == "" then
    msg = "exit code " .. tostring(res.code)
  end
  return msg
end

return M
