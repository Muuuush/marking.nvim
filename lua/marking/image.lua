--- Image loading, conversion and sizing for vim.ui.img.
---
--- vim.ui.img.set accepts PNG bytes only. Local images in other formats are
--- converted with ImageMagick (or rsvg-convert for SVG); remote images are
--- downloaded with curl. Converted/downloaded files live in the cache dir.
local config = require("marking.config")
local png = require("marking.png")
local terminal = require("marking.terminal")
local util = require("marking.util")

local M = {}

local DEFAULT_ICON = "󰋩"

local function cache_root()
  local dir = config.get().image_cache_dir or (vim.fn.stdpath("cache") .. "/marking/images")
  util.ensure_dir(dir)
  return dir
end

local function is_executable(name)
  return vim.fn.executable(name) == 1
end

function M.pad_icon(icon)
  if util.width(icon) == 1 then
    return icon .. " "
  end
  return icon
end

--- Icon and optional highlight for an image source, using devicons/mini.icons
--- when installed and a generic image glyph otherwise.
---@param src string
---@return string icon
---@return string? hl
function M.get_icon(src)
  local clean = src:gsub("[?#].*$", "")
  local base = clean:match("([^/\\]+)$") or clean
  if base ~= "" then
    local ok, devicons = pcall(require, "nvim-web-devicons")
    if ok then
      local ok2, icon, hl = pcall(devicons.get_icon, base, nil, { default = false })
      if ok2 and icon and icon ~= "" then
        return M.pad_icon(icon), hl
      end
    end
    local ok3, mini = pcall(require, "mini.icons")
    if ok3 then
      local ok4, icon, hl = pcall(mini.get, "file", base)
      if ok4 and icon and icon ~= "" then
        return M.pad_icon(icon), hl
      end
    end
  end
  return M.pad_icon(DEFAULT_ICON), nil
end

---@param src string
---@return boolean
function M.is_url(src)
  return type(src) == "string" and src:match("^https?://") ~= nil
end

---@param src string
---@return string
local function get_extension(src)
  local clean = (src or ""):gsub("[?#].*$", "")
  local ext = clean:match("%.([%w]+)$")
  return ext and ext:lower() or ""
end

local VIDEO_EXTS = { mp4 = true, webm = true, mov = true, avi = true, mkv = true, m4v = true }

local function url_decode(s)
  return (s:gsub("%%(%x%x)", function(h)
    return string.char(tonumber(h, 16))
  end))
end

--- Resolve a local image path relative to `base_dir`.
---@param src string
---@param base_dir? string
---@return string
function M.resolve_local(src, base_dir)
  src = url_decode(src)
  if src:sub(1, 7) == "file://" then
    src = src:sub(8)
  elseif src:sub(1, 6) == "file:/" then
    src = src:sub(6)
  end
  if src:sub(1, 1) == "~" then
    src = vim.fn.expand(src)
  elseif src:sub(1, 1) ~= "/" then
    src = (base_dir or vim.fn.getcwd()) .. "/" .. src
  end
  return vim.fs.normalize(src)
end

--- Download a remote image into the cache using curl.
---@param url string
---@return string? path
---@return string? err
function M.download(url)
  local cfg = config.get()
  if not cfg.image_download then
    return nil, "remote image download is disabled"
  end
  if not is_executable("curl") then
    return nil, "curl is required to download remote images"
  end
  local ext = get_extension(url)
  if ext == "" or #ext > 8 then
    ext = "img"
  end
  local downloads = cache_root() .. "/downloads"
  util.ensure_dir(downloads)
  local dest = downloads .. "/" .. util.sha256(url) .. "." .. ext
  local existing = util.read_file(dest)
  if existing and #existing > 0 then
    return dest
  end
  local tmp = dest .. "." .. tostring(vim.fn.getpid()) .. ".tmp"
  local timeout = tonumber(cfg.image_timeout) or 10
  local res = util.run({
    "curl",
    "-fsSL",
    "--proto",
    "=http,https",
    "--proto-redir",
    "=http,https",
    "--connect-timeout",
    "5",
    "--max-time",
    tostring(timeout),
    "-o",
    tmp,
    url,
  }, {
    text = true,
    timeout = (timeout + 5) * 1000,
    wait_timeout = (timeout + 8) * 1000,
  })
  if res.code ~= 0 then
    os.remove(tmp)
    return nil, "download failed: " .. util.command_error(res)
  end
  local bytes = util.read_file(tmp)
  if not bytes or #bytes == 0 then
    os.remove(tmp)
    return nil, "download failed: empty response"
  end
  local ok = os.rename(tmp, dest)
  if not ok then
    util.write_file(dest, bytes)
    os.remove(tmp)
  end
  return dest
end

--- Convert a local image to PNG (or return the original path if it already
--- is a PNG). Results are cached by path, mtime and size.
---@param path string
---@return string? png_path
---@return string? err
function M.ensure_png(path)
  local src_bytes = png.read(path)
  if not src_bytes then
    return nil, "cannot read image: " .. path
  end
  if png.is_png(src_bytes) then
    return path
  end
  local ext = get_extension(path)
  if VIDEO_EXTS[ext] then
    return nil, "video is not supported"
  end

  local stat = vim.uv.fs_stat(path)
  local stamp = stat and string.format("%d:%d:%d", stat.mtime.sec, stat.mtime.nsec, stat.size) or tostring(#src_bytes)
  local tools
  local svg_tool = ext == "svg" and is_executable("rsvg-convert")
  if svg_tool then
    tools = "rsvg-convert"
  elseif is_executable("magick") then
    tools = "magick"
  elseif is_executable("convert") then
    tools = "convert"
  else
    return nil, "no image converter found (install ImageMagick or rsvg-convert)"
  end
  local converted_dir = cache_root() .. "/converted"
  util.ensure_dir(converted_dir)
  local cache_path = converted_dir .. "/" .. util.sha256(path .. "\0" .. stamp .. "\0" .. tools) .. ".png"
  local existing = util.read_file(cache_path)
  if existing and png.is_png(existing) then
    return cache_path
  end

  local tmp = cache_path .. "." .. tostring(vim.fn.getpid()) .. ".tmp.png"
  local cmd
  if tools == "rsvg-convert" then
    cmd = { tools, "-o", tmp, path }
  else
    cmd = { tools, path .. "[0]", "-strip", "-define", "png:color-type=6", "PNG32:" .. tmp }
  end
  local timeout = (tonumber(config.get().image_timeout) or 10) * 1000
  local res = util.run(cmd, { text = true, timeout = timeout, wait_timeout = timeout + 2000 })
  local out_bytes = util.read_file(tmp)
  if res.code ~= 0 or not out_bytes or not png.is_png(out_bytes) then
    os.remove(tmp)
    return nil, "image conversion failed: " .. util.command_error(res)
  end
  local ok = os.rename(tmp, cache_path)
  if not ok then
    util.write_file(cache_path, out_bytes)
    os.remove(tmp)
  end
  return cache_path
end

local function best_round(fixed_cells, fixed_cell_px, dep_px, dep_cell_px, dep_max, img_w, img_h, fixed_is_cols)
  local r_floor = math.max(1, math.floor(dep_px / dep_cell_px))
  local r_ceil = math.min(dep_max, math.ceil(dep_px / dep_cell_px))
  if r_floor == r_ceil then
    return r_floor
  end
  local target = img_w / img_h
  local fl_ratio, cl_ratio
  if fixed_is_cols then
    fl_ratio = (fixed_cells * fixed_cell_px) / (r_floor * dep_cell_px)
    cl_ratio = (fixed_cells * fixed_cell_px) / (r_ceil * dep_cell_px)
  else
    fl_ratio = (r_floor * dep_cell_px) / (fixed_cells * fixed_cell_px)
    cl_ratio = (r_ceil * dep_cell_px) / (fixed_cells * fixed_cell_px)
  end
  if math.abs(fl_ratio - target) <= math.abs(cl_ratio - target) then
    return r_floor
  end
  return r_ceil
end

--- Fit an image (in pixels) into a cell box without upscaling.
---@param img_w integer
---@param img_h integer
---@param max_cols integer
---@param max_rows integer
---@param cell { cell_w: number, cell_h: number }
---@param allow_upscale? boolean
---@return integer cols
---@return integer rows
function M.calc_display_size(img_w, img_h, max_cols, max_rows, cell, allow_upscale)
  max_cols = math.max(1, math.floor(max_cols))
  max_rows = math.max(1, math.floor(max_rows))
  local max_w = max_cols * cell.cell_w
  local max_h = max_rows * cell.cell_h
  local scale = math.min(max_w / img_w, max_h / img_h)
  if not allow_upscale then
    scale = math.min(scale, 1.0)
  end
  local pixel_w, pixel_h = img_w * scale, img_h * scale
  local cols, rows
  if max_w / img_w <= max_h / img_h then
    cols = math.min(max_cols, math.ceil(pixel_w / cell.cell_w))
    rows = best_round(cols, cell.cell_w, pixel_h, cell.cell_h, max_rows, img_w, img_h, true)
  else
    rows = math.min(max_rows, math.ceil(pixel_h / cell.cell_h))
    cols = best_round(rows, cell.cell_h, pixel_w, cell.cell_w, max_cols, img_w, img_h, false)
  end
  return math.max(1, cols), math.max(1, rows)
end

--- Load an image source and compute its placement size.
---@param src string
---@param opts { base_dir?: string, max_cols?: integer, max_rows?: integer, cell?: table }
---@return table? result { png_path, img_w, img_h, cols, rows }
---@return string? err
function M.load(src, opts)
  opts = opts or {}
  if type(src) ~= "string" or src == "" then
    return nil, "empty image source"
  end
  if config.get().image_download == false and M.is_url(src) then
    return nil, "remote image download is disabled"
  end

  local path
  if M.is_url(src) then
    local err
    path, err = M.download(src)
    if not path then
      return nil, err
    end
  else
    path = M.resolve_local(src, opts.base_dir)
    if vim.fn.filereadable(path) == 0 then
      return nil, "image not found: " .. src
    end
  end

  local png_path, err = M.ensure_png(path)
  if not png_path then
    return nil, err
  end
  local bytes = png.read(png_path)
  local w, h = png.dimensions(bytes)
  if not w or not h then
    return nil, "not a valid PNG image"
  end
  local cell = opts.cell or terminal.cell_size()
  local cols, rows = M.calc_display_size(w, h, opts.max_cols or 20, opts.max_rows or 25, cell, false)
  return {
    png_path = png_path,
    img_w = w,
    img_h = h,
    cols = cols,
    rows = rows,
  }
end

M._get_extension = get_extension

return M
