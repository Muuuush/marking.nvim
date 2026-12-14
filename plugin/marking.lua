if vim.g.loaded_marking then
  return
end
vim.g.loaded_marking = true

local SUBCOMMANDS = { "src", "preview", "split" }

vim.api.nvim_create_user_command("Marking", function(args)
  local marking = require("marking")
  local sub = args.fargs[1]
  if sub == "src" then
    marking.src()
  elseif sub == "preview" then
    marking.preview()
  elseif sub == "split" then
    marking.split()
  else
    vim.notify("Marking: usage: :Marking src|preview|split", vim.log.levels.WARN)
  end
end, {
  nargs = "*",
  complete = function(arglead)
    return vim.tbl_filter(function(s)
      return vim.startswith(s, arglead)
    end, SUBCOMMANDS)
  end,
  desc = "Markdown modes — :Marking src|preview|split",
})
