--- Callout/alert definitions, mirroring md-render.nvim's GitHub + Obsidian
--- callout table.
local M = {}

M.TYPES = {
  -- GitHub Alerts
  NOTE = { icon = "󰋽", label = "Note" },
  TIP = { icon = "󰌶", label = "Tip" },
  IMPORTANT = { icon = "󰅾", label = "Important" },
  WARNING = { icon = "󰀪", label = "Warning" },
  CAUTION = { icon = "󰳦", label = "Caution" },
  -- Obsidian callouts
  ABSTRACT = { icon = "󱉫", label = "Abstract" },
  SUMMARY = { icon = "󱉫", label = "Summary", style = "ABSTRACT" },
  TLDR = { icon = "󱉫", label = "TL;DR", style = "ABSTRACT" },
  INFO = { icon = "󰋽", label = "Info", style = "NOTE" },
  TODO = { icon = "󰄬", label = "Todo" },
  SUCCESS = { icon = "󰄬", label = "Success" },
  CHECK = { icon = "󰄬", label = "Check", style = "SUCCESS" },
  DONE = { icon = "󰄬", label = "Done", style = "SUCCESS" },
  QUESTION = { icon = "󱈅", label = "Question" },
  HELP = { icon = "󱈅", label = "Help", style = "QUESTION" },
  FAQ = { icon = "󱈅", label = "FAQ", style = "QUESTION" },
  FAILURE = { icon = "󰅙", label = "Failure" },
  FAIL = { icon = "󰅙", label = "Fail", style = "FAILURE" },
  MISSING = { icon = "󰅙", label = "Missing", style = "FAILURE" },
  DANGER = { icon = "󱐌", label = "Danger" },
  ERROR = { icon = "󱐌", label = "Error", style = "DANGER" },
  BUG = { icon = "󱈰", label = "Bug" },
  EXAMPLE = { icon = "󰆹", label = "Example" },
  QUOTE = { icon = "󱗝", label = "Quote" },
  CITE = { icon = "󱗝", label = "Cite", style = "QUOTE" },
}

--- Which highlight colour each callout style takes.
--- A string names a highlight group whose fg is used. `{ between = { a, b } }`
--- asks for the hue halfway between the two groups' fg colours.
M.BASE_HL = {
  Note = "DiagnosticInfo",
  Tip = "DiagnosticOk",
  Important = { between = { "DiagnosticInfo", "DiagnosticError" } },
  Warning = "DiagnosticWarn",
  Caution = "DiagnosticError",
  Abstract = "DiagnosticHint",
  Todo = "DiagnosticInfo",
  Success = "DiagnosticOk",
  Question = "DiagnosticWarn",
  Failure = "DiagnosticError",
  Danger = "DiagnosticError",
  Bug = "DiagnosticError",
  Example = { between = { "DiagnosticInfo", "DiagnosticError" } },
  Quote = "Comment",
}

---@param key string e.g. "NOTE"
---@return { kind: string, style: string, icon: string, label: string }
function M.resolve(key)
  key = key:upper()
  local entry = M.TYPES[key]
  if entry then
    return {
      kind = key,
      style = entry.style or key,
      icon = entry.icon,
      label = entry.label,
    }
  end
  -- Unknown callout types render with the Note style and a generic icon.
  return {
    kind = key,
    style = "NOTE",
    icon = "❝",
    label = key:sub(1, 1) .. key:sub(2):lower(),
  }
end

local function cap(s)
  return s:sub(1, 1):upper() .. s:sub(2):lower()
end

---@param style string e.g. "NOTE"
---@return string fg highlight group
---@return string background highlight group
function M.hl_names(style)
  local fg = "MarkingAlert" .. cap(style)
  return fg, fg .. "Bg"
end

return M
