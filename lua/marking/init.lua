--- marking.nvim: Markdown rendering and preview inside Neovim 0.13+, using
--- the native vim.ui.img API for images and KaTeX-rendered formulas.
local config = require("marking.config")
local formula = require("marking.formula")
local highlights = require("marking.highlights")
local mode = require("marking.mode")
local renderer = require("marking.renderer")

local M = {}

local initialized = false

local function ensure_initialized()
  highlights.setup()
  if initialized then
    return
  end
  initialized = true
  local group = vim.api.nvim_create_augroup("MarkingHighlights", { clear = true })
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = function()
      highlights.setup({ force = true })
    end,
  })
end

--- Configure marking.nvim. All options are optional.
---@param opts? table
---@return table config
function M.setup(opts)
  local cfg = config.setup(opts)
  highlights.setup()
  ensure_initialized()
  return cfg
end

--- Render only the current context (test/advanced helper).
---@param lines string[]
---@param opts? table
---@return table content
function M.render(lines, opts)
  highlights.setup()
  return renderer.render(lines, opts)
end

--- Switch the current Markdown buffer (or preview window) to source mode.
--- No-op elsewhere. Returns true when the mode changed.
---@param opts? table
---@return boolean
function M.src(opts)
  ensure_initialized()
  return mode.src(opts or {})
end

--- Switch the current Markdown buffer (or preview window) to rendered preview
--- mode. No-op elsewhere. Returns true when the mode changed.
---@param opts? table
---@return boolean
function M.preview(opts)
  ensure_initialized()
  return mode.preview(opts or {})
end

--- Switch the current Markdown buffer (or preview window) to synchronized
--- side-by-side split preview. No-op elsewhere. Returns true when changed.
---@param opts? table
---@return boolean
function M.split(opts)
  ensure_initialized()
  return mode.split(opts or {})
end

--- Explicitly install (or repair) the isolated KaTeX npm runtime.
---@return boolean? ok
---@return string? err
function M.install_formula_deps()
  ensure_initialized()
  return formula.install_deps()
end

return M
