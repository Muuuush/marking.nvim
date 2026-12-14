--- Tiny test harness for headless Neovim tests.
local M = {}

local source = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(source, ":p:h:h")
M.root = root

package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path
vim.opt.runtimepath:prepend(root)

function M.suite(name)
  local suite = { name = name, pass = 0, fail = 0, failures = {} }

  local function record(ok, msg)
    if ok then
      suite.pass = suite.pass + 1
    else
      suite.fail = suite.fail + 1
      suite.failures[#suite.failures + 1] = msg
      print("FAIL: " .. tostring(msg))
    end
    return ok
  end

  function suite.ok(cond, msg)
    return record(cond == true, msg)
  end

  function suite.eq(actual, expected, msg)
    local ok = vim.deep_equal(actual, expected)
    if not ok then
      print("  expected: " .. vim.inspect(expected))
      print("  actual:   " .. vim.inspect(actual))
    end
    return record(ok, msg)
  end

  function suite.match_str(actual, pattern, msg)
    local ok = type(actual) == "string" and actual:match(pattern) ~= nil
    if not ok then
      print("  pattern: " .. pattern)
      print("  actual:  " .. tostring(actual))
    end
    return record(ok, msg)
  end

  function suite.contains(list, needle, msg)
    local found = false
    for _, v in ipairs(list or {}) do
      if v == needle then
        found = true
        break
      end
    end
    return record(found, msg)
  end

  function suite.test(desc, fn)
    local ok, err = xpcall(fn, debug.traceback)
    if not ok then
      suite.fail = suite.fail + 1
      print("ERROR: " .. desc .. ": " .. tostring(err))
    end
  end

  function suite.finish()
    print(string.format("%s: %d passed, %d failed", name, suite.pass, suite.fail))
    if suite.fail > 0 then
      os.exit(1)
    end
  end

  return suite
end

--- Find whether `groups` contains a highlight entry matching all fields.
---@param groups table[]
---@param want table e.g. { col = 2, end_col = 6, hl = "Special" }
function M.has_hl(groups, want)
  for _, g in ipairs(groups or {}) do
    local match = true
    for k, v in pairs(want) do
      if g[k] ~= v then
        match = false
        break
      end
    end
    if match then
      return true
    end
  end
  return false
end

--- All highlight groups on a rendered line.
---@param content table
---@param line integer 0-based
function M.line_hls(content, line)
  local out = {}
  for _, entry in ipairs(content.highlights or {}) do
    if entry.line == line then
      for _, g in ipairs(entry.groups) do
        out[#out + 1] = g
      end
    end
  end
  return out
end

function M.find_line(content, needle)
  for i, line in ipairs(content.lines) do
    if line:find(needle, 1, true) then
      return i - 1, line
    end
  end
  return nil, nil
end

--- Remove a directory recursively.
function M.temp_dir(prefix)
  local dir = vim.fn.tempname() .. "_" .. (prefix or "marking_test")
  vim.fn.mkdir(dir, "p")
  return dir
end

return M
