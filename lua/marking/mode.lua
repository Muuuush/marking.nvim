--- Three-mode Markdown view manager:
---   src     — plain source buffer (no rendering)
---   preview — rendered content replaces the source buffer in its window
---   split   — source on the left, synced rendered preview on the right
---
--- Preview content lives in scratch buffers; the source buffer is never
--- modified. Switching modes keeps the cursor at the corresponding position.
local code = require("marking.code")
local config = require("marking.config")
local formula = require("marking.formula")
local mapping = require("marking.mapping")
local renderer = require("marking.renderer")
local terminal = require("marking.terminal")
local util = require("marking.util")

local M = {}

local NS = vim.api.nvim_create_namespace("marking_preview")
local RERENDER_DELAY = 120

local views = {} -- source_buf -> view
local by_preview_buf = {} -- preview scratch buf -> view
local by_preview_win = {} -- preview window -> view
local next_view_id = 0
local globals_installed = false

local WIN_OPT_KEYS = {
  "number",
  "relativenumber",
  "signcolumn",
  "foldcolumn",
  "wrap",
  "list",
  "cursorline",
  "spell",
  "winfixbuf",
}

local PREVIEW_WIN_OPTS = {
  number = false,
  relativenumber = false,
  signcolumn = "no",
  foldcolumn = "0",
  wrap = false,
  list = false,
  cursorline = true,
  spell = false,
  winfixbuf = false,
}

local destroy_view -- forward declaration

-- ---------------------------------------------------------------------------
-- Small helpers
-- ---------------------------------------------------------------------------

local function is_markdown_buf(buf)
  return vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype == "markdown"
end

local function save_win_opts(win)
  local out = {}
  for _, key in ipairs(WIN_OPT_KEYS) do
    local ok, value = pcall(vim.api.nvim_get_option_value, key, { win = win })
    if ok then
      out[key] = value
    end
  end
  return out
end

local function apply_win_opts(win, opts)
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return
  end
  for key, value in pairs(opts or {}) do
    pcall(vim.api.nvim_set_option_value, key, value, { win = win })
  end
end

local function set_win_buf(win, buf)
  local old_hidden = vim.o.hidden
  local ok, err = pcall(function()
    if not old_hidden then
      vim.o.hidden = true
    end
    vim.api.nvim_win_set_buf(win, buf)
  end)
  if not old_hidden then
    vim.o.hidden = old_hidden
  end
  if not ok then
    error(err)
  end
end

local function win_state(win)
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return nil
  end
  local cursor = vim.api.nvim_win_get_cursor(win)
  local info = vim.fn.getwininfo(win)[1]
  return {
    lnum = cursor[1],
    col = cursor[2],
    topline = info and info.topline or 1,
    height = info and info.height or 1,
    width = info and info.width or 80,
    textoff = info and (info.textoff or 0) or 0,
  }
end

local function set_view(win, lnum, topline, col)
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return
  end
  local buf = vim.api.nvim_win_get_buf(win)
  local max_line = math.max(1, vim.api.nvim_buf_line_count(buf))
  lnum = math.max(1, math.min(lnum or 1, max_line))
  topline = math.max(1, math.min(topline or 1, max_line))
  local info = vim.fn.getwininfo(win)[1]
  local height = info and info.height or 1
  topline = math.min(topline, math.max(1, max_line - height + 1))
  vim.api.nvim_win_call(win, function()
    vim.fn.winrestview({
      lnum = lnum,
      col = math.max(0, col or 0),
      topline = topline,
      topfill = 0,
      leftcol = 0,
      skipcol = 0,
    })
  end)
end

local function source_buf_dir(buf)
  local name = vim.api.nvim_buf_get_name(buf)
  if name == nil or name == "" then
    return vim.fn.getcwd()
  end
  local dir = vim.fn.fnamemodify(name, ":p:h")
  if dir == "" then
    return vim.fn.getcwd()
  end
  return dir
end

-- ---------------------------------------------------------------------------
-- Highlight / extmark application
-- ---------------------------------------------------------------------------

---@param buf integer
---@param ns integer
---@param content table
local function apply_content(buf, ns, content)
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local was_modifiable = vim.bo[buf].modifiable
  local was_readonly = vim.bo[buf].readonly
  if not was_modifiable then
    vim.bo[buf].modifiable = true
  end
  if was_readonly then
    vim.bo[buf].readonly = false
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, content.lines or {})
  for _, entry in ipairs(content.highlights or {}) do
    local line_text = content.lines[entry.line + 1]
    if line_text then
      for _, g in ipairs(entry.groups or {}) do
        local s = math.max(0, math.min(g.col or 0, #line_text))
        local e = g.end_col
        if e == nil or e == -1 or e > #line_text then
          e = #line_text
        end
        e = math.max(s, e)
        local opts = { end_col = e, hl_group = g.hl }
        if g.hl_eol then
          opts.hl_eol = true
        end
        pcall(vim.api.nvim_buf_set_extmark, buf, ns, entry.line, s, opts)
      end
    end
  end
  for _, link in ipairs(content.links or {}) do
    local line_text = content.lines[link.line + 1]
    if line_text then
      local s = math.max(0, math.min(link.col_start, #line_text))
      local e = math.max(s, math.min(link.col_end, #line_text))
      if e > s and link.url and link.url ~= "" then
        local hl
        if link.url:match("^#") then
          hl = "MarkingLinkAnchor"
        elseif link.url:match("^obsidian://") then
          hl = "MarkingLinkObsidian"
        else
          hl = "Underlined"
        end
        pcall(vim.api.nvim_buf_set_extmark, buf, ns, link.line, s, {
          end_col = e,
          hl_group = hl,
          url = link.url,
        })
      end
    end
  end
  code.apply(buf, ns, content)
  if not was_modifiable then
    vim.bo[buf].modifiable = false
  end
  if was_readonly then
    vim.bo[buf].readonly = true
  end
end

-- ---------------------------------------------------------------------------
-- View class
-- ---------------------------------------------------------------------------

local View = {}
View.__index = View

local function register_view(view)
  views[view.source_buf] = view
  if view.preview_buf and vim.api.nvim_buf_is_valid(view.preview_buf) then
    by_preview_buf[view.preview_buf] = view
  end
  if view.preview_win then
    by_preview_win[view.preview_win] = view
  end
end

local function unregister_view(view)
  if view.source_buf and views[view.source_buf] == view then
    views[view.source_buf] = nil
  end
  if view.preview_buf and by_preview_buf[view.preview_buf] == view then
    by_preview_buf[view.preview_buf] = nil
  end
  if view.preview_win and by_preview_win[view.preview_win] == view then
    by_preview_win[view.preview_win] = nil
  end
end

local function make_view(source_buf, opts)
  next_view_id = next_view_id + 1
  return setmetatable({
    id = next_view_id,
    source_buf = source_buf,
    opts = vim.deepcopy(opts or {}),
    closed = false,
    content = { lines = {}, highlights = {}, links = {}, placements = {}, source_line_map = {} },
    source_lines = {},
    render_width = 80,
  }, View)
end

function View:compute_render_width(win)
  local info = vim.fn.getwininfo(win)[1]
  local text_w = info and ((info.width or 80) - (info.textoff or 0)) or 80
  return math.max(10, text_w)
end

--- Render the current source buffer at `self.render_width`.
function View:render()
  local cfg = config.get()
  local images_supported
  if self.opts.image_supported ~= nil then
    images_supported = self.opts.image_supported
  else
    images_supported = terminal.supported()
  end
  local cell = self.opts.cell or terminal.cell_size()

  local math_fn
  if self.opts.math_fn ~= nil then
    if images_supported then
      math_fn = self.opts.math_fn
    end
  elseif images_supported and cfg.formula and cfg.formula.enabled ~= false and formula.available() then
    math_fn = function(latex, display, info)
      return formula.render(latex, {
        display = display,
        cell = cell,
        max_cols = info and info.max_cols or nil,
      })
    end
  end

  local source_lines = vim.api.nvim_buf_get_lines(self.source_buf, 0, -1, false)
  for idx, line in ipairs(source_lines) do
    if line:find("[\1\2]") then
      source_lines[idx] = line:gsub("[\1\2]", "")
    end
  end
  self.source_lines = source_lines

  local content = renderer.render(source_lines, {
    max_width = self.render_width,
    indent = cfg.indent,
    buf_dir = source_buf_dir(self.source_buf),
    images_enabled = images_supported,
    image_loader = self.opts.image_loader,
    image_max_rows = cfg.max_image_rows,
    math = math_fn,
    cell = cell,
  })
  self.content = content
  self.images_supported = images_supported
  self.cell = cell
  return content
end

function View:delete_images()
  local api = vim.ui and vim.ui.img
  if api and type(api.del) == "function" then
    for _, p in ipairs((self.content and self.content.placements) or {}) do
      if p._img_id then
        pcall(api.del, p._img_id)
        p._img_id = nil
      end
    end
  end
end

--- Reposition all visible image/formula placements through vim.ui.img.
function View:place()
  if self.closed or not self.images_supported then
    return
  end
  local win = self.preview_win
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return
  end
  local api = vim.ui and vim.ui.img
  if not (api and type(api.set) == "function" and type(api.del) == "function") then
    return
  end

  -- Images are screen overlays: hide them whenever the preview window is not
  -- in the active tabpage.
  if vim.api.nvim_win_get_tabpage(win) ~= vim.api.nvim_get_current_tabpage() then
    self:delete_images()
    return
  end

  local wininfo = vim.fn.getwininfo(win)[1]
  if not wininfo then
    return
  end
  local pos = vim.api.nvim_win_get_position(win)
  local origin_row = wininfo.winrow or (pos[1] + 1)
  local origin_col = (wininfo.wincol or (pos[2] + 1)) + (wininfo.textoff or 0)
  local topline = wininfo.topline - 1
  local win_h = wininfo.height
  local win_w = (wininfo.width or 0) - (wininfo.textoff or 0)
  local cfg = config.get()
  local zindex = cfg.zindex or 50

  for _, p in ipairs(self.content.placements or {}) do
    local rel = p.line - topline
    local visible = rel >= 0
      and (rel + p.rows) <= win_h
      and p.col >= 0
      and (p.col + p.cols) <= win_w
      and not p._failed
    if visible then
      local bytes = p._bytes
      if not bytes then
        bytes = util.read_file(p.png_path)
        p._bytes = bytes
      end
      if not bytes then
        p._failed = true
      else
        local img_opts = {
          row = origin_row + rel,
          col = origin_col + p.col,
          width = p.cols,
          height = p.rows,
          zindex = zindex,
        }
        local ok, id_or_err
        if p._img_id then
          ok, id_or_err = pcall(api.set, p._img_id, img_opts)
          if not ok then
            p._img_id = nil
          end
        end
        if not p._img_id then
          ok, id_or_err = pcall(api.set, bytes, img_opts)
          if ok and type(id_or_err) == "number" then
            p._img_id = id_or_err
          elseif not ok then
            vim.notify_once("marking: vim.ui.img.set failed: " .. tostring(id_or_err), vim.log.levels.WARN)
            p._failed = true
          elseif ok then
            p._failed = true
          end
        end
      end
    elseif p._img_id then
      pcall(api.del, p._img_id)
      p._img_id = nil
    end
  end
end

function View:schedule_place()
  if self.closed or self._place_scheduled then
    return
  end
  self._place_scheduled = true
  vim.schedule(function()
    self._place_scheduled = false
    if not self.closed then
      self:place()
    end
  end)
end

--- Put the preview cursor at the rendered line matching a source position and
--- remember the anchor so switching back restores the exact source cursor.
function View:enter_preview_cursor(src_lnum, src_col, src_topline, rel_override)
  local rline = mapping.line_for_source(self.content, src_lnum, self.source_lines)
  local rel = rel_override
  if rel == nil then
    rel = src_lnum - (src_topline or src_lnum)
  end
  local info = vim.fn.getwininfo(self.preview_win)[1]
  local height = info and info.height or 1
  local nlines = math.max(1, #(self.content.lines or {}))
  local ptop = math.max(1, rline - rel)
  ptop = math.min(ptop, math.max(1, nlines - height + 1))
  set_view(self.preview_win, rline, ptop, 0)
  self.anchor_source_line = src_lnum
  self.anchor_source_col = src_col or 0
  self.anchor_rline = rline
  self.source_snap = win_state(self.source_win)
  local pv = win_state(self.preview_win)
  self.preview_snap = pv and { lnum = pv.lnum, topline = pv.topline } or nil
end

--- Restore the source buffer and saved window options in the preview window.
function View:restore_source_window(sline, col, rel)
  local win = self.source_win
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return
  end
  if self.source_buf and vim.api.nvim_buf_is_valid(self.source_buf) then
    if vim.api.nvim_win_get_buf(win) ~= self.source_buf then
      pcall(set_win_buf, win, self.source_buf)
    end
  end
  if self.saved_src_opts then
    apply_win_opts(win, self.saved_src_opts)
    self.saved_src_opts = nil
  end
  if sline and self.source_buf and vim.api.nvim_buf_is_valid(self.source_buf) then
    local info = vim.fn.getwininfo(win)[1]
    local h = info and info.height or 1
    local nsrc = math.max(1, vim.api.nvim_buf_line_count(self.source_buf))
    local s = math.max(1, math.min(sline, nsrc))
    local stop = math.min(math.max(1, s - (rel or 0)), math.max(1, nsrc - h + 1))
    set_view(win, s, stop, col or 0)
  end
end

-- ---------------------------------------------------------------------------
-- Split-mode synchronization
-- ---------------------------------------------------------------------------

function View:sync_from_source(force)
  if self.closed or self.mode ~= "split" or self.syncing or self.split_pending then
    return
  end
  local src = win_state(self.source_win)
  local prev = win_state(self.preview_win)
  if not src or not prev then
    return
  end
  self.syncing = true
  local rline = mapping.line_for_source(self.content, src.lnum, self.source_lines)
  local rel = src.lnum - src.topline
  local pinfo = vim.fn.getwininfo(self.preview_win)[1]
  local h = pinfo and pinfo.height or 1
  local nlines = math.max(1, #(self.content.lines or {}))
  local ptop = math.min(math.max(1, rline - rel), math.max(1, nlines - h + 1))
  set_view(self.preview_win, rline, ptop, 0)
  self.anchor_source_line = src.lnum
  self.anchor_source_col = src.col or 0
  self.anchor_rline = rline
  self.source_snap = { lnum = src.lnum, topline = src.topline }
  local pv = win_state(self.preview_win)
  self.preview_snap = pv and { lnum = pv.lnum, topline = pv.topline } or nil
  self.syncing = false
  self:schedule_place()
end

function View:sync_from_preview(force)
  if self.closed or self.mode ~= "split" or self.syncing or self.split_pending then
    return
  end
  local src = win_state(self.source_win)
  local prev = win_state(self.preview_win)
  if not src or not prev then
    return
  end
  local src_count = math.max(1, #self.source_lines)
  local sline, col_override = mapping.source_for_view(self, prev.lnum, src_count)
  local rel = prev.lnum - prev.topline
  local sinfo = vim.fn.getwininfo(self.source_win)[1]
  local h = sinfo and sinfo.height or 1
  local nsrc = math.max(1, vim.api.nvim_buf_line_count(self.source_buf))
  local stop = math.min(math.max(1, sline - rel), math.max(1, nsrc - h + 1))
  local col = col_override or 0
  self.syncing = true
  set_view(self.source_win, sline, stop, col)
  self.anchor_source_line = sline
  self.anchor_source_col = col
  self.anchor_rline = prev.lnum
  self.syncing = false
  local sv = win_state(self.source_win)
  self.source_snap = sv and { lnum = sv.lnum, topline = sv.topline } or nil
  local pv = win_state(self.preview_win)
  self.preview_snap = pv and { lnum = pv.lnum, topline = pv.topline } or nil
  self:schedule_place()
end

function View:handle_scrolled()
  if self.closed or self.syncing or self.split_pending then
    return
  end
  if self.mode ~= "split" then
    self:schedule_place()
    return
  end
  local src = win_state(self.source_win)
  local prev = win_state(self.preview_win)
  if not src or not prev then
    return
  end
  local ss = self.source_snap or {}
  local ps = self.preview_snap or {}
  local src_changed = src.lnum ~= ss.lnum or src.topline ~= ss.topline
  local prev_changed = prev.lnum ~= ps.lnum or prev.topline ~= ps.topline
  if not src_changed and not prev_changed then
    self:schedule_place()
    return
  end
  if src_changed and not prev_changed then
    self:sync_from_source(true)
  elseif prev_changed and not src_changed then
    self:sync_from_preview(true)
  else
    local cur = vim.api.nvim_get_current_win()
    if cur == self.source_win then
      self:sync_from_source(true)
    else
      self:sync_from_preview(true)
    end
  end
end

function View:schedule_rerender()
  if self.closed or self._rerender_scheduled or self.split_pending then
    return
  end
  self._rerender_scheduled = true
  vim.defer_fn(function()
    self._rerender_scheduled = false
    if not self.closed then
      self:rerender()
    end
  end, RERENDER_DELAY)
end

--- Re-detect the preview window width and re-render when it changed.
---@return boolean changed
function View:sync_width()
  if self.closed or self.split_pending then
    return false
  end
  local win = self.preview_win
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return false
  end
  local new_width = self:compute_render_width(win)
  if new_width == self.render_width then
    return false
  end
  self.render_width = new_width
  self:rerender()
  return true
end

--- Re-render after source edits at the stored render width.
function View:rerender()
  if self.closed or self.split_pending then
    return
  end
  local win = self.preview_win
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return
  end
  if not (self.source_buf and vim.api.nvim_buf_is_valid(self.source_buf)) then
    return
  end

  local sline, scol, rel
  if self.mode == "preview" then
    local pv = win_state(win)
    if not pv then
      return
    end
    local col_override
    sline, col_override = mapping.source_for_view(self, pv.lnum, #self.source_lines)
    scol = col_override or 0
    rel = pv.lnum - pv.topline
  else
    local sv = win_state(self.source_win)
    if not sv then
      return
    end
    sline, scol, rel = sv.lnum, sv.col or 0, sv.lnum - sv.topline
  end

  self:delete_images()
  self:render()
  if not (self.preview_buf and vim.api.nvim_buf_is_valid(self.preview_buf)) then
    return
  end
  apply_content(self.preview_buf, NS, self.content)
  if self.mode == "preview" then
    self:enter_preview_cursor(sline, scol, sline - rel, rel)
  else
    self:sync_from_source(true)
  end
  self:place()
  self:schedule_place()
end

-- ---------------------------------------------------------------------------
-- Autocmds / lifecycle
-- ---------------------------------------------------------------------------

function View:on_preview_window_closed()
  if self.closed then
    return
  end
  destroy_view(self, { close_preview_win = false })
end

function View:on_source_window_closed()
  if self.closed then
    return
  end
  vim.schedule(function()
    if not self.closed then
      destroy_view(self, { close_preview_win = self.mode == "split" })
    end
  end)
end

function View:on_source_buffer_wiped()
  if self.closed then
    return
  end
  vim.schedule(function()
    if self.closed then
      return
    end
    destroy_view(self, { close_preview_win = true })
  end)
end

function View:on_viewport_changed()
  if self.closed then
    return
  end
  self:schedule_place()
end

function View:attach_autocmds()
  local group = vim.api.nvim_create_augroup("MarkingView" .. self.id, { clear = true })
  self.augroup_id = group
  local function callback(fn)
    return function()
      if not self.closed then
        fn()
      end
    end
  end

  vim.api.nvim_create_autocmd({ "FileChangedShellPost", "BufReadPost" }, {
    group = group,
    buffer = self.source_buf,
    callback = callback(function()
      if vim.api.nvim_buf_is_valid(self.source_buf) and not vim.bo[self.source_buf].modified then
        self:schedule_rerender()
      end
    end),
  })

  if self.mode == "split" then
    vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
      group = group,
      buffer = self.source_buf,
      callback = callback(function()
        self:sync_from_source()
      end),
    })
    vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
      group = group,
      buffer = self.preview_buf,
      callback = callback(function()
        self:sync_from_preview()
      end),
    })
    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP" }, {
      group = group,
      buffer = self.source_buf,
      callback = callback(function()
        self:schedule_rerender()
      end),
    })
    vim.api.nvim_create_autocmd("WinScrolled", {
      group = group,
      pattern = { tostring(self.source_win), tostring(self.preview_win) },
      callback = callback(function()
        self:handle_scrolled()
      end),
    })
    vim.api.nvim_create_autocmd("WinClosed", {
      group = group,
      pattern = tostring(self.preview_win),
      once = true,
      callback = callback(function()
        self:on_preview_window_closed()
      end),
    })
    vim.api.nvim_create_autocmd("WinClosed", {
      group = group,
      pattern = tostring(self.source_win),
      once = true,
      callback = callback(function()
        self:on_source_window_closed()
      end),
    })
  else
    vim.api.nvim_create_autocmd("WinScrolled", {
      group = group,
      pattern = tostring(self.source_win),
      callback = callback(function()
        self:schedule_place()
      end),
    })
    vim.api.nvim_create_autocmd("WinClosed", {
      group = group,
      pattern = tostring(self.source_win),
      once = true,
      callback = callback(function()
        self:on_source_window_closed()
      end),
    })
  end

  vim.api.nvim_create_autocmd({ "WinResized", "VimResized", "TabEnter", "TabLeave" }, {
    group = group,
    callback = callback(function()
      self:on_viewport_changed()
    end),
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = self.source_buf,
    callback = callback(function()
      self:on_source_buffer_wiped()
    end),
  })
end

destroy_view = function(view, opts)
  opts = opts or {}
  if not view or view.closed then
    return
  end
  view.closed = true
  view:delete_images()
  unregister_view(view)
  if view.augroup_id then
    pcall(vim.api.nvim_del_augroup_by_id, view.augroup_id)
    view.augroup_id = nil
  end
  local pwin, pbuf = view.preview_win, view.preview_buf
  local same_window = pwin == view.source_win
  if opts.close_preview_win and pwin and not same_window and vim.api.nvim_win_is_valid(pwin) then
    pcall(vim.api.nvim_win_close, pwin, true)
  end
  -- If the preview window still exists and shows the scratch buffer (for
  -- example the source buffer was wiped and its window was closed, leaving the
  -- preview as the last window which cannot be closed), hand the window back
  -- to a normal buffer and restore normal window options.
  if
    pwin
    and vim.api.nvim_win_is_valid(pwin)
    and pbuf
    and vim.api.nvim_buf_is_valid(pbuf)
    and vim.api.nvim_win_get_buf(pwin) == pbuf
  then
    local fallback = vim.api.nvim_create_buf(true, false)
    if pcall(set_win_buf, pwin, fallback) then
      apply_win_opts(
        pwin,
        view.saved_src_opts or {
          number = true,
          relativenumber = false,
          signcolumn = "auto",
          foldcolumn = "0",
          wrap = true,
          list = false,
          cursorline = false,
          spell = false,
          winfixbuf = false,
        }
      )
    end
  end
  if pbuf and vim.api.nvim_buf_is_valid(pbuf) then
    local displayed = false
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_buf(w) == pbuf then
        displayed = true
        break
      end
    end
    if not displayed then
      pcall(vim.api.nvim_buf_delete, pbuf, { force = true })
    end
  end
  view.preview_win = nil
  view.preview_buf = nil
end

-- ---------------------------------------------------------------------------
-- Context resolution
-- ---------------------------------------------------------------------------

---@return table? view existing view for this context
---@return integer? source_buf markdown buffer when starting a new view
local function resolve_context()
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_get_current_buf()

  local view = by_preview_buf[buf] or by_preview_win[win]
  if view and not view.closed then
    return view, nil
  end

  if is_markdown_buf(buf) then
    view = views[buf]
    if view and not view.closed then
      if win == view.source_win or win == view.preview_win then
        return view, nil
      end
      -- Same source buffer shown in another window/tab: retire the old view so
      -- one source buffer never has two competing views.
      if view.mode == "preview" then
        view:restore_source_window(nil)
      end
      destroy_view(view, { close_preview_win = true })
    end
    return nil, buf
  end
  return nil, nil
end

-- ---------------------------------------------------------------------------
-- Entering preview / split views
-- ---------------------------------------------------------------------------

local function preview_buf_name(source_buf)
  local name = vim.api.nvim_buf_get_name(source_buf)
  if name == "" then
    name = "untitled-" .. source_buf
  end
  return name .. " [Marking]"
end

local function configure_scratch_buf(buf, source_buf)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modeline = false
  vim.bo[buf].filetype = "marking"
  local name = preview_buf_name(source_buf)
  if not pcall(vim.api.nvim_buf_set_name, buf, name) then
    pcall(vim.api.nvim_buf_set_name, buf, name .. "#" .. buf)
  end
  return buf
end

local function finalize_preview_buf(buf)
  vim.bo[buf].modified = false
  vim.bo[buf].modifiable = false
  vim.bo[buf].readonly = true
end

--- Convert `view.source_win` (currently showing the source buffer) into a
--- preview-mode window. `ctx` optionally overrides the cursor position to map
--- from: { lnum, col, rel }.
local function start_preview(view, ctx)
  local win = view.source_win
  local src_lnum, src_col, rel
  if ctx then
    src_lnum, src_col, rel = ctx.lnum, ctx.col or 0, ctx.rel or 0
  else
    local sv = win_state(win)
    if not sv then
      return false
    end
    src_lnum, src_col = sv.lnum, sv.col or 0
    rel = sv.lnum - sv.topline
  end

  view.saved_src_opts = save_win_opts(win)
  view.mode = "preview"
  view.preview_win = win
  apply_win_opts(win, PREVIEW_WIN_OPTS)
  view.render_width = view:compute_render_width(win)
  view:render()

  local pbuf = configure_scratch_buf(vim.api.nvim_create_buf(false, true), view.source_buf)
  apply_content(pbuf, NS, view.content)
  finalize_preview_buf(pbuf)
  view.preview_buf = pbuf
  set_win_buf(win, pbuf)
  register_view(view)
  view:attach_autocmds()
  view:enter_preview_cursor(src_lnum, src_col, src_lnum - rel, rel)
  view:place()
  view:schedule_place()
  return true
end

--- Finish populating a freshly opened split preview. In an interactive UI
--- this runs on the next event-loop tick so synchronous vim.system() calls
--- (npm install, KaTeX render) made while filling the preview do not deadlock
--- right after nvim_open_win({ split = ... }).
local function realize_split(view)
  if view.closed or view.mode ~= "split" or not view.split_pending then
    return
  end
  local pwin, pbuf = view.preview_win, view.preview_buf
  if not (pwin and vim.api.nvim_win_is_valid(pwin) and pbuf and vim.api.nvim_buf_is_valid(pbuf)) then
    return
  end
  view.render_width = view:compute_render_width(pwin)
  view:render()
  if view.closed or not vim.api.nvim_buf_is_valid(pbuf) then
    return
  end
  apply_content(pbuf, NS, view.content)
  finalize_preview_buf(pbuf)
  view.split_pending = false
  local src = win_state(view.source_win)
  if src then
    view:enter_preview_cursor(src.lnum, src.col or 0, src.topline, nil)
  end
  view:place()
  view:schedule_place()
end

--- Open a right split showing the rendered preview, keeping focus on the
--- source window. Returns true once the window exists; its rendered content is
--- populated synchronously when no UI is attached (tests) and on the next
--- scheduled tick in interactive UIs.
local function start_split(view, opts)
  opts = opts or {}
  local src_win = view.source_win
  local pbuf = configure_scratch_buf(vim.api.nvim_create_buf(false, true), view.source_buf)
  local ok, pwin = pcall(vim.api.nvim_open_win, pbuf, false, { split = "right", win = src_win })
  if not ok then
    pcall(vim.api.nvim_buf_delete, pbuf, { force = true })
    return false
  end
  view.mode = "split"
  view.preview_win = pwin
  view.preview_buf = pbuf
  view.split_pending = true
  apply_win_opts(pwin, PREVIEW_WIN_OPTS)
  register_view(view)
  view:attach_autocmds()

  local function finish()
    realize_split(view)
  end
  if opts.sync or #vim.api.nvim_list_uis() == 0 then
    finish()
  else
    vim.schedule(finish)
  end
  return true
end

-- ---------------------------------------------------------------------------
-- Public mode transitions
-- ---------------------------------------------------------------------------

--- Switch to source mode. No-op if the current buffer is not Markdown and not
--- part of a preview. Closes any split preview belonging to this context.
---@param opts? table
---@return boolean changed
function M.src(opts)
  local view = resolve_context()
  if not view then
    return false
  end
  if view.mode == "preview" then
    local win = view.source_win
    if not (win and vim.api.nvim_win_is_valid(win)) then
      destroy_view(view)
      return true
    end
    local cursor = vim.api.nvim_win_get_cursor(win)
    local info = vim.fn.getwininfo(win)[1]
    local top = info and info.topline or 1
    local sline, col_override = mapping.source_for_view(view, cursor[1], #view.source_lines)
    local col = col_override or 0
    local rel = cursor[1] - top
    view:restore_source_window(sline, col, rel)
    destroy_view(view, { close_preview_win = false })
    return true
  end

  -- split -> src
  local src_win = view.source_win
  local prev_win = view.preview_win
  local cur_win = vim.api.nvim_get_current_win()
  local sline, col, rel
  if cur_win == prev_win and prev_win ~= src_win then
    local pv = win_state(prev_win)
    if pv then
      local col_override
      sline, col_override = mapping.source_for_view(view, pv.lnum, #view.source_lines)
      col = col_override or 0
      rel = pv.lnum - pv.topline
    else
      sline, col, rel = 1, 0, 0
    end
  else
    local sv = win_state(src_win) or { lnum = 1, col = 0, topline = 1 }
    sline, col, rel = sv.lnum, sv.col or 0, sv.lnum - sv.topline
  end
  local src_buf = view.source_buf
  destroy_view(view, { close_preview_win = true })
  if src_win and vim.api.nvim_win_is_valid(src_win) then
    pcall(vim.api.nvim_set_current_win, src_win)
    if src_buf and vim.api.nvim_buf_is_valid(src_buf) then
      local info = vim.fn.getwininfo(src_win)[1]
      local h = info and info.height or 1
      local nsrc = math.max(1, vim.api.nvim_buf_line_count(src_buf))
      local s = math.max(1, math.min(sline, nsrc))
      local stop = math.min(math.max(1, s - rel), math.max(1, nsrc - h + 1))
      set_view(src_win, s, stop, col or 0)
    end
  end
  return true
end

--- Switch to preview mode (rendered content replaces the buffer in its
--- window). No-op outside Markdown/preview contexts or if already in preview.
---@param opts? table
---@return boolean changed
function M.preview(opts)
  local view, buf = resolve_context()
  if not view and not buf then
    return false
  end
  if view then
    if view.mode == "preview" then
      view:sync_width()
      return false
    end
    -- split -> preview
    local src_win = view.source_win
    local prev_win = view.preview_win
    local cur_win = vim.api.nvim_get_current_win()
    local sline, col, rel
    if cur_win == prev_win and prev_win ~= src_win then
      local pv = win_state(prev_win)
      if not pv then
        return false
      end
      local col_override
      sline, col_override = mapping.source_for_view(view, pv.lnum, #view.source_lines)
      col = col_override or 0
      rel = pv.lnum - pv.topline
    else
      local sv = win_state(src_win) or { lnum = 1, col = 0, topline = 1 }
      sline, col, rel = sv.lnum, sv.col or 0, sv.lnum - sv.topline
    end
    local src_buf = view.source_buf
    local merged_opts = vim.tbl_extend("force", view.opts or {}, opts or {})
    destroy_view(view, { close_preview_win = true })
    if not (src_win and vim.api.nvim_win_is_valid(src_win)) then
      return false
    end
    pcall(vim.api.nvim_set_current_win, src_win)
    local new_view = make_view(src_buf, merged_opts)
    new_view.source_win = src_win
    return start_preview(new_view, { lnum = sline, col = col, rel = rel })
  end

  -- Fresh preview from a Markdown buffer.
  local win = vim.api.nvim_get_current_win()
  local new_view = make_view(buf, opts)
  new_view.source_win = win
  return start_preview(new_view, nil)
end

--- Switch to side-by-side split preview. No-op outside Markdown/preview
--- contexts or if already in split mode.
---@param opts? table
---@return boolean changed
function M.split(opts)
  local view, buf = resolve_context()
  if not view and not buf then
    return false
  end
  if view then
    if view.mode == "split" then
      view:sync_width()
      return false
    end
    -- preview -> split
    local win = view.source_win
    if not (win and vim.api.nvim_win_is_valid(win)) then
      destroy_view(view)
      return false
    end
    local cursor = vim.api.nvim_win_get_cursor(win)
    local info = vim.fn.getwininfo(win)[1]
    local top = info and info.topline or 1
    local sline, col_override = mapping.source_for_view(view, cursor[1], #view.source_lines)
    local col = col_override or 0
    local rel = cursor[1] - top
    local src_buf = view.source_buf
    local merged_opts = vim.tbl_extend("force", view.opts or {}, opts or {})
    view:restore_source_window(sline, col, rel)
    destroy_view(view, { close_preview_win = false })
    if not vim.api.nvim_win_is_valid(win) then
      return false
    end
    pcall(vim.api.nvim_set_current_win, win)
    local new_view = make_view(src_buf, merged_opts)
    new_view.source_win = win
    return start_split(new_view)
  end

  -- Fresh split from a Markdown buffer.
  local win = vim.api.nvim_get_current_win()
  local new_view = make_view(buf, opts)
  new_view.source_win = win
  return start_split(new_view)
end

-- ---------------------------------------------------------------------------
-- Global cleanup / test hooks
-- ---------------------------------------------------------------------------

local function install_globals()
  if globals_installed then
    return
  end
  globals_installed = true
  local group = vim.api.nvim_create_augroup("MarkingGlobals", { clear = true })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      local list = {}
      for _, view in pairs(views) do
        list[#list + 1] = view
      end
      for _, view in ipairs(list) do
        if view and not view.closed then
          view:delete_images()
          if view.augroup_id then
            pcall(vim.api.nvim_del_augroup_by_id, view.augroup_id)
          end
        end
      end
    end,
  })
end

--- Close every view and restore source buffers/windows (tests, teardown).
function M._cleanup_all()
  local list = {}
  for _, view in pairs(views) do
    list[#list + 1] = view
  end
  for _, view in ipairs(list) do
    if not view.closed then
      if view.mode == "preview" then
        view:restore_source_window(nil)
      end
      destroy_view(view, { close_preview_win = true })
    end
  end
end

--- Current view for the active context (test helper).
---@return table?
function M._view()
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_get_current_buf()
  return by_preview_buf[buf] or by_preview_win[win] or views[buf]
end

function M._view_for_source(buf)
  return views[buf]
end

function M._setup()
  install_globals()
end

M._views = views
M._by_preview_buf = by_preview_buf
M._by_preview_win = by_preview_win
M._apply_content = apply_content
M._start_preview = start_preview
M._start_split = start_split
M._realize_split = realize_split
M._make_view = make_view
M._ns = NS

install_globals()

return M
