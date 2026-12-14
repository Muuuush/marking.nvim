# Marking.nvim — Live Demo

A Markdown renderer and previewer for **Neovim 0.13+** that displays images
and KaTeX formulas through the native `vim.ui.img` API, styled after
[md-render.nvim](https://github.com/delphinus/md-render.nvim).

Open this file and try the three modes:

- `:Marking split` — source on the left, synchronized preview on the right
- `:Marking preview` — rendered content replaces the buffer
- `:Marking src` — back to plain Markdown source

No default key mappings are added; define your own.

## Inline Formatting

**Bold**, *italic*, ~~strikethrough~~, `inline code`, ==highlight==,
[links](https://neovim.io), and bare URLs like https://github.com/neovim/neovim.
An inline formula like $E = mc^2$ or $a^2 + b^2 = c^2$ sits right in the text.

## Images

![Marking demo card](demo.png)

## Formulas

The Gaussian integral is a classic display formula:

$$
\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}
$$

Matrices work too:

$$
\begin{pmatrix}
a & b \\
c & d
\end{pmatrix}
\begin{pmatrix}
x \\
y
\end{pmatrix}
=
\begin{pmatrix}
ax + by \\
cx + dy
\end{pmatrix}
$$

## Lists & Tasks

- Bullet one
- **Bullet two** with `code`
  - Nested bullet
- [x] Mercury — MESSENGER
- [ ] Uranus — proposed Flagship mission
- [-] Neptune — under study

1. First ordered item
2. Second ordered item

## Callouts

> [!NOTE] Native image API
> `vim.ui.img.set(bytes, { row, col, width, height, zindex })` places PNG data
> directly on the terminal grid. No external image viewer is involved.

> [!TIP] Formula cache
> Rendered formulas are cached under `stdpath("cache")/marking/formulas`, keyed by
> the TeX source, display mode, DPI, and foreground colour.

> [!WARNING]
> Fallback output is always readable: when Kitty graphics or TeX tools are not
> available, formulas render as highlighted TeX source.

## Tables

| Feature | Renderer | Status |
|:--------|:--------:|-------:|
| Headings | Nerd Font level icons | done |
| Formulas | inline `$...$` + display `$$...$$` | **done** |
| Images | PNG / JPEG / WebP / GIF / SVG | **done** |
| Code | treesitter highlighting | done |
| Callouts | GitHub + Obsidian types | done |

## Code

```lua
local function energy(mass)
  local c = 299792458
  return mass * c ^ 2
end

print(energy(1)) -- 8.987551787368176e+16
```

## 中文排版

这是一个中文段落：**加粗**、*斜体*、`行内代码`、~~删除线~~，以及行内公式 $f(x) = x^2$。
长段落会自动折行，标点不会出现在行首，中英文混排保持自然间距。

> 引用块里的中文也会正确拼接和换行，不会在行末留下多余的空格。

---

*Rendered entirely inside Neovim — no browser, no popup, just cells and pixels.*
