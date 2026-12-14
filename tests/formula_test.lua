-- KaTeX formula runtime tests: unit helpers, fake npm/node runtime and a real
-- npm install/render integration test when node + npm are available.
-- Run: nvim --headless -u NONE --noplugin -l tests/formula_test.lua
local helper = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h") .. "/helper.lua")
local config = require("marking.config")
local formula = require("marking.formula")
local png = require("marking.png")
local util = require("marking.util")
local T = helper
local s = T.suite("formula_test")

local fixtures = T.root .. "/tests/fixtures"
local png_bytes = util.read_file(fixtures .. "/sample.png")
local cell = { cell_w = 8, cell_h = 16 }
local tmp_root = T.temp_dir("formula_katex_test")

local function has_executable(name)
  return vim.fn.executable(name) == 1
end

-- ---------------------------------------------------------------------------
-- Fake npm / node environment
-- ---------------------------------------------------------------------------
local fakebin = tmp_root .. "/bin"
vim.fn.mkdir(fakebin, "p")
local fake_node = fakebin .. "/node"
local fake_npm = fakebin .. "/npm"
local npm_log = tmp_root .. "/npm.log"
local node_log = tmp_root .. "/node.log"
local node_input_log = tmp_root .. "/node_input.log"
local fake_node_png = tmp_root .. "/fake_node.png"
local fake_bad_png = tmp_root .. "/fake_bad.png"
util.write_file(fake_node_png, png_bytes)
util.write_file(fake_bad_png, "this is not a png")

util.write_file(fake_node, [[#!/usr/bin/env python3
import sys, os, json
args = sys.argv[1:]
log = os.environ.get("MARKING_FAKE_NODE_LOG")
if log:
    with open(log, "a") as f:
        f.write(json.dumps(args) + "\n")
out_path = None
if len(args) >= 4:
    script, runtime_dir, input_path, out_path = args[0], args[1], args[2], args[3]
    data = {}
    try:
        with open(input_path, "r", encoding="utf-8") as f:
            data = json.load(f)
    except Exception as e:
        data = {"_error": str(e)}
    ilog = os.environ.get("MARKING_FAKE_NODE_INPUT_LOG")
    if ilog:
        with open(ilog, "a") as f:
            f.write(json.dumps(data) + "\n")
code = int(os.environ.get("MARKING_FAKE_NODE_EXIT", "0") or "0")
if code != 0:
    sys.stderr.write(os.environ.get("MARKING_FAKE_NODE_STDERR", "node crashed") + "\n")
    sys.exit(code)
result = os.environ.get("MARKING_FAKE_NODE_RESULT", "")
if result:
    sys.stdout.write(result)
else:
    sys.stdout.write(json.dumps({"ok": True, "width": 40, "height": 20}))
png_path = os.environ.get("MARKING_FAKE_NODE_PNG")
if out_path and png_path:
    with open(png_path, "rb") as f:
        raw = f.read()
    with open(out_path, "wb") as f:
        f.write(raw)
]])

util.write_file(fake_npm, [[#!/usr/bin/env python3
import sys, os, json
args = sys.argv[1:]
cwd = os.getcwd()
log = os.environ.get("MARKING_FAKE_NPM_LOG")
if log:
    with open(log, "a") as f:
        f.write(json.dumps({"args": args, "cwd": cwd}) + "\n")
if not os.path.exists(os.path.join(cwd, "package.json")):
    sys.stderr.write("missing package.json in runtime dir\n")
    sys.exit(1)
code = int(os.environ.get("MARKING_FAKE_NPM_EXIT", "0") or "0")
if code != 0:
    sys.stderr.write(os.environ.get("MARKING_FAKE_NPM_STDERR", "npm ERR! install failed") + "\n")
    sys.exit(code)
for pkg in ["katex", "@vectojs/tex", "@resvg/resvg-js"]:
    d = os.path.join(cwd, "node_modules", *pkg.split("/"))
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, "package.json"), "w") as f:
        json.dump({"name": pkg, "version": "0.0.0"}, f)
    # Mock node_modules for require() path checks only.
    with open(os.path.join(d, "index.js"), "w") as f:
        f.write("module.exports = {};\n")
]])
vim.fn.setfperm(fake_node, "rwxr-xr-x")
vim.fn.setfperm(fake_npm, "rwxr-xr-x")

local old_path = vim.env.PATH
vim.env.PATH = fakebin .. ":" .. old_path
vim.env.MARKING_FAKE_NPM_LOG = npm_log
vim.env.MARKING_FAKE_NODE_LOG = node_log
vim.env.MARKING_FAKE_NODE_INPUT_LOG = node_input_log

local runtime_dir, cache_dir
local notify_log = {}
local orig_notify_once = vim.notify_once

local function reset_fake(opts)
  opts = opts or {}
  runtime_dir = opts.runtime_dir or (tmp_root .. "/runtime_" .. tostring(math.random(1, 1000000)))
  cache_dir = opts.cache_dir or (tmp_root .. "/cache_" .. tostring(math.random(1, 1000000)))
  vim.fn.mkdir(cache_dir, "p")
  if opts.clean_runtime ~= false then
    vim.fn.delete(runtime_dir, "rf")
  end
  util.write_file(npm_log, "")
  util.write_file(node_log, "")
  util.write_file(node_input_log, "")
  vim.env.MARKING_FAKE_NPM_EXIT = "0"
  vim.env.MARKING_FAKE_NPM_STDERR = ""
  vim.env.MARKING_FAKE_NODE_EXIT = "0"
  vim.env.MARKING_FAKE_NODE_STDERR = ""
  vim.env.MARKING_FAKE_NODE_RESULT = ""
  vim.env.MARKING_FAKE_NODE_PNG = fake_node_png
  notify_log = {}
  vim.notify_once = function(msg, level)
    notify_log[#notify_log + 1] = { msg = msg, level = level }
  end
  formula.reset_runtime_state()
  local auto_install = true
  if opts.auto_install ~= nil then
    auto_install = opts.auto_install
  end
  config.setup({
    cell_width = 8,
    cell_height = 16,
    image_cache_dir = tmp_root .. "/images",
    formula = {
      enabled = true,
      font_scale = 1.0,
      supersample = 2,
      timeout = 5000,
      install_timeout = 30000,
      color = "#e6e6e6",
      cache_dir = cache_dir,
      katex = {
        dir = runtime_dir,
        auto_install = auto_install,
        npm = opts.npm or "npm",
        node = opts.node or "node",
      },
    },
  })
end

local function read_json_lines(path)
  local out = {}
  for line in (util.read_file(path) or ""):gmatch("[^\n]+") do
    local ok, v = pcall(vim.json.decode, line)
    if ok then
      out[#out + 1] = v
    end
  end
  return out
end

local function npm_calls()
  return read_json_lines(npm_log)
end

local function node_calls()
  return read_json_lines(node_log)
end

local function node_inputs()
  return read_json_lines(node_input_log)
end

local function cache_files()
  return vim.fn.glob(cache_dir .. "/*.png", false, true)
end

-- ---------------------------------------------------------------------------
-- Pure helpers
-- ---------------------------------------------------------------------------

s.test("colour normalisation for SVG output", function()
  s.eq(formula._normalize_color("#e6e6e6"), "#e6e6e6", "hex kept")
  s.eq(formula._normalize_color("#ABC"), "#aabbcc", "short hex expands")
  s.eq(formula._normalize_color(0x112233), "#112233", "integer colour")
  s.eq(formula._normalize_color("RGB 230 230 230"), "#e6e6e6", "dvipng RGB converted")
  s.eq(formula._normalize_color("HTML e6e6e6"), "#e6e6e6", "HTML spec converted")
  s.eq(formula._normalize_color("crimson"), "crimson", "CSS name kept")
  s.eq(formula._normalize_color("bogus color!"), "#d4d4d4", "invalid falls back to light")
  reset_fake()
  config.setup({ formula = { color = "#ff8800", katex = { dir = runtime_dir }, cache_dir = cache_dir } })
  s.eq(formula._css_color(), "#ff8800", "configured colour wins")
end)

s.test("layout font size and supersampling", function()
  s.eq(formula._layout_em(cell, false, 1), 14.4, "inline em = cell_h * 0.9")
  s.eq(formula._layout_em(cell, true, 1), 18.4, "display em = cell_h * 1.15")
  s.eq(formula._layout_em(cell, false, 1.5), 21.6, "font_scale applied")
  s.eq(formula._layout_em({ cell_w = 8, cell_h = 2 }, false, 1), 6, "minimum em clamp")
  s.eq(formula._layout_em({ cell_w = 8, cell_h = 1000 }, false, 1), 240, "maximum em clamp")
  reset_fake()
  s.eq(formula._supersample(), 2, "default supersample")
  config.setup({ formula = { supersample = 3.5, katex = { dir = runtime_dir }, cache_dir = cache_dir } })
  s.eq(formula._supersample(), 3.5, "custom supersample")
  config.setup({ formula = { supersample = 99, katex = { dir = runtime_dir }, cache_dir = cache_dir } })
  s.eq(formula._supersample(), 4, "supersample clamped to 4")
end)

s.test("compute_size converts pixels to cells", function()
  local cols, rows = formula.compute_size(105, 19, cell)
  s.eq(rows, 1, "short formula is one row")
  s.eq(cols, 11, "width preserves aspect ratio")
  local cols2, rows2 = formula.compute_size(180, 52, cell)
  s.ok(rows2 >= 2, "tall formula spans rows")
  s.ok(cols2 >= 10, "wide formula spans columns")
  s.eq(formula.compute_size(180, 52, cell, 8), 8, "max_cols caps width")
end)

s.test("cache key includes layout inputs", function()
  reset_fake()
  local function key(o)
    return formula.cache_key("x^2", o)
  end
  local base = { display = false, color = "#ffffff", em_px = 14.4, supersample = 2 }
  s.eq(key(base), key(vim.deepcopy(base)), "deterministic")
  local l = vim.deepcopy(base); l.display = true
  local c = vim.deepcopy(base); c.color = "#000000"
  local e = vim.deepcopy(base); e.em_px = 21.6
  local sp = vim.deepcopy(base); sp.supersample = 3
  s.ok(key(base) ~= key(l) and key(base) ~= key(c) and key(base) ~= key(e) and key(base) ~= key(sp), "inputs change key")
end)

s.test("runtime directory and renderer script paths", function()
  reset_fake()
  s.eq(formula.runtime_dir(), vim.fs.normalize(runtime_dir), "configured runtime dir")
  s.eq(vim.fn.filereadable(formula.script_path()), 1, "katex_render.js exists")
  s.eq(formula.runtime_installed(), false, "fresh runtime not installed")
  config.setup({ formula = { katex = { dir = runtime_dir .. "/" }, cache_dir = cache_dir } })
  s.eq(formula.runtime_dir(), vim.fs.normalize(runtime_dir), "trailing slash normalised")
end)

-- ---------------------------------------------------------------------------
-- Fake runtime behaviour
-- ---------------------------------------------------------------------------

s.test("auto-install with npm then render with node and cache", function()
  reset_fake()
  local res, err = formula.render("a^2 + b^2 = c^2", { display = false, cell = cell })
  s.eq(err, nil, "render succeeds")
  s.ok(res ~= nil, "result returned")
  if not res then
    return
  end

  -- npm install happened once in the isolated runtime dir.
  local nps = npm_calls()
  s.eq(#nps, 1, "npm called once")
  s.eq(nps[1] and nps[1].cwd, runtime_dir, "npm cwd is the runtime dir")
  s.eq(nps[1] and nps[1].args[1], "install", "npm install subcommand")
  s.ok(vim.tbl_contains(nps[1] and nps[1].args or {}, "--omit=dev"), "omit dev deps")
  s.ok(vim.tbl_contains(nps[1] and nps[1].args or {}, "--no-audit"), "no audit")
  local pkg_json = util.read_file(runtime_dir .. "/package.json") or ""
  s.ok(pkg_json:find('"katex":"0.19.1"', 1, true) ~= nil, "pinned official katex")
  s.ok(pkg_json:find('"@vectojs/tex":"0.1.5"', 1, true) ~= nil, "pinned svg emitter")
  s.ok(pkg_json:find('"@resvg/resvg-js":"2.6.2"', 1, true) ~= nil, "pinned rasterizer")
  s.ok(formula.runtime_installed(), "runtime marker + packages verified")

  -- node renderer invocation and JSON payload.
  local ncs = node_calls()
  s.eq(#ncs, 1, "node called once")
  local args = ncs[1] or {}
  s.eq(args[1], formula.script_path(), "script path passed")
  s.eq(args[2], runtime_dir, "runtime dir passed")
  s.ok(tostring(args[3]):match("input%.json$") ~= nil, "input file passed")
  s.ok(tostring(args[4]):match("formula%.png$") ~= nil, "output file passed")
  local inputs = node_inputs()
  s.eq(#inputs, 1, "one renderer input")
  local inp = inputs[1] or {}
  s.eq(inp.latex, "a^2 + b^2 = c^2", "latex passed through JSON")
  s.eq(inp.displayMode, false, "inline displayMode false")
  s.ok(math.abs((inp.emPx or 0) - 28.8) < 0.01, "emPx = layout em * supersample")
  s.eq(inp.color, "#e6e6e6", "CSS foreground colour")
  s.eq(inp.maxSize, 20, "maxSize forwarded")
  s.eq(inp.maxExpand, 1000, "maxExpand forwarded")

  -- Result/cache semantics.
  s.eq(res.cached, false, "first render cache miss")
  s.eq(res.img_w, 40, "PNG width")
  s.eq(res.img_h, 20, "PNG height")
  s.eq(res.em_px, 14.4, "layout em recorded")
  s.eq(res.rows, 1, "layout rows use supersample")
  s.eq(res.cols, 4, "layout cols use supersample")
  s.ok(vim.startswith(res.png_path, cache_dir), "cached in formula cache dir")
  s.ok(png.is_png(util.read_file(res.png_path)), "cache file is a PNG")

  -- Second call hits the cache without node/npm.
  local res2, err2 = formula.render("a^2 + b^2 = c^2", { display = false, cell = cell })
  s.eq(err2, nil, "cached call no error")
  s.ok(res2 ~= nil and res2.cached == true and res2.png_path == res.png_path, "cache hit")
  s.eq(#npm_calls(), 1, "no extra npm call")
  s.eq(#node_calls(), 1, "no extra node call")

  -- Cache hit works even when node is unavailable.
  config.setup({
    formula = {
      color = "#e6e6e6",
      cache_dir = cache_dir,
      katex = { dir = runtime_dir, node = "/nonexistent/node-binary" },
    },
    cell_width = 8,
    cell_height = 16,
  })
  local res3, err3 = formula.render("a^2 + b^2 = c^2", { display = false, cell = cell })
  s.eq(err3, nil, "cache hit without node")
  s.ok(res3 ~= nil and res3.cached == true, "offline cached result")
end)

s.test("auto-install is silent and only runs once", function()
  reset_fake()
  local res = formula.render("x+1", { display = false, cell = cell })
  s.ok(res ~= nil, "render ok")
  s.eq(#notify_log, 0, "auto-install does not call vim.notify (avoids UI echo deadlocks)")
  local res2 = formula.render("y+2", { display = false, cell = cell })
  s.ok(res2 ~= nil, "second formula ok")
  s.eq(#npm_calls(), 1, "npm not called again")
end)

s.test("display formulas and font_scale / colour changes", function()
  reset_fake()
  local res, err = formula.render("\\int_0^1 x\\,dx", { display = true, cell = cell })
  s.eq(err, nil, "display render ok")
  s.ok(res ~= nil, "display result")
  if res then
    s.eq(res.rows, 1, "mock PNG layout rows")
    local inp = node_inputs()[1] or {}
    s.eq(inp.displayMode, true, "displayMode true")
    s.ok(math.abs((inp.emPx or 0) - 36.8) < 0.01, "display em 1.15 * cell_h * 2")
    s.eq(res.em_px, 18.4, "display layout em")
  end

  -- font_scale changes the cache key and input em.
  config.setup({
    formula = {
      color = "#e6e6e6",
      font_scale = 1.5,
      cache_dir = cache_dir,
      katex = { dir = runtime_dir },
    },
    cell_width = 8,
    cell_height = 16,
  })
  local heavy = { latex = "a^2+b^2=c^2", display = false, cell = cell }
  local res2, err2 = formula.render(heavy.latex, { display = heavy.display, cell = heavy.cell })
  s.eq(err2, nil, "scaled render ok")
  s.ok(res2 ~= nil and res2.cached == false, "font_scale changes cache key")
  if res2 then
    s.ok(math.abs(res2.em_px - 21.6) < 0.01, "scaled layout em")
  end
  local last_input = node_inputs()[#node_inputs()] or {}
  s.ok(math.abs((last_input.emPx or 0) - 43.2) < 0.01, "scaled render emPx")

  -- colour change triggers a new request, with normalized CSS colour.
  config.setup({
    formula = {
      color = "crimson",
      cache_dir = cache_dir,
      katex = { dir = runtime_dir },
    },
    cell_width = 8,
    cell_height = 16,
  })
  local node_before = #node_calls()
  local res3 = formula.render("a^2+b^2=c^2", { display = false, cell = cell })
  s.ok(res3 ~= nil and res3.cached == false, "colour change misses cache")
  s.eq(#node_calls(), node_before + 1, "node called for new colour")
  s.eq((node_inputs()[#node_inputs()] or {}).color, "crimson", "CSS name forwarded")
end)

s.test("auto_install = false requires manual install", function()
  reset_fake({ auto_install = false })
  s.eq(formula.available(), false, "unavailable until installed")
  local res, err = formula.render("x+1", { display = false, cell = cell })
  s.eq(res, nil, "render fails before install")
  s.match_str(err or "", "not installed", "clear not-installed error")
  s.eq(#npm_calls(), 0, "no npm call in render when auto_install=false")

  local ok, ierr = formula.install_deps()
  s.eq(ierr, nil, "manual install succeeds")
  s.ok(ok == true, "manual install returns true")
  s.eq(#npm_calls(), 1, "manual install called npm once")
  s.eq(formula.available(), true, "available after manual install")
  local res2, err2 = formula.render("x+1", { display = false, cell = cell })
  s.eq(err2, nil, "render after manual install")
  s.ok(res2 ~= nil, "result after manual install")
end)

s.test("npm failure is cached, reported, and recoverable via install_deps", function()
  reset_fake()
  vim.env.MARKING_FAKE_NPM_EXIT = "1"
  vim.env.MARKING_FAKE_NPM_STDERR = "npm ERR! network unreachable"
  local res, err = formula.render("x+1", { display = false, cell = cell })
  s.eq(res, nil, "render fails when npm fails")
  s.match_str(err or "", "npm install failed", "install failure error")
  s.match_str(err or "", "network unreachable", "npm stderr included")
  s.eq(#npm_calls(), 1, "one npm attempt")
  s.eq(#node_calls(), 0, "node not called")

  -- Second attempt within the process does not hammer npm again.
  vim.env.MARKING_FAKE_NPM_EXIT = "0"
  local res2, err2 = formula.render("x+1", { display = false, cell = cell })
  s.eq(res2, nil, "cached failure returned")
  s.match_str(err2 or "", "npm install failed", "cached failure error")
  s.eq(#npm_calls(), 1, "npm not retried automatically")

  -- Explicit install retries and clears the cached failure.
  local ok, ierr = formula.install_deps()
  s.eq(ierr, nil, "manual retry succeeds")
  s.ok(ok == true, "manual retry returns true")
  s.eq(#npm_calls(), 2, "manual retry invoked npm")
  local res3, err3 = formula.render("x+1", { display = false, cell = cell })
  s.eq(err3, nil, "render succeeds after repair")
  s.ok(res3 ~= nil, "result after repair")
end)

s.test("node renderer errors and malformed outputs fall back cleanly", function()
  reset_fake()
  -- Pre-install so these tests exercise node failures directly.
  formula.install_deps()

  vim.env.MARKING_FAKE_NODE_RESULT = '{"ok":false,"error":"KaTeX parse error: Unexpected end of input"}'
  local res, err = formula.render("\\frac{1}{", { display = false, cell = cell })
  s.eq(res, nil, "ok:false yields no result")
  s.match_str(err or "", "katex: KaTeX parse error", "katex error surfaced")
  s.eq(#cache_files(), 0, "nothing cached for bad formula")

  vim.env.MARKING_FAKE_NODE_RESULT = ""
  vim.env.MARKING_FAKE_NODE_EXIT = "7"
  vim.env.MARKING_FAKE_NODE_STDERR = "node exploded"
  local res2, err2 = formula.render("x+1", { display = false, cell = cell })
  s.eq(res2, nil, "non-zero exit yields no result")
  s.match_str(err2 or "", "formula renderer failed", "node failure error")
  s.match_str(err2 or "", "node exploded", "node stderr included")

  vim.env.MARKING_FAKE_NODE_EXIT = "0"
  vim.env.MARKING_FAKE_NODE_STDERR = ""
  vim.env.MARKING_FAKE_NODE_RESULT = "not valid json"
  local res3, err3 = formula.render("x+1", { display = false, cell = cell })
  s.eq(res3, nil, "garbage stdout yields no result")
  s.match_str(err3 or "", "invalid response", "invalid renderer response error")

  vim.env.MARKING_FAKE_NODE_RESULT = ""
  vim.env.MARKING_FAKE_NODE_PNG = fake_bad_png
  local res4, err4 = formula.render("x+1", { display = false, cell = cell })
  s.eq(res4, nil, "non-PNG output yields no result")
  s.match_str(err4 or "", "produced no valid PNG", "invalid PNG error")
  vim.env.MARKING_FAKE_NODE_PNG = fake_node_png
end)

s.test("missing node or npm is reported, disabled and empty cases", function()
  reset_fake({ node = tmp_root .. "/no-such-node" })
  s.eq(formula.available(), false, "missing node makes formulas unavailable")
  local res, err = formula.render("x+1", { display = false, cell = cell })
  s.eq(res, nil, "render fails without node")
  s.match_str(err or "", "node", "error mentions node")
  s.eq(#npm_calls(), 0, "npm not called without node")

  reset_fake({ npm = tmp_root .. "/no-such-npm" })
  local res2, err2 = formula.render("x+1", { display = false, cell = cell })
  s.eq(res2, nil, "render fails without npm")
  s.match_str(err2 or "", "npm", "error mentions npm")

  reset_fake()
  config.setup({
    formula = { enabled = false, cache_dir = cache_dir, katex = { dir = runtime_dir } },
    cell_width = 8,
    cell_height = 16,
  })
  local res3, err3 = formula.render("x", { cell = cell })
  s.eq(res3, nil, "disabled formula rejected")
  s.match_str(err3 or "", "disabled", "disabled error")

  reset_fake()
  local res4, err4 = formula.render("   ", { cell = cell })
  s.eq(res4, nil, "empty formula rejected")
  s.match_str(err4 or "", "empty formula", "empty error")
end)

s.test("corrupt cache file is regenerated transparently", function()
  reset_fake()
  local res, err = formula.render("x+1", { display = false, cell = cell })
  s.eq(err, nil, "initial render ok")
  assert(res)
  util.write_file(res.png_path, "corrupt")
  local res2, err2 = formula.render("x+1", { display = false, cell = cell })
  s.eq(err2, nil, "regeneration ok")
  s.ok(res2 ~= nil and res2.cached == false, "regenerated result is a miss")
  s.ok(png.is_png(util.read_file(res2.png_path)), "cache repaired")
end)

-- ---------------------------------------------------------------------------
-- Real npm / node integration
-- ---------------------------------------------------------------------------

s.test("real npm runtime renders formulas (integration)", function()
  if not (has_executable("node") and has_executable("npm")) then
    print("SKIP: node/npm not installed; skipping real KaTeX runtime test")
    s.ok(true, "skip marker")
    return
  end
  vim.notify_once = orig_notify_once
  vim.env.PATH = old_path
  local real_runtime = tmp_root .. "/real_runtime"
  local real_cache = tmp_root .. "/real_cache"
  vim.fn.delete(real_runtime, "rf")
  vim.fn.delete(real_cache, "rf")
  vim.fn.mkdir(real_cache, "p")
  formula.reset_runtime_state()
  config.setup({
    cell_width = 8,
    cell_height = 16,
    formula = {
      enabled = true,
      color = "#e6e6e6",
      timeout = 20000,
      install_timeout = 120000,
      cache_dir = real_cache,
      katex = { dir = real_runtime, auto_install = true, npm = "npm", node = "node" },
    },
  })
  s.eq(formula.available(), true, "real runtime is available")

  local res, err = formula.render("E = mc^2", { display = false, cell = cell })
  s.eq(err, nil, "real npm install + render succeeds")
  s.ok(res ~= nil, "real inline result")
  if res then
    s.eq(res.cached, false, "first real render is a miss")
    s.eq(res.rows, 1, "inline formula fits one row")
    s.ok(res.cols >= 3, "inline formula width plausible")
    s.ok(res.img_w > 0 and res.img_h > 0, "real PNG dimensions")
    s.ok(png.is_png(util.read_file(res.png_path)), "real output is a valid PNG")
    s.ok(vim.startswith(res.png_path, real_cache), "real output in cache dir")
  end
  s.ok(formula.runtime_installed(real_runtime), "real runtime marker installed")
  s.eq(vim.fn.filereadable(real_runtime .. "/node_modules/katex/package.json"), 1, "official katex installed")
  s.eq(vim.fn.filereadable(real_runtime .. "/node_modules/@vectojs/tex/package.json"), 1, "@vectojs/tex installed")
  s.eq(vim.fn.filereadable(real_runtime .. "/node_modules/@resvg/resvg-js/package.json"), 1, "@resvg/resvg-js installed")

  local res_cached, err_cached = formula.render("E = mc^2", { display = false, cell = cell })
  s.eq(err_cached, nil, "cached real render ok")
  s.ok(res_cached ~= nil and res_cached.cached == true, "real cache hit")
  if res and res_cached then
    s.eq(res_cached.png_path, res.png_path, "same real cache file")
  end

  local dres, derr = formula.render("\\int_{-\\infty}^{\\infty} e^{-x^2}\\,dx = \\sqrt{\\pi}", {
    display = true,
    cell = cell,
  })
  s.eq(derr, nil, "real display formula renders")
  s.ok(dres ~= nil, "real display result")
  if dres then
    s.ok(dres.rows >= 2, "display formula spans multiple rows")
    s.ok(dres.cols >= 6, "display formula width")
  end

  local mres, merr = formula.render(
    "\\begin{pmatrix}a & b \\\\ c & d\\end{pmatrix}\\begin{pmatrix}x \\\\ y\\end{pmatrix} = \\begin{pmatrix}ax + by \\\\ cx + dy\\end{pmatrix}",
    { display = true, cell = cell }
  )
  s.eq(merr, nil, "real matrix formula renders")
  s.ok(mres ~= nil and mres.rows >= 2 and mres.cols >= 10, "matrix dimensions")

  local bres, berr = formula.render("\\frac{1}{", { display = false, cell = cell })
  s.eq(bres, nil, "invalid formula returns nil")
  s.match_str(berr or "", "KaTeX parse error", "upstream katex error message")

  local cbefore = #vim.fn.glob(real_cache .. "/*.png", false, true)
  s.eq(cbefore, 3, "three real formulas cached (invalid one not cached)")

  if has_executable("python3") then
    local py = vim.system({ "python3", "-c", "import PIL" }):wait(3000)
    if py.code == 0 and res then
      local script = [[
import sys, json
from PIL import Image
im = Image.open(sys.argv[1]).convert('RGBA')
px = list(im.get_flattened_data()) if hasattr(im, 'get_flattened_data') else list(im.getdata())
opaque = [p for p in px if p[3] >= 250]
print(json.dumps({
  'opaque': len(opaque),
  'opaque_rgb': sorted(set((p[0], p[1], p[2]) for p in opaque)),
  'opaque_black': sum(1 for p in opaque if p[0] == 0 and p[1] == 0 and p[2] == 0),
  'zero_alpha': sum(1 for p in px if p[3] == 0),
}))
]]
      local out = vim.system({ "python3", "-c", script, res.png_path }):wait(5000)
      local ok_info, info = pcall(vim.json.decode, out.stdout or "{}")
      if out.code == 0 and ok_info and type(info) == "table" then
        s.ok(info.opaque and info.opaque > 0, "real PNG has opaque glyph pixels")
        s.eq(info.opaque_rgb, { { 230, 230, 230 } }, "real PNG uses foreground color")
        s.eq(info.opaque_black, 0, "no black opaque glyph pixels")
        s.ok(info.zero_alpha and info.zero_alpha > 0, "real PNG background transparent")
      end
    end
  end

  vim.fn.delete(real_runtime, "rf")
  vim.fn.delete(real_cache, "rf")
end)

vim.notify_once = orig_notify_once
vim.env.PATH = old_path
vim.fn.delete(tmp_root, "rf")
s.finish()
