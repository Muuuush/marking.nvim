-- Three-mode UI tests: src / preview / split, commands, cursor sync and
-- lifecycle. Uses a mocked vim.ui.img so no Kitty terminal is needed.
-- Run: nvim --headless -u NONE --noplugin -l tests/mode_test.lua
local helper = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h") .. "/helper.lua")
local config = require("marking.config")
local mapping = require("marking.mapping")
local marking = require("marking")
local mode = require("marking.mode")
local formula = require("marking.formula")
local util = require("marking.util")
local T = helper
local s = T.suite("mode_test")

local fixtures = T.root .. "/tests/fixtures"
local tmp_root = T.temp_dir("mode_test")
local sample_png = util.read_file(fixtures .. "/sample.png")
local cell = { cell_w = 8, cell_h = 16 }

-- ---------------------------------------------------------------------------
-- Mock vim.ui.img
-- ---------------------------------------------------------------------------
local original_img = vim.ui.img
local calls, live, next_id

local function install_mock()
  calls, live, next_id = {}, {}, 100
  vim.ui.img = {
    set = function(a, b)
      if type(a) == "number" then
        assert(live[a] ~= nil, "update for unknown image id " .. tostring(a))
        calls[#calls + 1] = { op = "update", id = a, opts = vim.deepcopy(b or {}) }
        live[a].opts = vim.tbl_extend("force", live[a].opts, b or {})
        live[a].updates = (live[a].updates or 0) + 1
        return a
      end
      assert(type(a) == "string" and #a > 0, "set() expects non-empty image bytes")
      next_id = next_id + 1
      local id = next_id
      live[id] = { opts = vim.deepcopy(b or {}), bytes = #a }
      calls[#calls + 1] = { op = "set", id = id, opts = vim.deepcopy(b or {}) }
      return id
    end,
    del = function(id)
      calls[#calls + 1] = { op = "del", id = id }
      local found = live[id] ~= nil
      live[id] = nil
      return found
    end,
    get = function(id)
      return live[id] and vim.deepcopy(live[id].opts) or nil
    end,
    _supported = function()
      return true
    end,
  }
end

local function live_count()
  local n = 0
  for _ in pairs(live) do
    n = n + 1
  end
  return n
end

local function op_count(op)
  local n = 0
  for _, c in ipairs(calls) do
    if c.op == op then
      n = n + 1
    end
  end
  return n
end

local function find_placement(view, kind)
  for _, p in ipairs(view.content.placements or {}) do
    if p.kind == kind then
      return p
    end
  end
  return nil
end

local function origin(win)
  local wi = vim.fn.getwininfo(win)[1]
  local pos = vim.api.nvim_win_get_position(win)
  return wi.winrow or (pos[1] + 1), (wi.wincol or (pos[2] + 1)) + (wi.textoff or 0)
end

local function set_win_buf_safe(win, buf)
  local old = vim.o.hidden
  vim.o.hidden = true
  local ok, err = pcall(vim.api.nvim_win_set_buf, win, buf)
  vim.o.hidden = old
  if not ok then
    error(err)
  end
end

local function reset_win_opts(win)
  win = win or vim.api.nvim_get_current_win()
  local opts = {
    number = false,
    relativenumber = false,
    signcolumn = "auto",
    foldcolumn = "0",
    wrap = true,
    list = false,
    cursorline = false,
    spell = false,
    winfixbuf = false,
  }
  for k, v in pairs(opts) do
    pcall(vim.api.nvim_set_option_value, k, v, { win = win })
  end
end

local notify_log = {}
local orig_notify = vim.notify
local orig_notify_once = vim.notify_once

local function reset_env(extra)
  pcall(mode._cleanup_all)
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_is_valid(win) then
      reset_win_opts(win)
    end
  end
  pcall(vim.cmd, "silent! tabonly")
  pcall(vim.cmd, "silent! only")
  vim.o.columns = 120
  vim.o.lines = 40
  local opts = {
    indent = "  ",
    zindex = 50,
    max_image_rows = 25,
    cell_width = 8,
    cell_height = 16,
    force_images = false,
    image_download = false,
    image_timeout = 5,
    image_cache_dir = tmp_root .. "/images",
    formula = { enabled = false, cache_dir = tmp_root .. "/formulas", color = "#e6e6e6" },
  }
  if extra then
    opts = vim.tbl_deep_extend("force", opts, extra)
  end
  config.setup(opts)
  config.get().formula.enabled = (extra and extra.formula and extra.formula.enabled) or false
  install_mock()
  notify_log = {}
  vim.notify = function(msg, level)
    notify_log[#notify_log + 1] = { msg = msg, level = level }
  end
  vim.notify_once = function(msg, level)
    notify_log[#notify_log + 1] = { msg = msg, level = level }
  end
end

local buf_seq = 0
local function make_md(lines, name)
  buf_seq = buf_seq + 1
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_buf_set_name(buf, tmp_root .. "/" .. (name or ("doc" .. buf_seq .. ".md")))
  vim.bo[buf].filetype = "markdown"
  local win = vim.api.nvim_get_current_win()
  set_win_buf_safe(win, buf)
  reset_win_opts(win)
  return buf
end

local function make_md_file(lines, name)
  buf_seq = buf_seq + 1
  local path = tmp_root .. "/" .. (name or ("doc" .. buf_seq .. ".md"))
  vim.fn.writefile(lines, path)
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].filetype = "markdown"
  vim.bo[buf].modified = false
  reset_win_opts(vim.api.nvim_get_current_win())
  return buf, path
end

local function plain_lines(n)
  local lines = {}
  for i = 1, n do
    lines[#lines + 1] = string.format("Paragraph %02d with some words to render.", i)
  end
  return lines
end

local function img_loader(cols, rows)
  return function(_, _)
    return { png_path = fixtures .. "/sample.png", img_w = 40, img_h = 20, cols = cols or 6, rows = rows or 2 }
  end
end

local function math_stub(cols, rows, display_cols, display_rows)
  return function(latex, display, info)
    if display then
      return {
        cols = display_cols or 10,
        rows = display_rows or 2,
        png_path = fixtures .. "/sample.png",
        img_w = 80,
        img_h = 40,
        key = "block",
      }
    end
    return {
      cols = cols or 5,
      rows = rows or 1,
      png_path = fixtures .. "/sample.png",
      img_w = 40,
      img_h = 20,
      key = "inline",
    }
  end
end

-- ---------------------------------------------------------------------------
-- Command / no-op behaviour
-- ---------------------------------------------------------------------------

s.test("plugin registers :Marking src|preview|split and completes", function()
  vim.g.loaded_marking = nil
  dofile(T.root .. "/plugin/marking.lua")
  s.eq(vim.fn.exists(":Marking"), 2, "user command exists")
  local comp = vim.fn.getcompletion("Marking ", "cmdline")
  s.eq(comp, { "src", "preview", "split" }, "completion lists the three modes")
  s.eq(vim.fn.getcompletion("Marking sp", "cmdline"), { "split" }, "completion filters by prefix")
end)

s.test("commands and Lua API are no-ops outside Markdown/preview contexts", function()
  reset_env()
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "plain text buffer" })
  vim.bo[buf].filetype = "text"
  set_win_buf_safe(vim.api.nvim_get_current_win(), buf)
  local wins_before = #vim.api.nvim_list_wins()

  s.eq(marking.src(), false, "src no-op")
  s.eq(marking.preview(), false, "preview no-op")
  s.eq(marking.split(), false, "split no-op")
  s.eq(mode._view(), nil, "no view created")
  s.eq(#vim.api.nvim_list_wins(), wins_before, "no windows opened")

  vim.cmd("Marking preview")
  s.eq(mode._view(), nil, ":Marking preview no-op on text buffer")
  vim.cmd("Marking split")
  s.eq(mode._view(), nil, ":Marking split no-op on text buffer")
  vim.cmd("Marking src")
  s.eq(mode._view(), nil, ":Marking src no-op on text buffer")

  -- Warn on missing/unknown subcommand.
  pcall(vim.cmd, "Marking")
  s.ok(#notify_log >= 1, "bare :Marking warns")
  s.match_str(notify_log[1] and notify_log[1].msg or "", "usage", "usage message")
  local before = #notify_log
  pcall(vim.cmd, "Marking bogus")
  s.eq(#notify_log, before + 1, "unknown subcommand warns")
  s.match_str(notify_log[#notify_log].msg or "", "usage", "usage message for unknown subcommand")
  s.eq(mode._view(), nil, "still no view")
end)

s.test("src mode on a plain Markdown buffer is a no-op", function()
  reset_env()
  make_md({ "# Title", "", "Body text." })
  local wins = #vim.api.nvim_list_wins()
  s.eq(marking.src(), false, "src on source buffer is a no-op")
  s.eq(mode._view(), nil, "no view")
  s.eq(#vim.api.nvim_list_wins(), wins, "no extra window")
  vim.cmd("Marking src")
  s.eq(mode._view(), nil, ":Marking src no-op on source buffer")
end)

-- ---------------------------------------------------------------------------
-- src <-> preview
-- ---------------------------------------------------------------------------

s.test("src -> preview replaces buffer content and maps cursor, preview -> src restores", function()
  reset_env()
  local lines = {
    "# Heading",
    "",
    "First paragraph with **bold** and enough words to wrap across the preview window width when it is narrow.",
    "",
    "Second paragraph line one.",
    "Second paragraph line two.",
    "",
    "```lua",
    "local function f(x)",
    "  return x + 1",
    "end",
    "```",
    "",
    "![card](pic.png)",
  }
  local src = make_md(lines, "preview_basic.md")
  local win = vim.api.nvim_get_current_win()
  local custom_opts = {
    number = true,
    relativenumber = true,
    signcolumn = "yes",
    foldcolumn = "1",
    wrap = true,
    list = true,
    cursorline = false,
    spell = true,
    winfixbuf = true,
  }
  for k, v in pairs(custom_opts) do
    pcall(vim.api.nvim_set_option_value, k, v, { win = win })
  end
  vim.fn.winrestview({ lnum = 3, col = 3, topline = 1 })
  local src_topline = vim.fn.getwininfo(win)[1].topline

  local changed = marking.preview({ image_supported = false, cell = cell })
  s.eq(changed, true, "mode changed")
  local view = mode._view()
  s.ok(view ~= nil, "view exists")
  s.eq(view.mode, "preview", "preview mode")
  s.eq(#vim.api.nvim_list_wins(), 1, "no extra window")
  s.eq(vim.api.nvim_get_current_win(), win, "same window")
  s.eq(vim.api.nvim_get_current_buf(), view.preview_buf, "window shows scratch preview buffer")
  s.ok(view.preview_buf ~= src, "preview uses a scratch buffer")
  s.ok(vim.api.nvim_buf_is_valid(src), "source buffer still alive")

  -- Window options and scratch buffer properties.
  for k, v in pairs({ number = false, relativenumber = false, signcolumn = "no", foldcolumn = "0", wrap = false, list = false, cursorline = true, spell = false, winfixbuf = false }) do
    s.eq(vim.api.nvim_get_option_value(k, { win = win }), v, "preview window option " .. k)
  end
  s.eq(vim.bo[view.preview_buf].buftype, "nofile", "buftype nofile")
  s.eq(vim.bo[view.preview_buf].bufhidden, "wipe", "bufhidden wipe")
  s.eq(vim.bo[view.preview_buf].swapfile, false, "no swapfile")
  s.eq(vim.bo[view.preview_buf].modifiable, false, "not modifiable")
  s.eq(vim.bo[view.preview_buf].readonly, true, "readonly")
  s.eq(vim.bo[view.preview_buf].filetype, "marking", "filetype marking")
  s.eq(vim.api.nvim_buf_get_name(view.preview_buf), vim.api.nvim_buf_get_name(src) .. " [Marking]", "preview buffer name")

  -- Rendered content and extmarks.
  local buf_lines = vim.api.nvim_buf_get_lines(view.preview_buf, 0, -1, false)
  s.eq(buf_lines, view.content.lines, "preview buffer holds rendered lines")
  s.ok(buf_lines[1]:find("Heading", 1, true) ~= nil, "heading rendered")
  s.eq(#vim.api.nvim_buf_get_keymap(view.preview_buf, "n"), 0, "no default keymaps in preview buffer")
  local ns = vim.api.nvim_get_namespaces()["marking_preview"]
  local marks = vim.api.nvim_buf_get_extmarks(view.preview_buf, ns, 0, -1, { details = true })
  s.ok(#marks > 0, "extmarks applied")
  local saw_h1 = false
  for _, m in ipairs(marks) do
    if m[4] and m[4].hl_group == "MarkingH1" then
      saw_h1 = true
    end
  end
  s.ok(saw_h1, "heading highlight applied")

  -- Source buffer untouched (including modified flag).
  s.eq(vim.api.nvim_buf_get_lines(src, 0, -1, false), lines, "source lines unchanged")
  s.eq(vim.bo[src].modified, true, "modified source buffer works and stays modified")
  s.ok(view.saved_src_opts ~= nil and view.saved_src_opts.number == true, "source window options saved")

  -- Cursor mapped from source line 3 (col 3) to the corresponding rendered line.
  local expected_rline = mapping.line_for_source(view.content, 3, lines)
  local cur = vim.api.nvim_win_get_cursor(win)
  s.eq(cur[1], expected_rline, "preview cursor mapped to rendered line")
  s.eq(view.anchor_source_line, 3, "anchor source line stored")
  s.eq(view.anchor_source_col, 3, "anchor source col stored")
  s.eq(view.anchor_rline, expected_rline, "anchor rendered line stored")

  -- Already in preview: no-op.
  s.eq(marking.preview(), false, "preview -> preview is a no-op")
  s.eq(mode._view(), view, "same view kept")

  -- preview -> src restores everything.
  local old_pbuf = view.preview_buf
  local restored = marking.src()
  s.eq(restored, true, "preview -> src changed")
  s.eq(mode._view(), nil, "view removed")
  s.eq(vim.api.nvim_get_current_buf(), src, "source buffer restored in window")
  s.eq(vim.api.nvim_get_current_win(), win, "same window")
  s.eq(vim.bo[old_pbuf] ~= nil and vim.api.nvim_buf_is_valid(old_pbuf), false, "scratch preview buffer wiped")
  for k, v in pairs(custom_opts) do
    s.eq(vim.api.nvim_get_option_value(k, { win = win }), v, "window option restored: " .. k)
  end
  s.eq(vim.bo[src].modified, true, "source modified flag preserved")
  s.eq(vim.api.nvim_buf_get_lines(src, 0, -1, false), lines, "source content preserved")
  local restored_cur = vim.api.nvim_win_get_cursor(win)
  s.eq(restored_cur[1], 3, "source cursor line restored exactly")
  s.eq(restored_cur[2], 3, "source cursor col restored exactly")
  s.ok(vim.fn.getwininfo(win)[1].topline >= 1, "source topline valid")
  local _ = src_topline
end)

s.test("preview switched from non-anchor cursor maps back approximately", function()
  reset_env()
  local lines = plain_lines(12)
  local src = make_md(lines, "preview_moved.md")
  local win = vim.api.nvim_get_current_win()
  vim.fn.winrestview({ lnum = 1, col = 0, topline = 1 })
  marking.preview({ image_supported = false, cell = cell })
  local view = mode._view()
  assert(view)
  -- Move the preview cursor to a later rendered line.
  local target = math.min(#view.content.lines, 6)
  vim.api.nvim_win_set_cursor(win, { target, 0 })
  local expected_source = mapping.source_for_rendered(view.content, target, #lines)
  marking.src()
  s.eq(vim.api.nvim_get_current_buf(), src, "back to source")
  s.eq(vim.api.nvim_win_get_cursor(win)[1], expected_source, "cursor mapped from rendered line")
end)

s.test("preview mode works on an empty Markdown buffer", function()
  reset_env()
  local src = make_md({}, "empty.md")
  local win = vim.api.nvim_get_current_win()
  s.eq(marking.preview({ image_supported = false, cell = cell }), true, "enters preview")
  local view = mode._view()
  s.ok(view ~= nil, "view exists")
  s.eq(vim.api.nvim_win_get_cursor(win)[1], 1, "cursor clamped to line 1")
  s.eq(marking.src(), true, "returns to source")
  s.eq(vim.api.nvim_get_current_buf(), src, "source buffer restored")
  s.eq(vim.api.nvim_buf_line_count(src), 1, "empty source buffer still valid")
end)

-- ---------------------------------------------------------------------------
-- src <-> split
-- ---------------------------------------------------------------------------

s.test("src -> split opens a right split, keeps focus, maps cursor and syncs", function()
  reset_env()
  local lines = {
    "# Sync Test",
    "",
    "Intro paragraph with **bold** text and a formula $x+1$ inline.",
    "",
    "![card](pic.png)",
    "",
  }
  for i = 1, 30 do
    lines[#lines + 1] = string.format("Paragraph %02d for scrolling and cursor alignment.", i)
    lines[#lines + 1] = ""
  end
  local src = make_md(lines, "split_basic.md")
  local src_win = vim.api.nvim_get_current_win()
  vim.wo[src_win].number = true
  vim.wo[src_win].signcolumn = "yes"
  vim.fn.winrestview({ lnum = 11, col = 4, topline = 5 })

  local loader_calls, math_calls = {}, {}
  local changed = marking.split({
    image_supported = true,
    cell = cell,
    image_loader = function(path, opts)
      loader_calls[#loader_calls + 1] = { path = path, opts = opts }
      return { png_path = fixtures .. "/sample.png", img_w = 40, img_h = 20, cols = 8, rows = 2 }
    end,
    math_fn = function(latex, display, info)
      math_calls[#math_calls + 1] = { latex = latex, display = display, max_cols = info.max_cols }
      return { cols = 5, rows = 1, png_path = fixtures .. "/sample.png", img_w = 40, img_h = 20, key = "k" }
    end,
  })
  vim.wait(20, function()
    return false
  end)
  s.eq(changed, true, "mode changed")
  local view = mode._view()
  s.ok(view ~= nil, "view exists")
  s.eq(view.mode, "split", "split mode")
  s.eq(#vim.api.nvim_list_wins(), 2, "two windows")
  s.eq(vim.api.nvim_get_current_win(), src_win, "focus stays on source window")
  s.eq(vim.api.nvim_get_current_buf(), src, "source window still shows source buffer")
  s.eq(view.source_win, src_win, "source window recorded")
  s.ok(view.preview_win ~= src_win, "separate preview window")
  s.ok(vim.api.nvim_win_is_valid(view.preview_win), "preview window valid")

  -- Geometry: preview window is to the right of source.
  local spos = vim.api.nvim_win_get_position(src_win)
  local ppos = vim.api.nvim_win_get_position(view.preview_win)
  s.ok(ppos[2] > spos[2], "preview window is to the right")
  s.eq(ppos[1], spos[1], "windows share the top row")

  -- Source window options untouched.
  s.eq(vim.wo[src_win].number, true, "source number kept")
  s.eq(vim.wo[src_win].signcolumn, "yes", "source signcolumn kept")

  -- Preview window options / buffer.
  for k, v in pairs({ number = false, relativenumber = false, signcolumn = "no", foldcolumn = "0", wrap = false, list = false, cursorline = true, spell = false, winfixbuf = false }) do
    s.eq(vim.api.nvim_get_option_value(k, { win = view.preview_win }), v, "preview split option " .. k)
  end
  local pbuf = vim.api.nvim_win_get_buf(view.preview_win)
  s.eq(pbuf, view.preview_buf, "preview window shows scratch buffer")
  s.eq(vim.bo[pbuf].buftype, "nofile", "scratch buftype")
  s.eq(vim.bo[pbuf].bufhidden, "wipe", "scratch bufhidden")
  s.eq(vim.bo[pbuf].modifiable, false, "scratch not modifiable")
  s.eq(vim.bo[pbuf].filetype, "marking", "preview filetype marking")
  s.eq(vim.api.nvim_buf_get_name(pbuf), vim.api.nvim_buf_get_name(src) .. " [Marking]", "preview split buffer name")
  s.eq(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false), view.content.lines, "preview content rendered")
  s.eq(#vim.api.nvim_buf_get_keymap(pbuf, "n"), 0, "no default keymaps in split preview buffer")
  s.eq(#vim.api.nvim_buf_get_keymap(src, "n"), 0, "source buffer has no marking keymaps")
  s.eq(#loader_calls, 1, "image loader wired")
  s.eq(loader_calls[1].path, "pic.png", "image source")
  s.eq(#math_calls >= 1, true, "math callback wired")
  s.eq(view.content.placements and #view.content.placements, 2, "inline formula + image placements")

  -- Cursor sync from source (line 11, topline 5 -> relative row 6).
  local rline = mapping.line_for_source(view.content, 11, lines)
  local pinfo = vim.fn.getwininfo(view.preview_win)[1]
  local pcursor = vim.api.nvim_win_get_cursor(view.preview_win)
  s.eq(pcursor[1], rline, "preview cursor mapped to source line")
  s.eq(view.anchor_source_line, 11, "anchor line")
  s.eq(view.anchor_source_col, 4, "anchor col")
  s.eq(view.anchor_rline, rline, "anchor rendered line")
  local expected_ptop = math.min(math.max(1, rline - (11 - 5)), math.max(1, #view.content.lines - pinfo.height + 1))
  s.eq(pinfo.topline, expected_ptop, "preview topline keeps relative screen row")

  -- Images placed with screen coordinates inside the preview window.
  s.ok(live_count() >= 1, "native images placed")
  local image_p = find_placement(view, "image")
  local math_p = find_placement(view, "math_inline")
  s.ok(image_p ~= nil, "image placement exists")
  s.ok(math_p ~= nil, "inline math placement exists")
  local orow, ocol = origin(view.preview_win)
  local topline = pinfo.topline - 1
  for _, p in ipairs(view.content.placements or {}) do
    if p._img_id then
      local rel = p.line - topline
      if rel >= 0 and rel + p.rows <= pinfo.height then
        local want = {
          row = orow + rel,
          col = ocol + p.col,
          width = p.cols,
          height = p.rows,
          zindex = 50,
        }
        s.eq(live[p._img_id] and live[p._img_id].opts, want, "placement opts for " .. p.kind)
      end
    end
  end

  -- Already splitting: no-op.
  s.eq(marking.split(), false, "split -> split is a no-op")
  s.eq(#vim.api.nvim_list_wins(), 2, "still two windows")

  -- split -> src closes preview window and keeps the source intact.
  vim.fn.winrestview({ lnum = 14, col = 2, topline = 7 })
  s.eq(marking.src(), true, "split -> src changed")
  s.eq(mode._view(), nil, "view removed")
  s.eq(#vim.api.nvim_list_wins(), 1, "split preview window closed")
  s.eq(vim.api.nvim_get_current_win(), src_win, "source window focused")
  s.eq(vim.api.nvim_get_current_buf(), src, "source buffer shown")
  s.eq(live_count(), 0, "all images deleted")
  s.eq(vim.wo[src_win].number, true, "source options still intact")
  s.eq(vim.wo[src_win].signcolumn, "yes", "source signcolumn still intact")
end)

s.test("split cursor sync follows both panes and scrolling", function()
  reset_env()
  local lines = plain_lines(80)
  local src = make_md(lines, "split_sync.md")
  local src_win = vim.api.nvim_get_current_win()
  vim.fn.winrestview({ lnum = 1, col = 0, topline = 1 })
  marking.split({ image_supported = false, cell = cell })
  local view = mode._view()
  assert(view)
  local prev_win = view.preview_win
  local rline1 = vim.api.nvim_win_get_cursor(prev_win)[1]
  s.eq(rline1, 1, "initial preview cursor at start")
  s.eq(vim.api.nvim_win_get_cursor(src_win)[1], 1, "source cursor at start")

  -- Move source cursor and trigger CursorMoved autocmd.
  vim.api.nvim_win_set_cursor(src_win, { 7, 0 })
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = src, group = view.augroup_id })
  local rline = mapping.line_for_source(view.content, 7, lines)
  s.eq(vim.api.nvim_win_get_cursor(prev_win)[1], rline, "preview follows source cursor")
  s.eq(view.anchor_source_line, 7, "anchor updated to source line")

  -- Move preview cursor and trigger CursorMoved on the preview buffer.
  vim.api.nvim_set_current_win(prev_win)
  local target_r = math.min(#view.content.lines, rline + 5)
  vim.api.nvim_win_set_cursor(prev_win, { target_r, 0 })
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = view.preview_buf, group = view.augroup_id })
  local expected_s = mapping.source_for_rendered(view.content, target_r, #lines)
  s.eq(vim.api.nvim_win_get_cursor(src_win)[1], expected_s, "source follows preview cursor")
  s.eq(vim.api.nvim_win_get_cursor(src_win)[2], 0, "mapped source col reset")
  s.eq(view.anchor_source_line, expected_s, "anchor updated from preview")
  s.eq(view.anchor_rline, target_r, "anchor rendered line updated")

  -- Anchor override: while the preview cursor stays at the anchor line, only
  -- the preview topline changes (scroll). Source keeps the anchor column.
  vim.api.nvim_win_set_cursor(src_win, { 9, 4 })
  vim.api.nvim_set_current_win(src_win)
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = src, group = view.augroup_id })
  local anchor_r = view.anchor_rline
  s.eq(view.anchor_source_col, 4, "anchor source col set from source")
  vim.api.nvim_set_current_win(prev_win)
  local pinfo = vim.fn.getwininfo(prev_win)[1]
  vim.fn.winrestview({ lnum = anchor_r, topline = math.max(1, pinfo.topline - 1), col = 0 })
  view:handle_scrolled()
  s.eq(vim.api.nvim_win_get_cursor(src_win)[1], 9, "anchor source line restored")
  s.eq(vim.api.nvim_win_get_cursor(src_win)[2], 4, "anchor source column restored when preview cursor unmoved")

  -- Scroll preview without moving cursor: source topline aligns relative row.
  vim.api.nvim_set_current_win(src_win)
  vim.fn.winrestview({ lnum = 12, col = 0, topline = 4 })
  view:sync_from_source(true)
  local ptop_before = vim.fn.getwininfo(prev_win)[1].topline
  local rel = 12 - 4
  s.ok(vim.fn.getwininfo(prev_win)[1].topline == math.max(1, view.anchor_rline - rel), "preview topline aligned")
  -- Simulate scrolling the preview down one line (cursor unchanged).
  vim.api.nvim_set_current_win(prev_win)
  vim.fn.winrestview({ lnum = view.anchor_rline, topline = ptop_before + 1, col = 0 })
  view:handle_scrolled()
  local sinfo = vim.fn.getwininfo(src_win)[1]
  local prev_line = view.anchor_rline
  local prev_top = vim.fn.getwininfo(prev_win)[1].topline
  -- Preview cursor stayed on the anchor line, so the anchor source line is used.
  local sline = view.anchor_source_line
  local expected_stop = math.max(1, sline - (prev_line - prev_top))
  s.eq(sinfo.topline, expected_stop, "source topline follows preview scroll")
  local _ = src
end)

s.test("source edits re-render split preview after debounce", function()
  reset_env()
  local lines = { "# Title", "", "Old paragraph text.", "", "![a](one.png)" }
  local src = make_md(lines, "split_edit.md")
  local src_win = vim.api.nvim_get_current_win()
  local loads = {}
  marking.split({
    image_supported = true,
    cell = cell,
    image_loader = function(path)
      loads[#loads + 1] = path
      return { png_path = fixtures .. "/sample.png", img_w = 40, img_h = 20, cols = 6, rows = 2 }
    end,
  })
  local view = mode._view()
  assert(view)
  s.eq(#loads, 1, "initial image load")
  s.ok(live_count() >= 1, "initial image placed")
  local old_first = vim.api.nvim_buf_get_lines(view.preview_buf, 0, 1, false)[1]
  s.ok(old_first:find("Title", 1, true) ~= nil, "initial preview content")

  -- Edit source: change text, add heading and a second image.
  vim.api.nvim_buf_set_lines(src, 0, 1, false, { "# Changed Heading" })
  vim.api.nvim_buf_set_lines(src, 2, 3, false, { "New paragraph text." })
  vim.api.nvim_buf_set_lines(src, #vim.api.nvim_buf_get_lines(src, 0, -1, false), -1, false, { "", "![b](two.png)" })
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = src, group = view.augroup_id })
  local ok = vim.wait(600, function()
    local first = vim.api.nvim_buf_get_lines(view.preview_buf, 0, 1, false)[1]
    return first and first:find("Changed Heading", 1, true) ~= nil
  end, 20)
  s.ok(ok, "debounced rerender updated preview buffer")
  s.eq(view.source_lines[1], "# Changed Heading", "source lines refreshed")
  s.ok(#loads == 3, "both images rendered after rerender (1 initial + 2 reloads, got " .. #loads .. ")")
  local old_img = find_placement(view, "image")
  -- Both image placements should be placed or at least live ids valid for visible ones.
  for _, p in ipairs(view.content.placements or {}) do
    if p._img_id then
      s.ok(live[p._img_id] ~= nil, "live image id valid after rerender")
    end
  end
  local _ = old_img
  s.ok(vim.api.nvim_get_current_win() == src_win, "focus unchanged by editing")
  marking.src()
end)

s.test("external file changes refresh preview when source is unmodified", function()
  reset_env()
  local src, path = make_md_file({ "# Old Title", "", "Old body text." }, "external_preview.md")
  marking.preview({ image_supported = false, cell = cell })
  local view = mode._view()
  assert(view)
  local first = vim.api.nvim_buf_get_lines(view.preview_buf, 0, 1, false)[1]
  s.ok(first:find("Old Title", 1, true) ~= nil, "old content rendered")

  vim.fn.writefile({ "# New Title", "", "New body text.", "More." }, path)
  vim.cmd.checktime(src)
  local ok = vim.wait(600, function()
    local line = vim.api.nvim_buf_get_lines(view.preview_buf, 0, 1, false)[1]
    return line and line:find("New Title", 1, true) ~= nil
  end, 20)
  s.ok(ok, "preview refreshed after external change")
  s.eq(view.source_lines[1], "# New Title", "source lines refreshed")
  s.eq(vim.bo[src].modified, false, "source buffer stays unmodified")

  -- External change notifications are ignored while the source has unsaved edits.
  vim.api.nvim_buf_set_lines(src, 0, 1, false, { "# Local Title" })
  s.eq(vim.bo[src].modified, true, "source marked modified")
  local before = vim.api.nvim_buf_get_lines(view.preview_buf, 0, -1, false)
  vim.api.nvim_exec_autocmds("FileChangedShellPost", { buffer = src, group = view.augroup_id })
  vim.wait(250, function()
    return false
  end)
  s.eq(vim.api.nvim_buf_get_lines(view.preview_buf, 0, -1, false), before, "modified source skips external refresh")
  marking.src()
end)

s.test("external file changes refresh split preview", function()
  reset_env()
  local src, path = make_md_file({ "# Old Split", "", "Old split body." }, "external_split.md")
  marking.split({ image_supported = false, cell = cell })
  local view = mode._view()
  assert(view)
  vim.fn.writefile({ "# New Split", "", "New split body." }, path)
  vim.cmd.checktime(src)
  local ok = vim.wait(600, function()
    local line = vim.api.nvim_buf_get_lines(view.preview_buf, 0, 1, false)[1]
    return line and line:find("New Split", 1, true) ~= nil
  end, 20)
  s.ok(ok, "split preview refreshed after external change")
  s.eq(view.source_lines[1], "# New Split", "split source lines refreshed")
  marking.src()
end)

-- ---------------------------------------------------------------------------
-- Mode transitions preview <-> split and split closed on non-split modes
-- ---------------------------------------------------------------------------

s.test("preview -> split restores source and opens split with mapped cursor", function()
  reset_env()
  local lines = plain_lines(12)
  local src = make_md(lines, "prev_to_split.md")
  local win = vim.api.nvim_get_current_win()
  vim.wo[win].number = true
  vim.fn.winrestview({ lnum = 6, col = 2, topline = 1 })
  marking.preview({ image_supported = false, cell = cell })
  local pview = mode._view()
  assert(pview)
  local pbuf = pview.preview_buf
  local expected_rline = pview.anchor_rline

  local changed = marking.split()
  s.eq(changed, true, "converted")
  local view = mode._view()
  s.ok(view ~= nil and view.mode == "split", "now split")
  s.eq(view.source_win, win, "source window retained")
  s.eq(#vim.api.nvim_list_wins(), 2, "one split added")
  s.eq(vim.api.nvim_get_current_win(), win, "focus on source window")
  s.eq(vim.api.nvim_get_current_buf(), src, "source buffer restored")
  s.eq(vim.wo[win].number, true, "source window options restored before split")
  s.eq(vim.api.nvim_buf_is_valid(pbuf), false, "old preview scratch buffer wiped")
  s.eq(vim.api.nvim_win_get_cursor(win)[1], 6, "source cursor mapped back to source line")
  s.eq(vim.api.nvim_win_get_cursor(win)[2], 2, "source cursor col restored")
  s.eq(vim.api.nvim_win_get_cursor(view.preview_win)[1], mapping.line_for_source(view.content, 6, lines), "new split preview cursor mapped")
  local _ = expected_rline
  s.eq(view.anchor_source_line, 6, "anchor source line kept")

  -- split -> preview closes the split window even when invoked from preview pane.
  vim.api.nvim_set_current_win(view.preview_win)
  local skip = 3
  local target_r = math.min(#view.content.lines, view.anchor_rline + skip)
  vim.api.nvim_win_set_cursor(view.preview_win, { target_r, 0 })
  local expected_src = mapping.source_for_rendered(view.content, target_r, #lines)
  local old_pwin = view.preview_win
  local old_pbuf = view.preview_buf
  local converted = marking.preview()
  s.eq(converted, true, "split -> preview changed")
  local pv2 = mode._view()
  s.ok(pv2 ~= nil and pv2.mode == "preview", "now preview")
  s.eq(#vim.api.nvim_list_wins(), 1, "split window closed")
  s.ok(not vim.api.nvim_win_is_valid(old_pwin), "old split window invalid")
  s.eq(vim.api.nvim_buf_is_valid(old_pbuf), false, "old split scratch buffer wiped")
  s.eq(vim.api.nvim_get_current_win(), win, "preview shown in source window")
  s.eq(vim.api.nvim_get_current_buf(), pv2.preview_buf, "preview buffer shown")
  s.eq(vim.wo[win].number, false, "preview options applied")
  local expected_new_r = mapping.line_for_source(pv2.content, expected_src, lines)
  s.eq(vim.api.nvim_win_get_cursor(win)[1], expected_new_r, "cursor mapped into converted preview")
  s.eq(pv2.anchor_source_line, expected_src, "anchor source line from preview pane")
  s.eq(marking.src(), true, "back to src")
  s.eq(vim.api.nvim_get_current_buf(), src, "source buffer back")
  s.eq(vim.wo[win].number, true, "window options restored again")
  local _ = old_pwin
end)

s.test("split -> preview from source pane and split -> src from preview pane", function()
  reset_env()
  local lines = plain_lines(14)
  local src = make_md(lines, "split_panes.md")
  local win = vim.api.nvim_get_current_win()
  vim.fn.winrestview({ lnum = 5, col = 3, topline = 1 })
  marking.split({ image_supported = false, cell = cell })
  local view = mode._view()
  assert(view)
  local pwin = view.preview_win

  -- From source pane: split -> preview.
  s.eq(vim.api.nvim_get_current_win(), win, "source pane focused")
  s.eq(marking.preview(), true, "split -> preview from source pane")
  local pv = mode._view()
  s.ok(pv ~= nil and pv.mode == "preview", "preview mode")
  s.eq(#vim.api.nvim_list_wins(), 1, "split closed")
  s.eq(vim.api.nvim_get_current_buf(), pv.preview_buf, "preview shown")
  s.eq(pv.anchor_source_line, 5, "source cursor line kept as anchor")
  s.eq(pv.anchor_source_col, 3, "source cursor col kept as anchor")

  -- Back to split, then invoke src from the preview pane.
  s.eq(marking.split(), true, "preview -> split again")
  local v2 = mode._view()
  assert(v2 and v2.mode == "split")
  vim.api.nvim_set_current_win(v2.preview_win)
  local rtarget = math.min(#v2.content.lines, v2.anchor_rline + 4)
  vim.api.nvim_win_set_cursor(v2.preview_win, { rtarget, 0 })
  local expected_src = mapping.source_for_rendered(v2.content, rtarget, #lines)
  s.eq(marking.src(), true, "split -> src from preview pane")
  s.eq(mode._view(), nil, "view removed")
  s.eq(#vim.api.nvim_list_wins(), 1, "preview split window closed")
  s.eq(vim.api.nvim_get_current_win(), win, "focus returns to source window")
  s.eq(vim.api.nvim_get_current_buf(), src, "source buffer shown")
  s.eq(vim.api.nvim_win_get_cursor(win)[1], expected_src, "cursor mapped from preview pane to source")
  local _ = pwin
end)

s.test("non-split mode transitions close the split preview window", function()
  reset_env()
  local lines = plain_lines(8)
  local src = make_md(lines, "close_split.md")
  local win = vim.api.nvim_get_current_win()
  marking.split({ image_supported = false, cell = cell })
  local view = mode._view()
  assert(view)
  local pwin = view.preview_win
  s.eq(#vim.api.nvim_list_wins(), 2, "split open")
  -- preview() from split closes the split window and converts source window.
  s.eq(marking.preview(), true, "switch to preview")
  s.ok(not vim.api.nvim_win_is_valid(pwin), "split window closed when switching to preview")
  s.eq(#vim.api.nvim_list_wins(), 1, "only source window left")
  s.eq(mode._view().mode, "preview", "preview mode active")
  -- preview -> src, then split again, then split -> src closes split window.
  marking.src()
  marking.split({ image_supported = false, cell = cell })
  local v2 = mode._view()
  assert(v2)
  local pwin2 = v2.preview_win
  s.eq(#vim.api.nvim_list_wins(), 2, "split reopened")
  s.eq(marking.src(), true, "split -> src")
  s.ok(not vim.api.nvim_win_is_valid(pwin2), "split window closed when switching to src")
  s.eq(#vim.api.nvim_list_wins(), 1, "single window")
  s.eq(vim.api.nvim_get_current_win(), win, "focus source window")
  s.eq(vim.api.nvim_get_current_buf(), src, "source buffer")
end)

-- ---------------------------------------------------------------------------
-- External closes / cleanup
-- ---------------------------------------------------------------------------

s.test("closing preview window externally cleans up split view", function()
  reset_env()
  local src = make_md({ "![card](pic.png)" }, "ext_prev_close.md")
  marking.split({
    image_supported = true,
    cell = cell,
    image_loader = img_loader(6, 2),
  })
  local view = mode._view()
  assert(view)
  s.ok(live_count() >= 1, "image placed")
  local src_win = view.source_win
  vim.api.nvim_win_close(view.preview_win, true)
  vim.wait(50, function()
    return mode._view() == nil
  end)
  s.eq(mode._view(), nil, "view cleaned after preview window closed")
  s.eq(#mode._views, 0, "view registry empty")
  s.eq(live_count(), 0, "images deleted")
  s.ok(vim.api.nvim_win_is_valid(src_win), "source window still valid")
  s.eq(vim.api.nvim_win_get_buf(src_win), src, "source buffer still shown")
end)

s.test("closing source window externally closes split preview and cleans up", function()
  reset_env()
  local src = make_md({ "![card](pic.png)" }, "ext_src_close.md")
  local src_win = vim.api.nvim_get_current_win()
  marking.split({
    image_supported = true,
    cell = cell,
    image_loader = img_loader(6, 2),
  })
  local view = mode._view()
  assert(view)
  local pwin = view.preview_win
  -- Add a third, unrelated window so nvim can close the source window.
  local other_win = vim.api.nvim_open_win(vim.api.nvim_create_buf(true, false), false, {
    split = "left",
    win = src_win,
  })
  s.eq(#vim.api.nvim_list_wins(), 3, "source, preview and other window open")
  vim.api.nvim_win_close(src_win, true)
  local ok = vim.wait(500, function()
    return mode._view_for_source(src) == nil and not vim.api.nvim_win_is_valid(pwin)
  end, 20)
  s.ok(ok, "view destroyed and preview window closed after source window closes")
  s.eq(live_count(), 0, "images cleaned up")
  s.ok(vim.api.nvim_win_is_valid(other_win), "unrelated window unaffected")
  if vim.api.nvim_win_is_valid(other_win) then
    vim.api.nvim_set_current_win(other_win)
    pcall(vim.api.nvim_win_close, other_win, true)
  end
end)

s.test("preview window closed externally in preview mode cleans up", function()
  reset_env()
  local src = make_md({ "# Title", "![card](pic.png)" }, "ext_previewmode_close.md")
  local win = vim.api.nvim_get_current_win()
  marking.preview({
    image_supported = true,
    cell = cell,
    image_loader = img_loader(6, 2),
  })
  local view = mode._view()
  assert(view)
  -- Add another window so closing the preview window leaves nvim with a window.
  local other = vim.api.nvim_open_win(vim.api.nvim_create_buf(true, false), false, {
    split = "right",
    win = win,
  })
  s.ok(live_count() >= 1, "image placed")
  vim.api.nvim_win_close(win, true)
  vim.wait(500, function()
    return next(mode._views) == nil
  end, 20)
  s.eq(mode._view(), nil, "view cleaned after window close")
  s.eq(#mode._views, 0, "registry empty")
  s.eq(live_count(), 0, "images cleaned up")
  s.ok(vim.api.nvim_buf_is_valid(src), "source buffer survives window close")
  if vim.api.nvim_win_is_valid(other) then
    vim.api.nvim_set_current_win(other)
    pcall(vim.api.nvim_win_close, other, true)
  end
end)

s.test("wiping the source buffer cleans up its view", function()
  reset_env()
  local src = make_md({ "![card](pic.png)" }, "wipe_source.md")
  marking.split({
    image_supported = true,
    cell = cell,
    image_loader = img_loader(6, 2),
  })
  local view = mode._view()
  assert(view)
  local pwin = view.preview_win
  local pbuf = view.preview_buf
  vim.api.nvim_buf_delete(src, { force = true })
  local ok = vim.wait(500, function()
    return mode._views[src] == nil
  end, 20)
  s.ok(ok, "view destroyed after source buffer wipe")
  s.eq(live_count(), 0, "images cleaned up")
  -- Deleting the source buffer also closes its window; the preview window is
  -- then the last window and cannot be closed, so it must be handed back to a
  -- normal buffer instead of showing the scratch preview.
  if vim.api.nvim_win_is_valid(pwin) then
    s.ok(vim.api.nvim_win_get_buf(pwin) ~= pbuf, "preview scratch removed from surviving window")
    s.eq(vim.bo[vim.api.nvim_win_get_buf(pwin)].filetype, "", "normal fallback buffer in window")
    s.eq(vim.bo[vim.api.nvim_win_get_buf(pwin)].buftype, "", "fallback buffer is a normal buffer")
    s.eq(vim.wo[pwin].number, true, "normal window options restored")
  end
  s.eq(vim.api.nvim_buf_is_valid(pbuf), false, "scratch preview buffer wiped")
end)

s.test("wiping source buffer in preview mode hands window back to a normal buffer", function()
  reset_env()
  local src = make_md({ "# Title", "![card](pic.png)" }, "wipe_source_preview.md")
  local win = vim.api.nvim_get_current_win()
  vim.wo[win].number = true
  marking.preview({
    image_supported = true,
    cell = cell,
    image_loader = img_loader(6, 2),
  })
  local view = mode._view()
  assert(view)
  local pbuf = view.preview_buf
  -- Add another normal window first so wiping keeps the layout deterministic.
  local other = vim.api.nvim_open_win(vim.api.nvim_create_buf(true, false), false, {
    split = "left",
    win = win,
  })
  vim.api.nvim_buf_delete(src, { force = true })
  local ok = vim.wait(500, function()
    return mode._views[src] == nil
  end, 20)
  s.ok(ok, "view destroyed after wiping hidden source buffer")
  s.eq(live_count(), 0, "images cleaned up")
  s.ok(vim.api.nvim_win_is_valid(win), "preview window still valid")
  if vim.api.nvim_win_is_valid(win) then
    s.ok(vim.api.nvim_win_get_buf(win) ~= pbuf, "scratch removed from window")
    s.eq(vim.wo[win].number, true, "original window option restored")
  end
  s.eq(vim.api.nvim_buf_is_valid(pbuf), false, "scratch buffer wiped")
  if vim.api.nvim_win_is_valid(other) then
    vim.api.nvim_set_current_win(other)
    pcall(vim.api.nvim_win_close, other, true)
  end
end)

-- ---------------------------------------------------------------------------
-- Images / fallback / resize / tabs
-- ---------------------------------------------------------------------------

s.test("unsupported images and failed loads fall back cleanly", function()
  reset_env()
  local fallback_src = make_md({
    "Value $x+1$ end.",
    "",
    "![card](pic.png)",
    "",
    "$$",
    "a+b",
    "$$",
  }, "fallback.md")
  local loader_called, math_called = false, false
  marking.preview({
    image_supported = false,
    cell = cell,
    image_loader = function()
      loader_called = true
      return { png_path = fixtures .. "/sample.png", img_w = 40, img_h = 20, cols = 6, rows = 2 }
    end,
    math_fn = function()
      math_called = true
      return { cols = 4, rows = 1, png_path = "x" }
    end,
  })
  local view = mode._view()
  assert(view)
  s.eq(#(view.content.placements or {}), 0, "no placements in fallback")
  s.eq(live_count(), 0, "no native images")
  s.eq(loader_called, false, "loader not called")
  s.eq(math_called, false, "math callback not called")
  local lines = vim.api.nvim_buf_get_lines(view.preview_buf, 0, -1, false)
  s.ok(lines[1]:find("Value x+1 end.", 1, true) ~= nil, "inline math falls back to text")
  local card_idx, card_line = helper.find_line(view.content, "card")
  s.ok(card_idx ~= nil and not card_line:find("pic.png", 1, true), "image falls back to header")
  s.ok(helper.has_hl(helper.line_hls(view.content, card_idx), { hl = "Underlined" }), "fallback header underlined")
  local math_idx, math_line = helper.find_line(view.content, "a+b")
  s.ok(math_idx ~= nil and math_line == "  a+b", "block math falls back to TeX source")
  s.ok(helper.has_hl(helper.line_hls(view.content, math_idx), { hl = "MarkingMath" }), "fallback math highlighted")
  marking.src()
  s.eq(vim.api.nvim_get_current_buf(), fallback_src, "source restored")

  -- Image load error in split mode renders an error line without placement.
  reset_env()
  make_md({ "![bad](missing.png)" }, "badimg.md")
  marking.split({
    image_supported = true,
    cell = cell,
    image_loader = function()
      return nil, "boom"
    end,
  })
  local v2 = mode._view()
  assert(v2)
  s.eq(#(v2.content.placements or {}), 0, "no placement on load error")
  s.eq(live_count(), 0, "no native image set")
  local slines = vim.api.nvim_buf_get_lines(v2.preview_buf, 0, -1, false)
  s.ok(slines[2]:find("Failed to load image (boom)", 1, true) ~= nil, "error line rendered: " .. tostring(slines[2]))
  marking.src()
end)

s.test("split width is detected once at init and re-synced on re-split", function()
  reset_env()
  local long = {}
  for i = 1, 6 do
    long[#long + 1] = string.format("Line %02d with quite a lot of words so that narrow windows need wrapping.", i)
  end
  make_md(long, "resize.md")
  marking.split({ image_supported = false, cell = cell })
  local view = mode._view()
  assert(view)
  local pinfo = vim.fn.getwininfo(view.preview_win)[1]
  local expected_w = math.max(10, (pinfo.width or 0) - (pinfo.textoff or 0))
  s.eq(view.render_width, expected_w, "split render width matches preview pane text width")
  local old_width = view.render_width
  local old_lines = vim.deepcopy(view.content.lines)

  vim.o.columns = 80
  vim.api.nvim_exec_autocmds("VimResized", { group = view.augroup_id })
  vim.wait(300, function()
    return false
  end)
  s.eq(view.render_width, old_width, "resize alone does not re-detect split width")
  s.eq(view.content.lines, old_lines, "resize alone does not re-render split")

  s.eq(marking.split(), false, "re-split does not change mode")
  local pinfo_after = vim.fn.getwininfo(view.preview_win)[1]
  local expected_after = math.max(10, (pinfo_after.width or 0) - (pinfo_after.textoff or 0))
  s.eq(view.render_width, expected_after, "re-split re-detects preview pane text width")
  s.ok(view.render_width < old_width, "render width shrank with columns")
  s.eq(vim.api.nvim_buf_get_lines(view.preview_buf, 0, -1, false), view.content.lines, "preview buffer refreshed")
  marking.src()
end)

s.test("preview width is detected once at init and re-synced on re-preview", function()
  reset_env()
  local long = {}
  for i = 1, 6 do
    long[#long + 1] = string.format("Line %02d with quite a lot of words so that narrow windows need wrapping.", i)
  end
  make_md(long, "resize_preview.md")
  local win = vim.api.nvim_get_current_win()
  marking.preview({ image_supported = false, cell = cell })
  local pv = mode._view()
  assert(pv)
  local info = vim.fn.getwininfo(win)[1]
  local expected_w = math.max(10, (info.width or 0) - (info.textoff or 0))
  s.eq(pv.render_width, expected_w, "preview render width matches current window text width")
  s.ok(pv.render_width > 80, "preview width is not capped at 80")
  local old_w = pv.render_width
  local old_lines = vim.deepcopy(pv.content.lines)

  vim.o.columns = 70
  vim.api.nvim_exec_autocmds("VimResized", { group = pv.augroup_id })
  vim.wait(300, function()
    return false
  end)
  s.eq(pv.render_width, old_w, "resize alone does not re-detect preview width")
  s.eq(pv.content.lines, old_lines, "resize alone does not re-render preview")

  s.eq(marking.preview(), false, "re-preview does not change mode")
  local info_after = vim.fn.getwininfo(win)[1]
  local expected_after = math.max(10, (info_after.width or 0) - (info_after.textoff or 0))
  s.eq(pv.render_width, expected_after, "re-preview re-detects current window text width")
  s.ok(pv.render_width < old_w, "render width shrank with columns")
  s.eq(vim.api.nvim_buf_get_lines(pv.preview_buf, 0, -1, false), pv.content.lines, "preview buffer refreshed")
  marking.src()
end)

s.test("images hide in inactive tabs and return in active tab", function()
  reset_env()
  local lines = { "# Tab", "", "![card](pic.png)", "", "Body." }
  make_md(lines, "tabs.md")
  marking.split({
    image_supported = true,
    cell = cell,
    image_loader = img_loader(6, 2),
  })
  local view = mode._view()
  assert(view)
  vim.wait(20, function()
    return false
  end)
  s.ok(live_count() >= 1, "image placed in active tab")
  vim.cmd("tabnew")
  vim.bo.filetype = "text"
  view:place()
  s.eq(live_count(), 0, "images hidden when preview tab is inactive")
  vim.cmd("tabprevious")
  view:place()
  s.ok(live_count() >= 1, "images restored when returning to preview tab")
  marking.src()
end)

s.test("split reveals offscreen image placements as the preview scrolls", function()
  reset_env()
  local lines = { "![top](pic.png)" }
  for i = 1, 45 do
    lines[#lines + 1] = ""
    lines[#lines + 1] = string.format("Filler paragraph %02d.", i)
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "![bottom](pic.png)"
  make_md(lines, "scroll_images.md")
  local src_win = vim.api.nvim_get_current_win()
  vim.fn.winrestview({ lnum = 1, col = 0, topline = 1 })
  marking.split({
    image_supported = true,
    cell = cell,
    image_loader = img_loader(6, 2),
  })
  local view = mode._view()
  assert(view)
  vim.wait(20, function()
    return false
  end)
  local top_p = view.content.placements[1]
  local bottom_p = view.content.placements[#view.content.placements]
  s.eq(#view.content.placements, 2, "two images in content")
  if top_p then
    s.ok(top_p._img_id ~= nil, "top image placed initially")
  end
  if bottom_p then
    s.eq(bottom_p._img_id, nil, "bottom image hidden while offscreen")
  end
  local pwin = view.preview_win
  local pinfo = vim.fn.getwininfo(pwin)[1]
  local nlines = #view.content.lines
  -- Scroll preview so the bottom image header sits at the top of the viewport.
  vim.api.nvim_win_call(pwin, function()
    vim.fn.winrestview({ lnum = math.min(nlines, bottom_p.line + 1), topline = math.max(1, math.min(bottom_p.line, nlines - pinfo.height + 1)), col = 0 })
  end)
  view:sync_from_preview(true)
  view:place()
  if top_p then
    s.eq(top_p._img_id, nil, "top image hidden after scrolling down")
  end
  if bottom_p then
    s.ok(bottom_p._img_id ~= nil, "bottom image placed after scrolling into view")
  end
  s.eq(live_count(), 1, "exactly one image visible at a time")
  local live_bottom = bottom_p and bottom_p._img_id and live[bottom_p._img_id] or nil
  if live_bottom then
    local wi = vim.fn.getwininfo(pwin)[1]
    local orow, ocol = origin(pwin)
    s.eq(live_bottom.opts.row, orow + (bottom_p.line - (wi.topline - 1)), "bottom image screen row")
    s.eq(live_bottom.opts.col, ocol + bottom_p.col, "bottom image screen col")
  end
  marking.src()
  s.eq(live_count(), 0, "images cleaned up on exit")
end)

-- ---------------------------------------------------------------------------
-- setup / API
-- ---------------------------------------------------------------------------

s.test("setup applies configuration and highlights; install_formula_deps is exposed", function()
  reset_env()
  local cfg = marking.setup({ max_width = 60, indent = "    " })
  s.eq(cfg.max_width, 60, "setup returns merged config")
  s.eq(config.get().indent, "    ", "config stored")
  local hl = vim.api.nvim_get_hl(0, { name = "MarkingH1", link = false })
  s.ok(hl ~= nil, "heading highlight defined")
  local alert = vim.api.nvim_get_hl(0, { name = "MarkingAlertNote", link = false })
  s.ok(alert.fg ~= nil and alert.bold == true, "alert highlight has fg and bold")
  s.eq(type(marking.install_formula_deps), "function", "install_formula_deps exposed")
  s.eq(type(formula.install_deps), "function", "formula install_deps exposed")
  reset_env()
end)

-- Final cleanup.
pcall(mode._cleanup_all)
vim.ui.img = original_img
vim.notify = orig_notify
vim.notify_once = orig_notify_once
vim.fn.delete(tmp_root, "rf")
s.finish()
