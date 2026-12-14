--- KaTeX formula rendering to PNG for vim.ui.img.
---
--- Formulas are rendered by Node.js inside an isolated npm runtime owned by
--- the plugin (default: stdpath("data")/marking/katex). The runtime contains
--- pinned versions of katex (validation/parsing), @vectojs/tex (KaTeX layout
--- kernel with self-contained SVG output) and @resvg/resvg-js (SVG -> PNG).
--- Only `node` and `npm` are required on the host; no TeX installation or web
--- API is involved. Rendered PNGs are cached by formula, display mode, colour,
--- layout size, supersampling and runtime version.
local config = require("marking.config")
local png = require("marking.png")
local terminal = require("marking.terminal")
local util = require("marking.util")

local M = {}

local TEMPLATE_VERSION = "katex-v1"
local RUNTIME_VERSION = "marking-katex-runtime-1"

--- Pinned npm packages installed into the isolated runtime.
--- Keep in sync with the versions documented in README.
M.PACKAGES = {
  { name = "katex", version = "0.19.1" },
  { name = "@vectojs/tex", version = "0.1.5" },
  { name = "@resvg/resvg-js", version = "2.6.2" },
}

-- Layout font size derived from the terminal cell height.
local INLINE_EM_FACTOR = 0.9
local BLOCK_EM_FACTOR = 1.15

local runtime_install_error

local function formula_cfg()
  return config.get().formula or {}
end

local function katex_cfg()
  local cfg = formula_cfg()
  return type(cfg.katex) == "table" and cfg.katex or {}
end

-- ---------------------------------------------------------------------------
-- Paths / colours
-- ---------------------------------------------------------------------------

---@return string
function M.runtime_dir()
  local dir = katex_cfg().dir
  if dir == nil or dir == "" then
    dir = vim.fn.stdpath("data") .. "/marking/katex"
  end
  if tostring(dir):sub(1, 1) == "~" then
    dir = vim.fn.expand(dir)
  end
  return vim.fs.normalize(tostring(dir))
end

---@return string
function M.script_path()
  local source = debug.getinfo(1, "S").source:sub(2)
  return vim.fn.fnamemodify(source, ":p:h") .. "/katex_render.js"
end

local function cache_dir()
  local cfg = formula_cfg()
  local dir = cfg.cache_dir or (vim.fn.stdpath("cache") .. "/marking/formulas")
  util.ensure_dir(dir)
  return dir
end

--- Raw configured/derived foreground colour (integer 0xRRGGBB or string).
local function raw_color()
  local cfg = formula_cfg()
  if cfg.color ~= nil then
    return cfg.color
  end
  local hl = vim.api.nvim_get_hl(0, { name = "NormalFloat", link = false })
  local fg = hl.fg
  if not fg then
    hl = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
    fg = hl.fg
  end
  return fg or 0xd4d4d4
end

--- Normalise a colour to a CSS colour accepted by the SVG emitter:
--- "#rrggbb" for hex/integer values, or a CSS colour name.
---@param value string|integer
---@return string
local function normalize_color(value)
  if type(value) == "number" then
    local n = math.max(0, math.floor(value)) % 0x1000000
    return string.format("#%06x", n)
  end
  local s = tostring(value):match("^%s*(.-)%s*$") or ""
  local hex6 = s:match("^#?(%x%x%x%x%x%x)$")
  if hex6 then
    return "#" .. hex6:lower()
  end
  local hex3 = s:match("^#?(%x%x%x)$")
  if hex3 then
    local full = hex3:sub(1, 1):rep(2) .. hex3:sub(2, 2):rep(2) .. hex3:sub(3, 3):rep(2)
    return "#" .. full:lower()
  end
  local r, g, b = s:match("^RGB%s+(%d+)%s+(%d+)%s+(%d+)$")
  if r then
    return string.format(
      "#%02x%02x%02x",
      math.max(0, math.min(255, tonumber(r))),
      math.max(0, math.min(255, tonumber(g))),
      math.max(0, math.min(255, tonumber(b)))
    )
  end
  local html = s:match("^HTML%s+(%x+)$") or s:match("^html%s+(%x+)$")
  if html then
    if #html == 6 then
      return "#" .. html:lower()
    elseif #html == 3 then
      local full = html:sub(1, 1):rep(2) .. html:sub(2, 2):rep(2) .. html:sub(3, 3):rep(2)
      return "#" .. full:lower()
    end
  end
  if s:match("^[%a]+$") then
    return s:lower()
  end
  return "#d4d4d4"
end

--- Resolve the formula foreground colour as a CSS colour.
local function css_color()
  return normalize_color(raw_color())
end

-- ---------------------------------------------------------------------------
-- Runtime installation
-- ---------------------------------------------------------------------------

local function package_json()
  local deps = {}
  for _, pkg in ipairs(M.PACKAGES) do
    deps[pkg.name] = pkg.version
  end
  return {
    name = "marking-katex-runtime",
    version = "1.0.0",
    private = true,
    description = "Isolated KaTeX formula runtime for marking.nvim",
    dependencies = deps,
  }
end

local function package_installed(dir, name)
  return vim.fn.filereadable(dir .. "/node_modules/" .. name .. "/package.json") == 1
end

--- Whether all pinned packages and the runtime marker exist.
---@param dir? string
---@return boolean
function M.runtime_installed(dir)
  dir = dir or M.runtime_dir()
  local marker = util.read_file(dir .. "/.marking-runtime")
  if marker ~= RUNTIME_VERSION then
    return false
  end
  for _, pkg in ipairs(M.PACKAGES) do
    if not package_installed(dir, pkg.name) then
      return false
    end
  end
  return true
end

local function executable_available(exe)
  if type(exe) ~= "string" or exe == "" then
    return false
  end
  return vim.fn.executable(exe) == 1
end

local function install_runtime(opts)
  opts = opts or {}
  local kcfg = katex_cfg()
  local dir = M.runtime_dir()
  if M.runtime_installed(dir) then
    runtime_install_error = nil
    return true
  end
  if runtime_install_error and not opts.manual then
    return nil, runtime_install_error
  end

  local npm = kcfg.npm or "npm"
  local node = kcfg.node or "node"
  if not executable_available(npm) then
    local err = "KaTeX runtime is not installed and npm was not found (" .. tostring(npm) .. ")"
    runtime_install_error = err
    return nil, err
  end
  if not executable_available(node) then
    local err = "KaTeX runtime requires node, but node was not found (" .. tostring(node) .. ")"
    runtime_install_error = err
    return nil, err
  end

  util.ensure_dir(dir)
  local pkg_text = vim.json.encode(package_json())
  if not util.write_file(dir .. "/package.json", pkg_text) then
    local err = "cannot write KaTeX runtime package.json in " .. dir
    runtime_install_error = err
    return nil, err
  end

  local timeout = tonumber(formula_cfg().install_timeout) or 120000
  local res = util.run({
    npm,
    "install",
    "--omit=dev",
    "--no-audit",
    "--no-fund",
    "--loglevel=error",
    "--no-progress",
  }, {
    cwd = dir,
    text = true,
    timeout = timeout,
    wait_timeout = timeout + 5000,
    env = {
      npm_config_audit = "false",
      npm_config_fund = "false",
      npm_config_update_notifier = "false",
    },
  })
  if res.code ~= 0 then
    local err = "KaTeX runtime npm install failed: " .. util.command_error(res)
    runtime_install_error = err
    return nil, err
  end

  for _, pkg in ipairs(M.PACKAGES) do
    if not package_installed(dir, pkg.name) then
      local err = "KaTeX runtime install incomplete: missing package " .. pkg.name
      runtime_install_error = err
      return nil, err
    end
  end
  if not util.write_file(dir .. "/.marking-runtime", RUNTIME_VERSION) then
    local err = "cannot write KaTeX runtime marker in " .. dir
    runtime_install_error = err
    return nil, err
  end
  runtime_install_error = nil
  return true
end

--- Ensure the isolated runtime is installed, installing it with npm if allowed.
---@return boolean? ok
---@return string? err
function M.ensure_runtime()
  local dir = M.runtime_dir()
  if M.runtime_installed(dir) then
    runtime_install_error = nil
    return true
  end
  local kcfg = katex_cfg()
  if kcfg.auto_install == false then
    return nil,
      "KaTeX runtime is not installed in "
        .. dir
        .. " (run require('marking').install_formula_deps() or enable formula.katex.auto_install)"
  end
  return install_runtime({ manual = false })
end

--- Explicitly install (or repair) the isolated KaTeX runtime. Safe to call
--- manually at any time; ignores `auto_install = false`.
---@return boolean? ok
---@return string? err
function M.install_deps()
  runtime_install_error = nil
  return install_runtime({ manual = true })
end

--- Reset cached install failure state (used by tests).
function M.reset_runtime_state()
  runtime_install_error = nil
end

--- Whether formulas can be rendered right now (or after an automatic install).
---@return boolean
function M.available()
  local kcfg = katex_cfg()
  if not executable_available(kcfg.node or "node") then
    return false
  end
  if M.runtime_installed() then
    return true
  end
  if kcfg.auto_install ~= false and executable_available(kcfg.npm or "npm") then
    return true
  end
  return false
end

-- ---------------------------------------------------------------------------
-- Cache helpers / sizing
-- ---------------------------------------------------------------------------

local function layout_em(cell, display, scale)
  local base = display and (cell.cell_h * BLOCK_EM_FACTOR) or (cell.cell_h * INLINE_EM_FACTOR)
  local em = base * (tonumber(scale) or 1.0)
  return math.max(6, math.min(240, em))
end

local function supersample_value()
  local s = tonumber(formula_cfg().supersample) or 2
  s = math.floor(s * 100 + 0.5) / 100
  return math.max(1, math.min(4, s))
end

--- Cache key for a formula request.
---@param latex string
---@param opts { display?: boolean, color: string, em_px: number, supersample: number }
---@return string
function M.cache_key(latex, opts)
  local versions = {}
  for _, pkg in ipairs(M.PACKAGES) do
    versions[#versions + 1] = pkg.name .. "@" .. pkg.version
  end
  return util.sha256(
    table.concat({
      TEMPLATE_VERSION,
      RUNTIME_VERSION,
      table.concat(versions, ","),
      opts.display and "block" or "inline",
      string.format("%.4f", opts.em_px),
      string.format("%.4f", opts.supersample),
      opts.color,
      latex,
    }, "\0")
  )
end

--- Convert natural image pixels into cell dimensions.
--- The height is rounded to the nearest cell row to keep inline formulas on
--- the text baseline; width follows the pixel aspect ratio.
---@param w number
---@param h number
---@param cell { cell_w: number, cell_h: number }
---@param max_cols? integer
---@param max_rows? integer
---@return integer cols
---@return integer rows
function M.compute_size(w, h, cell, max_cols, max_rows)
  local cw = cell.cell_w
  local ch = cell.cell_h
  local rows = math.max(1, math.floor(h / ch + 0.5))
  local cols = math.max(1, math.floor((rows * ch * (w / h)) / cw + 0.5))
  if max_cols and cols > max_cols then
    cols = math.max(1, max_cols)
    rows = math.max(1, math.floor((cols * cw * (h / w)) / ch + 0.5))
  end
  if max_rows and rows > max_rows then
    rows = math.max(1, max_rows)
    cols = math.max(1, math.floor((rows * ch * (w / h)) / cw + 0.5))
    if max_cols and cols > max_cols then
      cols = math.max(1, max_cols)
    end
  end
  return cols, rows
end

local function make_result(cache_path, bytes, latex, display, cell, opts, cached, layout_scale, em_px)
  local w, h = png.dimensions(bytes)
  if not w or not h then
    return nil, "generated formula image is not a valid PNG"
  end
  local scale = layout_scale or 1
  local cols, rows = M.compute_size(w * scale, h * scale, cell, opts and opts.max_cols, opts and opts.max_rows)
  return {
    png_path = cache_path,
    img_w = w,
    img_h = h,
    cols = cols,
    rows = rows,
    latex = latex,
    display = display,
    em_px = em_px,
    cached = cached or false,
  }
end

local function save_cache(cache_path, bytes)
  local tmp_cache = cache_path .. "." .. tostring(vim.fn.getpid()) .. ".tmp"
  if util.write_file(tmp_cache, bytes) then
    local renamed = os.rename(tmp_cache, cache_path)
    if not renamed then
      os.remove(tmp_cache)
      util.write_file(cache_path, bytes)
    end
  else
    util.write_file(cache_path, bytes)
  end
end

local function sanitize_error(msg)
  local text = tostring(msg or "unknown error"):gsub("[%z\1-\31\127]", " ")
  text = util.trim(text:gsub("%s+", " "))
  if #text > 300 then
    text = text:sub(1, 297) .. "..."
  end
  return text
end

-- ---------------------------------------------------------------------------
-- Rendering
-- ---------------------------------------------------------------------------

--- Render a LaTeX formula to a cached PNG using the isolated KaTeX runtime.
---@param latex string
---@param opts? { display?: boolean, cell?: {cell_w:number,cell_h:number}, max_cols?: integer, max_rows?: integer }
---@return table? result { png_path, img_w, img_h, cols, rows, em_px, ... }
---@return string? err
function M.render(latex, opts)
  opts = opts or {}
  local cfg = formula_cfg()
  if cfg.enabled == false then
    return nil, "formula rendering is disabled"
  end
  if type(latex) ~= "string" or util.trim(latex) == "" then
    return nil, "empty formula"
  end

  latex = latex:gsub("%z", "")
  local display = opts.display == true
  local cell = opts.cell or terminal.cell_size()
  local color = css_color()
  local scale = tonumber(cfg.font_scale) or 1.0
  local em_layout = layout_em(cell, display, scale)
  local supersample = supersample_value()
  local em_render = em_layout * supersample

  local key = M.cache_key(latex, {
    display = display,
    color = color,
    em_px = em_layout,
    supersample = supersample,
  })
  local cache_path = cache_dir() .. "/" .. key .. ".png"

  -- Cache hit works offline and without node/npm once the PNG exists.
  local cached_bytes = png.read(cache_path)
  if cached_bytes and png.is_png(cached_bytes) then
    local res = make_result(cache_path, cached_bytes, latex, display, cell, opts, true, 1 / supersample, em_layout)
    if res then
      return res
    end
    os.remove(cache_path)
  end

  local ok_runtime, runtime_err = M.ensure_runtime()
  if not ok_runtime then
    return nil, runtime_err
  end
  local node = katex_cfg().node or "node"
  if not executable_available(node) then
    return nil, "KaTeX runtime requires node (" .. tostring(node) .. ")"
  end

  local tmp = vim.fn.tempname() .. "_marking_katex"
  if vim.fn.mkdir(tmp, "p") == 0 and vim.fn.isdirectory(tmp) == 0 then
    return nil, "cannot create temporary directory for formula"
  end
  local input_path = tmp .. "/input.json"
  local output_path = tmp .. "/formula.png"
  local script = M.script_path()
  local dir = M.runtime_dir()
  local function cleanup()
    vim.fn.delete(tmp, "rf")
  end

  local ok, res, err = pcall(function()
    if vim.fn.filereadable(script) == 0 then
      return nil, "cannot read KaTeX renderer script: " .. script
    end
    local input = {
      latex = latex,
      displayMode = display,
      emPx = em_render,
      color = color,
      maxSize = 20,
      maxExpand = 1000,
    }
    if not util.write_file(input_path, vim.json.encode(input)) then
      return nil, "cannot write formula input"
    end

    local timeout = tonumber(cfg.timeout) or 10000
    local run = util.run({ node, script, dir, input_path, output_path }, {
      cwd = tmp,
      text = true,
      timeout = timeout,
      wait_timeout = timeout + 2000,
      env = { NODE_NO_WARNINGS = "1" },
    })
    if run.code ~= 0 then
      return nil, "formula renderer failed: " .. util.command_error(run)
    end
    local ok_json, decoded = pcall(vim.json.decode, run.stdout or "")
    if not ok_json or type(decoded) ~= "table" then
      return nil, "formula renderer returned an invalid response: " .. util.command_error(run)
    end
    if not decoded.ok then
      return nil, "katex: " .. sanitize_error(decoded.error)
    end
    local bytes = png.read(output_path)
    if not bytes or not png.is_png(bytes) then
      return nil, "formula renderer produced no valid PNG"
    end
    save_cache(cache_path, bytes)
    return make_result(cache_path, bytes, latex, display, cell, opts, false, 1 / supersample, em_layout)
  end)
  cleanup()
  if not ok then
    return nil, "formula rendering error: " .. sanitize_error(res)
  end
  return res, err
end

--- Delete all cached formula images.
function M.clear_cache()
  local dir = cache_dir()
  vim.fn.delete(dir, "rf")
  util.ensure_dir(dir)
end

M._normalize_color = normalize_color
M._css_color = css_color
M._layout_em = layout_em
M._supersample = supersample_value
M._cache_dir = cache_dir
M._sanitize_error = sanitize_error
M.TEMPLATE_VERSION = TEMPLATE_VERSION
M.RUNTIME_VERSION = RUNTIME_VERSION
M.INLINE_EM_FACTOR = INLINE_EM_FACTOR
M.BLOCK_EM_FACTOR = BLOCK_EM_FACTOR

return M
