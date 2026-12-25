# marking.nvim

A fast Markdown renderer and previewer for **Neovim 0.13+**. Images and KaTeX
formulas are displayed with the native `vim.ui.img` API, styled after
[md-render.nvim](https://github.com/delphinus/md-render.nvim).

English | [中文](README.zh-CN.md)

![marking.nvim split preview in Ghostty](assets/screenshot.png)

## Features

- **md-render style rendering**: headings with Nerd Font icons, bold/italic/strikethrough/inline code/highlight/links, lists and task icons, blockquotes, GitHub & Obsidian callouts, fenced code with treesitter highlighting, GFM tables, horizontal rules, CJK wrapping and marker spacing.
- **Three modes**:
  - `src`: plain Markdown source.
  - `preview`: rendered content replaces the source buffer in its window.
  - `split`: source on the left, synchronized rendered preview on the right.
  - Switching modes maps the cursor to the corresponding position; split mode syncs cursor and scrolling both ways and re-renders after source edits.
  - External file changes refresh the preview when the source buffer has no unsaved changes (via Neovim 0.13 `'autoread'` file watchers).
  - **No default key mappings** — bind keys yourself.
- **Images**: PNGs via `vim.ui.img.set`; JPEG / WebP / GIF (first frame) / SVG are converted and cached. Supports relative paths, `file://`, and HTTP(S) URLs (`curl`).
- **Formulas**: `$...$` / `\(...\)` inline and `$$...$$` / `\[...\]` display formulas, rendered by an isolated KaTeX npm runtime (no TeX Live, no web formula API). Requires only `node` and `npm`.
- **Native placement**: visible images/formulas are repositioned on scroll and resize, hidden when offscreen or on another tab, and cleaned up on close. Unsupported terminals and formula errors fall back to highlighted TeX source / underlined image headers.

## Requirements

- **Neovim 0.13+**
- A terminal supporting the **Kitty graphics protocol** for images/formulas (Ghostty, Kitty, WezTerm, …). Verified in Ghostty 1.4.0. Set `force_images = true` for proxied support such as tmux passthrough.
- **Node.js + npm** for formulas. On first formula render the plugin installs pinned packages into `stdpath("data")/marking/katex` (about 11 MB). Or run `:lua require("marking").install_formula_deps()`.
- Optional: ImageMagick (`magick`/`convert`) or `rsvg-convert` for non-PNG images, `curl` for remote images, a Nerd Font for icons.

## Installation

Use Neovim's built-in plugin manager (`vim.pack`, Neovim 0.12+):

```lua
vim.pack.add({ "https://github.com/Muuuush/marking.nvim" })
require("marking").setup {}
```

Restart Neovim after the first install so the `:Marking` command is loaded.

## Usage

| Command | Action |
| --- | --- |
| `:Marking src` | Source mode (no rendering) |
| `:Marking preview` | Rendered content replaces the current window's buffer |
| `:Marking split` | Source left, synchronized preview right |

- Commands only act when the current buffer has `filetype=markdown` or the cursor is in a marking preview window; elsewhere they are silent no-ops.
- Switching to `src` or `preview` closes the corresponding split preview in the current tab.
- Preview width is detected once from the current window when entering `preview` or `split`; after resizing the window, run the command again to re-render at the new width.
- Split preview content is populated on the next event-loop tick in interactive UIs (so opening the split never blocks), then cursor sync and image placement follow automatically.
- Try it: `:Marking split` on [`examples/demo.md`](examples/demo.md).

Lua API:

```lua
local marking = require("marking")
marking.setup({})
marking.src()             -- returns true if the mode changed
marking.preview()
marking.split()
marking.install_formula_deps() -- explicitly install/repair the KaTeX runtime
```

## Configuration

```lua
require("marking").setup {
  indent = "  ",
  zindex = 50,
  max_image_rows = 25,
  force_images = false,    -- skip Kitty support probing
  image_download = true,
  image_cache_dir = nil,   -- nil = stdpath("cache")/marking/images
  formula = {
    enabled = true,
    font_scale = 1.0,
    supersample = 2,
    timeout = 10000,
    install_timeout = 120000,
    color = nil,           -- nil = NormalFloat foreground; "#e6e6e6" / "crimson" / 0xRRGGBB
    cache_dir = nil,       -- nil = stdpath("cache")/marking/formulas
    katex = {
      dir = nil,           -- nil = stdpath("data")/marking/katex
      auto_install = true,
      npm = "npm",
      node = "node",
    },
  },
}
```

Formula PNGs are cached and reused offline. Cache hits neither start Node nor
touch the network. Formula rendering uses pinned `katex@0.19.1`,
`@vectojs/tex@0.1.5`, and `@resvg/resvg-js@2.6.2`; `lua/marking/katex_render.js`
validates and rasterizes the formula into a transparent PNG colored with the
theme foreground.

## Tests

```sh
make test
```

Headless suites cover Markdown parsing, wrapping, block rendering, cursor
mapping, the KaTeX runtime (fake npm/node plus a real npm integration test),
images, and all three UI modes. `node`/`npm` and `python3` are needed by some
tests.

## Limitations

- No folding, image zoom, clickable links, TOC, footer, or alternative layouts.
- One active view per source buffer. Preview mode does not track manual edits to the hidden source buffer (external file reloads are followed); split mode re-renders after a ~120 ms debounce.
- Cursor mapping inside wrapped paragraphs is approximate; code block lines and unmoved anchors are exact.
- Images/formulas are shown only when fully visible. Mermaid, video, animated GIFs, images/formulas inside table cells, frontmatter properties, footnotes, and nested callouts are not supported.
- Formula rendering depends on the TeX subset supported by `@vectojs/tex`; unsupported or invalid expressions fall back to highlighted TeX source.

## License

MIT
