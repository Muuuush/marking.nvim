--- Terminal capabilities used by the preview: Kitty graphics support detection
--- (via vim.ui.img) and cell pixel dimensions (via TIOCGWINSZ).
local config = require("marking.config")

local M = {}

local cached_supported
local cached_cell

local IS_WINDOWS = package.config:sub(1, 1) == "\\"
local TIOCGWINSZ = (vim.fn.has("mac") == 1 or vim.fn.has("bsd") == 1) and 0x40087468 or 0x5413

local ffi_declared = false
local function ensure_ffi()
  if ffi_declared or IS_WINDOWS then
    return false
  end
  ffi_declared = true
  local ok, ffi = pcall(require, "ffi")
  if not ok then
    return false
  end
  pcall(ffi.cdef, [[
    typedef struct { unsigned short row; unsigned short col; unsigned short xpixel; unsigned short ypixel; } marking_winsize;
    int ioctl(int, unsigned long, ...);
  ]])
  return true
end

--- Reset cached terminal probes (used by tests and after config changes).
function M.reset()
  cached_supported = nil
  cached_cell = nil
end

--- Query whether the host terminal can display images through vim.ui.img.
--- The probe blocks up to ~250ms once, then is cached.
---@return boolean
function M.supported()
  local cfg = config.get()
  if cfg.force_images then
    return true
  end
  if cached_supported ~= nil then
    return cached_supported
  end
  local img = vim.ui and vim.ui.img
  if not img or type(img.set) ~= "function" then
    cached_supported = false
    return false
  end
  if type(img._supported) == "function" then
    local ok, res = pcall(img._supported, { timeout = 250 })
    cached_supported = ok and res == true
  else
    cached_supported = true
  end
  return cached_supported
end

local function probe_cell_size()
  local cfg = config.get()
  if cfg.cell_width and cfg.cell_height then
    return { cell_w = cfg.cell_width, cell_h = cfg.cell_height }
  end
  if not ensure_ffi() then
    return nil
  end
  local ffi = require("ffi")
  local sz = ffi.new("marking_winsize")
  local rc = ffi.C.ioctl(1, TIOCGWINSZ, sz)
  if rc ~= 0 then
    return nil
  end
  local cols, rows = sz.col, sz.row
  local xpixel, ypixel = sz.xpixel, sz.ypixel
  if cols == 0 or rows == 0 or xpixel == 0 or ypixel == 0 then
    return nil
  end
  return { cell_w = xpixel / cols, cell_h = ypixel / rows }
end

--- Pixel size of one terminal cell.
---@return { cell_w: number, cell_h: number }
function M.cell_size()
  local cfg = config.get()
  if cfg.cell_width and cfg.cell_height then
    return { cell_w = cfg.cell_width, cell_h = cfg.cell_height }
  end
  if cached_cell then
    return cached_cell
  end
  local ok, res = pcall(probe_cell_size)
  cached_cell = (ok and res) or { cell_w = 8, cell_h = 16 }
  return cached_cell
end

return M
