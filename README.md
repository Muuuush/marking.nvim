# marking.nvim

A Markdown renderer and previewer for **Neovim 0.13+**. It displays images and
KaTeX formulas through the native `vim.ui.img` API and replicates the rendering
style of [md-render.nvim](https://github.com/delphinus/md-render.nvim).

English | [中文](README.zh-CN.md)

![marking.nvim split preview in Ghostty](assets/screenshot.png)

## Features

- **Markdown rendering** styled after md-render.nvim:
  - Headings with Nerd Font level icons (`󰉫`–`󰉰`) and `MarkingH1`–`MarkingH6` highlights
  - Inline **bold**, *italic*, ~~strikethrough~~, `inline code`, ==highlight==, links, bare URLs (truncated with full URL metadata)
  - Lists (`• ◦ ▪` by nesting level, ordered lists, `[ ]` / `[x]` / `[-]` task icons)
  - Blockquotes (`│` bar) and GitHub / Obsidian callouts with colors derived from the active colorscheme, icons, titles, and full-line backgrounds
  - Fenced code blocks (`String` base color + treesitter highlighting, long lines truncated with `…`)
  - GFM pipe tables (box-drawing borders, alignment, bold headers, proportional column shrinking, truncation)
  - Horizontal rules, soft-wrapped paragraph joining, hard breaks (two trailing spaces or `\`), inline HTML tags and entities
  - CJK wrapping with basic kinsoku rules and marker-adjacent space tightening (`这是 **加粗** 文字` → `这是加粗文字`)
- **Three modes** with one command:
  - `src`: plain Markdown source (no rendering)
  - `preview`: rendered content replaces the source buffer in its window
  - `split`: source on the left, synchronized rendered preview on the right
  - Mapping keeps the cursor at the corresponding position between modes; split mode syncs cursor and scroll position in both directions and re-renders after source edits.
  - **No default key mappings** are installed in any mode.
- **Images**: PNGs are placed directly with `vim.ui.img.set`; JPEG / WebP / GIF (first frame) / SVG are converted to cached PNGs; local relative paths, `file://`, and HTTP(S) URLs (`curl`) are supported. Images scale proportionally to terminal cells, are centered, and have an icon + alt header.
- **Formulas**: `$...$` / `\(...\)` inline and `$$...$$` / `\[...\]` display formulas, including single-line forms. Rendering uses **an isolated KaTeX npm runtime owned by the plugin** — no TeX Live installation and no web formula API. Only `node` and `npm` are required on the host; the runtime is installed with npm on first use. Rendered PNGs are cached and reused offline.
- **Native image placement**: scrolling and resizing reposition visible images/formulas with `vim.ui.img.set(id, opts)` and hide offscreen items with `vim.ui.img.del`. Images are hidden while the preview is on an inactive tabpage and cleaned up when a view closes.
- **Graceful fallback**: if the terminal does not support the Kitty graphics protocol (or `force_images = false` and probing fails), formulas fall back to md-render-style `MarkingMath` highlighted TeX source and images to an underlined header. Formula parse errors, missing runtime tools, and image load errors also fall back cleanly without blocking the preview.

## Requirements

- **Neovim 0.13+** (`vim.ui.img` is a native 0.13 API and still marked experimental)
- A terminal with **Kitty graphics protocol** support for images/formulas: Ghostty, Kitty, WezTerm, etc.
  - Verified in Ghostty 1.4.0
  - Support probing uses `vim.ui.img._supported()`; for proxied support (e.g. tmux passthrough), set `force_images = true`
- **Node.js + npm** for formula rendering. On the first formula render the plugin installs pinned packages into an isolated runtime (`stdpath("data")/marking/katex` by default, about 11 MB). You can pre-install it explicitly (see below) or set `formula.katex.auto_install = false`.
- Optional dependencies:
  - `magick` (ImageMagick) or `convert`: JPEG / WebP / GIF / BMP to PNG
  - `rsvg-convert`: SVG to PNG (ImageMagick is tried as a fallback)
  - `curl`: downloading remote images (http/https only, including redirects)
  - Any Nerd Font: better heading / callout / checkbox icons
  - `nvim-web-devicons` or `mini.icons`: file-type icon for image headers

No TeX Live installation and no web formula service are used.

## Installation

lazy.nvim:

```lua
{
  "your-name/marking.nvim",
  event = "VeryLazy",
  opts = {},
}
```

`vim.pack`:

```lua
vim.pack.add { { src = "your-name/marking.nvim" } }
require("marking").setup {}
```

Local development:

```sh
nvim --cmd 'set rtp+=~/Desktop/marking.nvim' examples/demo.md
```

Optionally pre-install the formula runtime (for example during plugin setup or CI):

```vim
:lua require("marking").install_formula_deps()
```

## Usage

| Command | Action |
| --- | --- |
| `:Marking src` | Source mode: plain Markdown source, no rendering |
| `:Marking preview` | Preview mode: rendered content replaces the buffer in its window |
| `:Marking split` | Split preview: source left, synced rendered preview right |

Behavior:

- Commands and Lua functions only act when the current buffer is `filetype=markdown` or the cursor is in a marking preview window. Everywhere else they are silent no-ops (commands with a missing/unknown subcommand print a usage warning).
- Switching to a non-split mode (`src` or `preview`) automatically closes the corresponding split preview window in the current tab.
- Switching modes places the cursor at the corresponding position. Leaving preview mode restores the exact original source line and byte column when the preview cursor was not moved; otherwise the nearest mapped source line is used.
- Split mode syncs cursor movement and scrolling in both panes (keeping the relative screen row), follows source edits after a ~120 ms debounce, re-renders on width changes, and updates native image placements.
- No key mappings are created; define your own for `:Marking src|preview|split` or the Lua functions.

Try the demo:

```sh
nvim --cmd 'set rtp+=.' examples/demo.md
:Marking split
```

Lua API:

```lua
local marking = require("marking")

marking.setup({ max_width = 80 })

marking.src()      -- true when the mode changed, false for no-op
marking.preview()
marking.split()

marking.install_formula_deps() -- explicitly install / repair the KaTeX runtime
local content = marking.render(lines, { max_width = 80 }) -- render only, no window
```

`content` fields: `lines`, `highlights` (`{ line, groups }`, 0-based line / byte columns), `links`, `code_blocks`, `placements` (`kind = "image" | "math_inline" | "math_block"`, 0-based rendered line, `col`, `cols`, `rows`, `png_path`), `source_line_map`, `heading_anchors`.

> In an interactive UI, `split()` creates the preview window immediately and
> finishes rendering its content on the next event-loop tick. This keeps the UI
> responsive and avoids blocking `vim.system()` waits right after opening a
> split. In headless/no-UI contexts the split content is rendered synchronously.

## Configuration

```lua
require("marking").setup {
  max_width = 80,          -- max rendered width in cells (clamped to window width)
  indent = "  ",           -- base indentation of rendered blocks
  zindex = 50,             -- zindex passed to vim.ui.img.set
  max_image_rows = 25,     -- max height of block images in rows
  cell_width = nil,        -- terminal cell pixel size; nil = probe TIOCGWINSZ, fallback 8x16
  cell_height = nil,
  force_images = false,    -- skip the Kitty support probe and always try vim.ui.img
  image_download = true,   -- allow curl downloads for remote images
  image_timeout = 10,      -- image download / conversion timeout (seconds)
  image_cache_dir = nil,   -- nil = stdpath("cache")/marking/images
  formula = {
    enabled = true,
    font_scale = 1.0,      -- scale factor for the layout font size
    supersample = 2,       -- PNG is rendered at supersample x layout size
    timeout = 10000,       -- per-formula node render timeout (ms)
    install_timeout = 120000, -- npm install timeout (ms)
    color = nil,           -- "#e6e6e6", "crimson", 0xRRGGBB; nil = NormalFloat foreground
    cache_dir = nil,       -- nil = stdpath("cache")/marking/formulas
    katex = {
      dir = nil,           -- isolated runtime dir; nil = stdpath("data")/marking/katex
      auto_install = true, -- install the pinned runtime automatically on first use
      npm = "npm",         -- npm executable (absolute path allowed)
      node = "node",       -- node executable (absolute path allowed)
    },
  },
}
```

### Isolated KaTeX runtime

The runtime directory contains its own `package.json` and `node_modules`, with
pinned dependencies (about 11 MB installed):

| Package | Version | Role |
| --- | --- | --- |
| `katex` | `0.19.1` | Upstream parser/validator and error messages |
| `@vectojs/tex` | `0.1.5` | KaTeX layout kernel that emits self-contained SVG |
| `@resvg/resvg-js` | `2.6.2` | SVG → transparent PNG rasterizer |

Official KaTeX does not emit SVG or PNG itself, so the runtime combines
`katex` validation with the SVG emitter and rasterizer above. The Node helper
is `lua/marking/katex_render.js`; it receives the LaTeX source and options as a
JSON file and writes the PNG, printing a JSON result to stdout.

- `install_formula_deps()` installs or repairs the runtime with npm, even when `auto_install = false`.
- `npm` is only needed for installation; normal rendering only runs `node`.
- Formula cache hits do not start Node or touch the network.
- If installation fails, the failure is cached for the session and formulas fall back to highlighted TeX source; run `install_formula_deps()` after fixing npm/network issues.
- Formula layout: inline em = `cell_height * 0.9 * font_scale`, display em = `cell_height * 1.15 * font_scale`; the PNG is rendered at `em * supersample` and placed using `em` layout pixels. Cache keys include the template/runtime versions, pinned package versions, display mode, layout em, supersampling, color, and LaTeX source.

Colors are normalized to CSS colors (`#rrggbb` or a CSS name) using the
configured `formula.color` or the `NormalFloat` foreground (falling back to
`Normal`).

## Highlight groups

All groups are defined with `default = true` so colorschemes and user configs
can override them:

`MarkingH1`–`MarkingH6`, `MarkingAlert<Type>` / `MarkingAlert<Type>Bg` (Note,
Tip, Important, Warning, Caution, Abstract, Todo, Success, Question, Failure,
Danger, Bug, Example, Quote), `MarkingInlineCode`, `MarkingHighlight`,
`MarkingMath`, `MarkingLinkAnchor`, `MarkingLinkObsidian`,
`MarkingImagePlaceholder`, `MarkingImageError`, `MarkingDetailsBg`,
`MarkingDetailsBar`.

## How it works

```
source buffer
  └─ renderer.lua        blocks: headings/lists/quotes/callouts/tables/code/images/math
       ├─ markdown.lua   inline formatting, links, inline formula placeholders
       ├─ table.lua      GFM table layout
       ├─ image.lua      image resolve/download/convert/size (png.lua)
       └─ formula.lua    KaTeX runtime install + Node renderer + PNG cache
  └─ mode.lua            src / preview / split views, cursor + scroll sync
       ├─ mapping.lua    source line <-> rendered line mapping
       ├─ code.lua       treesitter highlighting for fenced blocks
       └─ vim.ui.img.set(bytes, { row, col, width, height, zindex })
```

- **Views**: preview content lives in scratch buffers (`buftype=nofile`,
  `bufhidden=wipe`, readonly, `filetype=marking`); the source buffer is never
  modified. Preview-mode windows save and restore their window-local options
  (`number`, `relativenumber`, `signcolumn`, `foldcolumn`, `wrap`, `list`,
  `cursorline`, `spell`, `winfixbuf`). Preview windows use `wrap=false`,
  `number=false`, `signcolumn=no`, `cursorline=true`.
- **Cursor mapping**: rendered lines carry `source_line_map`. Wrapped paragraph
  lines are mapped proportionally to source lines, fenced code lines map
  exactly, and headings/lists/quotes map to their starting source line. Split
  sync aligns the relative screen row in the other pane and uses an anchor so
  an unmoved preview cursor restores the exact original source line/column.
- **Image placement**: normal-window coordinates come from
  `getwininfo().winrow` / `wincol + textoff`; only fully visible placements are
  placed. Visibility changes on `WinScrolled`, `WinResized`, `VimResized`,
  `TabEnter`, `TabLeave`.
- **Source edits**: in split mode `TextChanged{,I,P}` on the source buffer
  schedules a debounced re-render, reapplies extmarks, and re-syncs the preview.
- **Formula pipeline**: the KaTeX helper validates with upstream `katex`, lays
  out with `@vectojs/tex`, emits an SVG with the theme foreground color, and
  rasterizes a transparent PNG with `@resvg/resvg-js`. Layout size is derived
  from the terminal cell height, not from a fixed DPI.

## Tests

```sh
make test
```

Headless test suites (`nvim --headless -u NONE --noplugin -l tests/<name>_test.lua`):

- `tests/markdown_test.lua` — inline formatting, nesting, escapes, code spans, links/autolinks, HTML, CJK space tightening, formula placeholders/fallbacks
- `tests/wrap_test.lua` — ASCII/CJK wrapping, kinsoku, hard breaks, placeholder atomicity, contiguous byte ranges
- `tests/render_test.lua` — exact lines, highlight ranges, and placement layouts for all block types
- `tests/mapping_test.lua` — source ↔ rendered line mapping, anchor restore, wrapped paragraph and exact code-line mapping
- `tests/formula_test.lua` — color/layout/cache helpers, fake npm + node runtime (auto-install, API, failures, cache, fallback), and a real npm + node integration test
- `tests/image_test.lua` — PNG dimensions, path resolution, sizing, JPEG/SVG conversion cache, local HTTP download, errors
- `tests/mode_test.lua` — `:Marking` commands and no-ops, src/preview/split transitions, window option save/restore, cursor + scroll sync, debounced edit re-render, split closing on non-split modes, external closes/cleanup, fallback, resize, tabs, offscreen images, no default keymaps

Tests need `node`/`npm` for the real formula integration test (skipped if
missing) and `python3` for the fake npm/node scripts and some pixel/HTTP checks.

## Current scope and limitations

This is the basic rendering version with a minimal, scriptable interface:

- No folding/expanding, image zoom, link opening, mouse hover, TOC, or footer/progress bar
- No other UI layouts (floating window, tabs, pager, automatic mode switching) and **no default key mappings**
- Only one active view per source buffer; closing/editing behavior follows the three modes described above
- Preview mode does not follow source edits while the source buffer is hidden; split mode re-renders after a short debounce
- Cursor mapping inside wrapped paragraphs and multi-line blocks is approximate; code block lines and anchors are exact
- Block images/formulas are placed only when fully visible; partially visible items are hidden until scrolled into view
- Mermaid/PlantUML, video, animated GIFs (first frame only), images/formulas inside table cells, fenced code inside list items, nested callouts, 4-space indented code blocks, frontmatter properties, footnotes, definition lists, reference links, and some Obsidian extensions are not implemented
- Formula rendering relies on the pinned `@vectojs/tex` supported TeX subset; unsupported or invalid expressions fall back to highlighted TeX source
- The first formula render needs npm and network access (unless the runtime is pre-installed); no TeX Live or web formula API is involved

## License

MIT
