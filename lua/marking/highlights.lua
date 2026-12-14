--- Highlight groups for marking.nvim. The colour derivation follows
--- md-render.nvim so previews pick up the same colours from any colorscheme.
local callouts = require("marking.callouts")

local M = {}

local function to_linear(v)
  return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
end

local function from_linear(v)
  return v <= 0.0031308 and v * 12.92 or 1.055 * v ^ (1 / 2.4) - 0.055
end

--- 0xRRGGBB to OKLCH (https://bottosson.github.io/posts/oklab/).
local function rgb_to_oklch(c)
  local r = to_linear(bit.rshift(c, 16) / 255)
  local g = to_linear(bit.band(bit.rshift(c, 8), 0xFF) / 255)
  local b = to_linear(bit.band(c, 0xFF) / 255)
  local l_ = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b) ^ (1 / 3)
  local m_ = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b) ^ (1 / 3)
  local s_ = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b) ^ (1 / 3)
  local L = 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_
  local A = 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_
  local B = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
  return L, math.sqrt(A * A + B * B), math.deg(math.atan2(B, A)) % 360
end

local function oklch_to_rgb(L, C, h)
  local A, B = C * math.cos(math.rad(h)), C * math.sin(math.rad(h))
  local l_ = (L + 0.3963377774 * A + 0.2158037573 * B) ^ 3
  local m_ = (L - 0.1055613458 * A - 0.0638541728 * B) ^ 3
  local s_ = (L - 0.0894841775 * A - 1.2914855480 * B) ^ 3
  local r = 4.0767416621 * l_ - 3.3077115913 * m_ + 0.2309699292 * s_
  local g = -1.2684380046 * l_ + 2.6097574011 * m_ - 0.3413193965 * s_
  local b = -0.0041960863 * l_ - 0.7034186147 * m_ + 1.7076147010 * s_
  local function byte(v)
    v = from_linear(math.max(0, math.min(1, v)))
    return math.floor(v * 255 + 0.5)
  end
  return bit.lshift(byte(r), 16) + bit.lshift(byte(g), 8) + byte(b)
end

local function hue_between(from, to)
  local l1, c1, h1 = rgb_to_oklch(from)
  local l2, c2, h2 = rgb_to_oklch(to)
  if h2 <= h1 then
    h2 = h2 + 360
  end
  return oklch_to_rgb((l1 + l2) / 2, (c1 + c2) / 2, ((h1 + h2) / 2) % 360)
end

local function alert_fg(base)
  if type(base) == "string" then
    return vim.api.nvim_get_hl(0, { name = base, link = false }).fg or 0xFFFFFF
  end
  local a = vim.api.nvim_get_hl(0, { name = base.between[1], link = false }).fg
  local b = vim.api.nvim_get_hl(0, { name = base.between[2], link = false }).fg
  if not (a and b) then
    return vim.api.nvim_get_hl(0, { name = "Special", link = false }).fg or 0xFFFFFF
  end
  return hue_between(a, b)
end

--- Blend two 0xRRGGBB colours by alpha (0.0 = bg, 1.0 = fg).
---@param fg integer
---@param bg integer
---@param alpha number
---@return integer
function M.blend_color(fg, bg, alpha)
  local r = math.floor(bit.rshift(fg, 16) * alpha + bit.rshift(bg, 16) * (1 - alpha) + 0.5)
  local g = math.floor(bit.band(bit.rshift(fg, 8), 0xFF) * alpha + bit.band(bit.rshift(bg, 8), 0xFF) * (1 - alpha) + 0.5)
  local b = math.floor(bit.band(fg, 0xFF) * alpha + bit.band(bg, 0xFF) * (1 - alpha) + 0.5)
  return bit.lshift(r, 16) + bit.lshift(g, 8) + b
end

local function normal_bg()
  local hl = vim.api.nvim_get_hl(0, { name = "NormalFloat", link = false })
  if not hl.bg then
    hl = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
  end
  return hl.bg or 0x1e1e2e
end

local function setup_headings(default)
  for level = 1, 6 do
    local name = "MarkingH" .. level
    local ts = vim.api.nvim_get_hl(0, { name = "@markup.heading." .. level .. ".markdown", link = false })
    if ts.fg or ts.bg then
      ts.bold = true
      ts.default = nil
      vim.api.nvim_set_hl(0, name, vim.tbl_extend("force", ts, { default = default }))
    else
      vim.api.nvim_set_hl(0, name, { link = "Title", default = default })
    end
  end
end

local function setup_alerts(default)
  local bg0 = normal_bg()
  for name, base in pairs(callouts.BASE_HL) do
    local fg = alert_fg(base)
    local fg_name = "MarkingAlert" .. name
    vim.api.nvim_set_hl(0, fg_name, { fg = fg, bold = true, default = default })
    vim.api.nvim_set_hl(0, fg_name .. "Bg", { bg = M.blend_color(fg, bg0, 0.1), default = default })
  end
end

local function setup_inline_code(default)
  local bg0 = normal_bg()
  local comment = vim.api.nvim_get_hl(0, { name = "Comment", link = false })
  local bg = M.blend_color(comment.fg or 0x888888, bg0, 0.3)
  local str = vim.api.nvim_get_hl(0, { name = "String", link = false })
  if str.fg then
    vim.api.nvim_set_hl(0, "MarkingInlineCode", { fg = str.fg, bg = bg, default = default })
  else
    vim.api.nvim_set_hl(0, "MarkingInlineCode", { bg = bg, default = default })
  end
end

local function setup_image_groups(default)
  local bg0 = normal_bg()
  local comment = vim.api.nvim_get_hl(0, { name = "Comment", link = false })
  local fg = comment.fg or 0x888888
  local bg = M.blend_color(fg, bg0, 0.12)
  vim.api.nvim_set_hl(0, "MarkingImagePlaceholder", { fg = fg, bg = bg, default = default })
  local err = vim.api.nvim_get_hl(0, { name = "DiagnosticError", link = false })
  vim.api.nvim_set_hl(0, "MarkingImageError", { fg = err.fg or 0xdb4b4b, bg = bg, default = default })
end

local function setup_details(default)
  local bg0 = normal_bg()
  local border = vim.api.nvim_get_hl(0, { name = "FloatBorder", link = false })
  local fg = border.fg or 0x888888
  local bg = M.blend_color(fg, bg0, 0.1)
  vim.api.nvim_set_hl(0, "MarkingDetailsBg", { bg = bg, default = default })
  vim.api.nvim_set_hl(0, "MarkingDetailsBar", { fg = fg, bg = bg, default = default })
end

--- Set up every highlight group used by the renderer.
--- Groups use `default = true` so user overrides win. Pass `{ force = true }`
--- to overwrite them after a colorscheme change.
---@param opts? { force?: boolean }
function M.setup(opts)
  local default = not (opts and opts.force)
  vim.api.nvim_set_hl(0, "Bold", { bold = true, default = default })
  vim.api.nvim_set_hl(0, "Italic", { italic = true, default = default })
  vim.api.nvim_set_hl(0, "MarkingHighlight", { bg = "#3b3600", fg = "#ffec80", default = default })
  vim.api.nvim_set_hl(0, "MarkingTag", { link = "Label", default = default })
  vim.api.nvim_set_hl(0, "MarkingMath", { link = "Special", default = default })
  vim.api.nvim_set_hl(0, "MarkingLinkAnchor", { link = "DiagnosticHint", default = default })
  vim.api.nvim_set_hl(0, "MarkingLinkObsidian", { link = "Special", default = default })
  setup_headings(default)
  setup_alerts(default)
  setup_inline_code(default)
  setup_image_groups(default)
  setup_details(default)
end

M._alert_fg = alert_fg
M._hue_between = hue_between

return M
