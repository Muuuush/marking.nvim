--- Configuration for marking.nvim.
local M = {}

local defaults = {
  -- Maximum display width of rendered content, in cells.
  max_width = 80,
  -- Base indentation of rendered blocks.
  indent = "  ",
  -- zindex passed to vim.ui.img.set (images must stack above text).
  zindex = 50,
  -- Block images are scaled to fit within max_width and this many rows.
  max_image_rows = 25,
  -- Terminal cell pixel size. nil = probe with TIOCGWINSZ, fall back to 8x16.
  cell_width = nil,
  cell_height = nil,
  -- Skip the terminal support probe. Useful for tests and for terminals whose
  -- Kitty graphics support is proxied (for example through tmux passthrough).
  force_images = false,
  -- Remote image download (requires curl).
  image_download = true,
  image_timeout = 10,
  -- Cache directory for converted/downloaded images (nil = stdpath("cache")).
  image_cache_dir = nil,
  formula = {
    enabled = true,
    -- Scale factor applied to the layout font size derived from the cell height.
    font_scale = 1.0,
    -- PNGs are rendered at this multiple of the layout pixel size for crisp
    -- downscaling; the cell footprint is based on the layout size.
    supersample = 2,
    -- Timeout for one node formula render (ms).
    timeout = 10000,
    -- Timeout for installing the isolated KaTeX runtime with npm (ms).
    install_timeout = 120000,
    -- nil = use the NormalFloat foreground colour of the current colorscheme.
    -- Accepts "#rrggbb", "#rgb", CSS colour names, or integer 0xRRGGBB.
    color = nil,
    cache_dir = nil,
    katex = {
      -- Isolated npm runtime directory (package.json + node_modules).
      -- nil = stdpath("data")/marking/katex
      dir = nil,
      -- Install the pinned packages automatically on first use.
      auto_install = true,
      -- Executables; override with absolute paths if npm/node are not on PATH.
      npm = "npm",
      node = "node",
    },
  },
}

local current = vim.deepcopy(defaults)

local function is_list(t)
  if type(t) ~= "table" then
    return false
  end
  local n = 0
  for k in pairs(t) do
    if type(k) ~= "number" then
      return false
    end
    n = n + 1
  end
  return n == #t
end

local function merge(base, overrides)
  for k, v in pairs(overrides) do
    if type(v) == "table" and type(base[k]) == "table" and not is_list(v) then
      merge(base[k], v)
    else
      base[k] = vim.deepcopy(v)
    end
  end
  return base
end

---@param opts? table
---@return table
function M.setup(opts)
  current = vim.deepcopy(defaults)
  if opts then
    merge(current, opts)
  end
  return current
end

---@return table
function M.get()
  return current
end

---@return table
function M.defaults()
  return vim.deepcopy(defaults)
end

function M.reset()
  current = vim.deepcopy(defaults)
  return current
end

return M
