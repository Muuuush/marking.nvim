-- Image loading/conversion/sizing tests.
-- Run: nvim --headless -u NONE --noplugin -l tests/image_test.lua
local helper = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h") .. "/helper.lua")
local config = require("marking.config")
local image = require("marking.image")
local png = require("marking.png")
local util = require("marking.util")
local T = helper
local s = T.suite("image_test")

local fixtures = T.root .. "/tests/fixtures"
local tmp_root = T.temp_dir("image_test")
local cache_root = tmp_root .. "/cache"
local cell = { cell_w = 8, cell_h = 16 }

config.setup({
  cell_width = 8,
  cell_height = 16,
  image_cache_dir = cache_root,
  image_download = true,
  image_timeout = 5,
})

local function has_executable(name)
  return vim.fn.executable(name) == 1
end

s.test("PNG dimensions parser", function()
  local bytes = util.read_file(fixtures .. "/sample.png")
  local w, h = png.dimensions(bytes)
  s.eq(w, 40, "fixture width")
  s.eq(h, 20, "fixture height")
  s.ok(png.is_png(bytes), "png signature detected")
  local bad_w, bad_h = png.dimensions("not a png")
  s.eq(bad_w, nil, "invalid data has no dimensions")
  s.eq(bad_h, nil, "invalid data has no height")
  local path_w, path_h = png.dimensions_from_path(fixtures .. "/sample.png")
  s.eq(path_w, 40, "path helper width")
  s.eq(path_h, 20, "path helper height")
end)

s.test("local path resolution", function()
  s.eq(image.resolve_local("sample.png", fixtures), vim.fs.normalize(fixtures .. "/sample.png"), "relative path")
  s.eq(image.resolve_local("../sample.png", fixtures .. "/sub"), vim.fs.normalize(fixtures .. "/sample.png"), "dot-dot normalized")
  s.eq(image.resolve_local("file://" .. fixtures .. "/sample.png", "/"), vim.fs.normalize(fixtures .. "/sample.png"), "file URL")
  s.eq(image.resolve_local("my%20file.png", "/tmp"), "/tmp/my file.png", "percent-decoded")
  s.ok(image.is_url("https://example.com/a.png"), "https URL")
  s.ok(image.is_url("http://example.com/a.png"), "http URL")
  s.ok(not image.is_url("/tmp/a.png"), "local path is not URL")
end)

s.test("display size fits cell box without upscaling", function()
  local c1, r1 = image.calc_display_size(40, 20, 40, 25, cell)
  s.eq(c1, 5, "40px wide -> 5 cols")
  s.eq(r1, 1, "20px tall -> nearest row is 1")
  local c2, r2 = image.calc_display_size(4, 4, 40, 25, cell)
  s.eq(c2, 1, "tiny image minimum 1 col")
  s.eq(r2, 1, "tiny image minimum 1 row")
  local c3, r3 = image.calc_display_size(1600, 800, 40, 25, cell)
  s.eq(c3, 40, "large image constrained by width")
  s.eq(r3, 10, "aspect ratio preserved by rows")
  local c4, r4 = image.calc_display_size(400, 400, 60, 5, cell)
  s.eq(r4, 5, "large square constrained by height")
  s.eq(c4, 10, "square width computed from cell aspect")
end)

s.test("load native PNG", function()
  local res, err = image.load(fixtures .. "/sample.png", {
    base_dir = fixtures,
    max_cols = 40,
    max_rows = 25,
    cell = cell,
  })
  s.eq(err, nil, "no error")
  s.ok(res ~= nil, "result returned")
  if res then
    s.eq(res.png_path, fixtures .. "/sample.png", "PNG used directly")
    s.eq(res.img_w, 40, "image width")
    s.eq(res.img_h, 20, "image height")
    s.eq(res.cols, 5, "display cols")
    s.eq(res.rows, 1, "display rows")
  end
end)

s.test("load relative path and missing file error", function()
  local res, err = image.load("sample.png", { base_dir = fixtures, cell = cell })
  s.eq(err, nil, "relative path resolves")
  s.ok(res ~= nil and res.png_path == fixtures .. "/sample.png", "relative path result")
  local missing, merr = image.load("does-not-exist.png", { base_dir = fixtures, cell = cell })
  s.eq(missing, nil, "missing file returns nil")
  s.match_str(merr or "", "image not found", "missing file error")
end)

s.test("JPEG conversion to cached PNG", function()
  if not (has_executable("magick") or has_executable("convert")) then
    print("SKIP: ImageMagick not installed")
    s.ok(true, "skip marker")
    return
  end
  local res, err = image.load(fixtures .. "/sample.jpg", {
    base_dir = fixtures,
    max_cols = 40,
    max_rows = 25,
    cell = cell,
  })
  s.eq(err, nil, "conversion succeeds")
  s.ok(res ~= nil, "converted result returned")
  if not res then
    return
  end
  s.ok(res.png_path ~= fixtures .. "/sample.jpg", "converted path differs from source")
  s.match_str(res.png_path, "%.png$", "converted file is a PNG")
  s.ok(png.is_png(util.read_file(res.png_path)), "converted bytes start with PNG signature")
  s.eq(res.img_w, 40, "converted width preserved")
  s.eq(res.img_h, 20, "converted height preserved")
  local res2 = image.load(fixtures .. "/sample.jpg", {
    base_dir = fixtures,
    max_cols = 40,
    max_rows = 25,
    cell = cell,
  })
  s.eq(res2 and res2.png_path, res.png_path, "conversion cached on second load")
end)

s.test("SVG conversion via rsvg-convert", function()
  if not has_executable("rsvg-convert") then
    print("SKIP: rsvg-convert not installed")
    s.ok(true, "skip marker")
    return
  end
  local svg_path = tmp_root .. "/demo.svg"
  util.write_file(
    svg_path,
    '<svg xmlns="http://www.w3.org/2000/svg" width="40" height="20"><rect width="40" height="20" fill="#3366cc"/></svg>'
  )
  local res, err = image.load(svg_path, { max_cols = 40, max_rows = 25, cell = cell })
  s.eq(err, nil, "SVG renders")
  s.ok(res ~= nil, "SVG result")
  if res then
    s.eq(res.img_w, 40, "SVG width")
    s.eq(res.img_h, 20, "SVG height")
    s.ok(png.is_png(util.read_file(res.png_path)), "SVG converted to PNG")
  end
end)

s.test("malformed and unsupported files report errors", function()
  local bogus = tmp_root .. "/bogus.png"
  util.write_file(bogus, "not an image at all")
  local res, err = image.load(bogus, { cell = cell })
  s.eq(res, nil, "malformed image fails")
  s.ok(err ~= nil and #err > 0, "error message present")

  local fake_mp4 = tmp_root .. "/clip.mp4"
  util.write_file(fake_mp4, "fake video bytes")
  local vres, verr = image.load(fake_mp4, { cell = cell })
  s.eq(vres, nil, "video is unsupported")
  s.match_str(verr or "", "video is not supported", "video error")
end)

s.test("badge-compatible icon fallback", function()
  local icon, _ = image.get_icon("picture.png")
  s.ok(icon ~= nil and #icon > 0, "icon returned")
  s.eq(util.width(icon), 2, "padded icon is two cells wide")
end)

s.test("remote image download via local HTTP server", function()
  if not (has_executable("python3") and has_executable("curl")) then
    print("SKIP: python3/curl not installed")
    s.ok(true, "skip marker")
    return
  end
  local tcp = vim.uv.new_tcp()
  tcp:bind("127.0.0.1", 0)
  local addr1, addr2 = tcp:getsockname()
  local port = type(addr1) == "table" and addr1.port or addr2
  tcp:close()
  local url = string.format("http://127.0.0.1:%d/sample.png", port)
  local server = vim.system({
    "python3",
    "-m",
    "http.server",
    tostring(port),
    "--bind",
    "127.0.0.1",
    "--directory",
    fixtures,
  }, { stdout = false, stderr = false })

  local ready = vim.wait(4000, function()
    local probe = vim.system({ "curl", "-fsS", "--max-time", "1", "-o", "/dev/null", url }):wait(1500)
    return probe.code == 0
  end, 50)

  if not ready then
    server:kill(15)
    print("SKIP: local HTTP server did not start")
    s.ok(true, "skip marker")
    return
  end

  local res, err = image.load(url, {
    max_cols = 40,
    max_rows = 25,
    cell = cell,
  })
  s.eq(err, nil, "remote load succeeds")
  s.ok(res ~= nil, "remote result returned")
  if res then
    s.ok(vim.startswith(res.png_path, cache_root), "downloaded image stored in cache")
    s.eq(res.img_w, 40, "remote image width")
    s.eq(res.img_h, 20, "remote image height")
    local res2 = image.load(url, { max_cols = 40, max_rows = 25, cell = cell })
    s.eq(res2 and res2.png_path, res.png_path, "remote download cached")
  end
  local _ = res

  server:kill(15)
  vim.wait(500, function()
    return false
  end)
end)

s.test("download disabled returns clear error", function()
  config.setup({
    cell_width = 8,
    cell_height = 16,
    image_cache_dir = cache_root,
    image_download = false,
  })
  local res, err = image.load("https://example.invalid/x.png", { cell = cell })
  s.eq(res, nil, "remote disabled fails")
  s.match_str(err or "", "disabled", "disabled error")
  config.setup({
    cell_width = 8,
    cell_height = 16,
    image_cache_dir = cache_root,
    image_download = true,
    image_timeout = 5,
  })
end)

vim.fn.delete(tmp_root, "rf")
s.finish()
