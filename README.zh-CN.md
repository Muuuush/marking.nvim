# marking.nvim

在 **Neovim 0.13+** 中渲染和预览 Markdown 的插件：通过原生 `vim.ui.img` API 显示图片和 KaTeX 公式，渲染风格复刻 [md-render.nvim](https://github.com/delphinus/md-render.nvim)。

[English](README.md) | 中文

![marking.nvim 在 Ghostty 中的左右分屏预览](assets/screenshot.png)

## 功能

- **Markdown 渲染**，风格对齐 md-render.nvim：
  - 标题（Nerd Font 等级图标 `󰉫`–`󰉰`，`MarkingH1`–`MarkingH6` 配色）
  - 行内 **加粗**、*斜体*、~~删除线~~、`行内代码`、==高亮==、链接、裸 URL（超长截断并保留完整链接元数据）
  - 列表（按层级使用 `• ◦ ▪`、有序列表、`[ ]` / `[x]` / `[-]` 任务图标）
  - 引用块（`│` 竖线）与 GitHub / Obsidian Callout（按当前配色动态取色、图标、标题、整行背景）
  - 围栏代码块（`String` 基础色 + treesitter 语法高亮，超宽行 `…` 截断）
  - GFM 表格（`│ ─` 边框、列对齐、表头加粗、按比例缩列、超宽截断）
  - 分割线、软换行段落合并、硬换行（行尾两空格 / `\`）、行内 HTML 标签与实体
  - CJK 折行（简易禁则）与标记旁空格收紧（`这是 **加粗** 文字` → `这是加粗文字`）
- **三种模式**，统一命令入口：
  - `src`：源码模式，字面显示 Markdown，不渲染
  - `preview`：预览模式，用渲染内容替换当前窗口里的源 buffer
  - `split`：左右预览模式，左侧源码、右侧同步渲染预览
  - 切换模式时光标映射到对应位置；split 模式双向同步光标和滚动位置，并在源码修改后自动重新渲染
  - **不设置任何默认按键绑定**，所有按键留给用户自定义
- **图片**：PNG 通过 `vim.ui.img.set` 原样放置；JPEG / WebP / GIF（首帧）/ SVG 自动转 PNG 并缓存；支持相对路径、`file://` 和 HTTP(S) 远程图片（`curl`）。图片按终端单元格等比缩放、水平居中，带头部图标与 alt 文本。
- **公式**：支持 `$...$` / `\(...\)` 行内公式和 `$$...$$` / `\[...\]` 块级公式（含单行写法）。使用**插件独占的隔离 KaTeX npm 运行环境**渲染，不需要安装 TeX Live，也不调用任何网页公式 API；宿主机只需要 `node` 和 `npm`，首次渲染时通过 npm 自动安装运行时。生成的 PNG 会缓存并支持离线复用。
- **原生图片放置**：滚动和窗口大小变化时通过 `vim.ui.img.set(id, opts)` 重新定位可见的图片/公式，移出视口时用 `vim.ui.img.del` 隐藏；预览窗口不在当前 tab 时隐藏图片；视图关闭时全部清理。
- **优雅降级**：终端不支持 Kitty 图形协议（或 `force_images = false` 且探测失败）时，公式回退为 md-render 风格的 `MarkingMath` 高亮 TeX 源码，图片回退为下划线标题；公式解析失败、运行时/工具缺失、图片加载失败时也会干净回退，不阻塞预览。

## 环境要求

- **Neovim 0.13+**（`vim.ui.img` 为 0.13 原生 API，目前仍是实验性接口）
- 显示图片/公式需要支持 **Kitty 图形协议** 的终端：Ghostty、Kitty、WezTerm 等
  - 已在 Ghostty 1.4.0 实测
  - 终端探测使用 `vim.ui.img._supported()`；若通过 tmux passthrough 等方式间接支持，可设 `force_images = true`
- 公式渲染需要 **Node.js + npm**。首次渲染公式时插件会把固定版本依赖安装到隔离目录（默认 `stdpath("data")/marking/katex`，安装后约 11 MB）。可以提前手动安装，或设 `formula.katex.auto_install = false` 禁止自动安装。
- 可选依赖：
  - `magick`（ImageMagick）或 `convert`：JPEG / WebP / GIF / BMP 转 PNG
  - `rsvg-convert`：SVG 转 PNG（没有时尝试 ImageMagick）
  - `curl`：下载远程图片（仅 http/https，包含重定向）
  - 任意 Nerd Font：标题 / Callout / 复选框图标显示更佳
  - `nvim-web-devicons` 或 `mini.icons`：图片头部的文件类型图标

不需要 TeX Live，也不使用任何网页公式服务。

## 安装

lazy.nvim：

```lua
{
  "your-name/marking.nvim",
  event = "VeryLazy",
  opts = {},
}
```

`vim.pack`：

```lua
vim.pack.add { { src = "your-name/marking.nvim" } }
require("marking").setup {}
```

本地开发：

```sh
nvim --cmd 'set rtp+=~/Desktop/marking.nvim' examples/demo.md
```

可选：提前安装公式运行时（例如在插件 setup 或 CI 中）：

```vim
:lua require("marking").install_formula_deps()
```

## 使用

| 命令 | 作用 |
| --- | --- |
| `:Marking src` | 源码模式：显示普通 Markdown 源码，不渲染 |
| `:Marking preview` | 预览模式：用渲染内容替换当前窗口里的源 buffer |
| `:Marking split` | 左右预览模式：左侧源码，右侧同步渲染预览 |

行为约定：

- 命令和 Lua 函数只在当前 buffer 为 `filetype=markdown` 或光标位于 marking 预览窗口内时生效，其他情况静默空操作；命令缺少或传入未知子命令时会打印用法警告。
- 切换到非 split 模式（`src` 或 `preview`）时，会自动关闭当前 tab 下对应的 split 预览窗口。
- 切换模式时，光标会定位到原位置的对应位置：如果预览光标没有被移动过，返回源码时会恢复精确的原始行和字节列；否则映射到最近的对应源码行。
- split 模式双向同步两侧的光标和滚动（保持屏幕相对行），源码编辑后约 120 ms 防抖重新渲染，窗口宽度变化时重新渲染，并同步更新图片位置。
- 不创建任何按键映射；请自行定义 `:Marking src|preview|split` 或 Lua 函数的快捷键。

体验示例：

```sh
nvim --cmd 'set rtp+=.' examples/demo.md
:Marking split
```

Lua API：

```lua
local marking = require("marking")

marking.setup({ max_width = 80 })

marking.src()      -- 模式切换成功返回 true，空操作返回 false
marking.preview()
marking.split()

marking.install_formula_deps() -- 显式安装 / 修复 KaTeX 运行时
local content = marking.render(lines, { max_width = 80 }) -- 只渲染，不操作窗口
```

`content` 字段：`lines`、`highlights`（`{ line, groups }`，0-based 行 / 字节列）、`links`、`code_blocks`、`placements`（`kind = "image" | "math_inline" | "math_block"`，0-based 渲染行、`col`、`cols`、`rows`、`png_path`）、`source_line_map`、`heading_anchors`。

> 在有 UI 的交互式 Neovim 中，`split()` 会先立即创建预览窗口，再在下一个事件循环 tick 完成内容渲染。这样可保持界面响应，并避免刚打开 split 后同步等待 `vim.system()` 造成卡死。在无 UI / headless 环境中，split 内容同步渲染。

## 配置

```lua
require("marking").setup {
  max_width = 80,          -- 渲染最大宽度（单元格），同时受窗口宽度限制
  indent = "  ",           -- 渲染块基础缩进
  zindex = 50,             -- 传给 vim.ui.img.set 的叠放层级
  max_image_rows = 25,     -- 块级图片最大高度（行）
  cell_width = nil,        -- 终端单元格像素尺寸；nil = 探测 TIOCGWINSZ，失败回退 8x16
  cell_height = nil,
  force_images = false,    -- 跳过 Kitty 支持探测，强制尝试 vim.ui.img
  image_download = true,   -- 是否允许 curl 下载远程图片
  image_timeout = 10,      -- 图片下载 / 转换超时（秒）
  image_cache_dir = nil,   -- nil = stdpath("cache")/marking/images
  formula = {
    enabled = true,
    font_scale = 1.0,      -- 布局字号缩放系数
    supersample = 2,       -- PNG 以布局像素尺寸的 supersample 倍渲染
    timeout = 10000,       -- 单个公式 node 渲染超时（毫秒）
    install_timeout = 120000, -- npm 安装超时（毫秒）
    color = nil,           -- "#e6e6e6"、"crimson"、0xRRGGBB；nil = NormalFloat 前景色
    cache_dir = nil,       -- nil = stdpath("cache")/marking/formulas
    katex = {
      dir = nil,           -- 隔离运行时目录；nil = stdpath("data")/marking/katex
      auto_install = true, -- 首次使用时自动安装固定版本运行时
      npm = "npm",         -- npm 可执行文件（可写绝对路径）
      node = "node",       -- node 可执行文件（可写绝对路径）
    },
  },
}
```

### 隔离 KaTeX 运行时

运行时目录包含独立的 `package.json` 和 `node_modules`，依赖版本固定（安装后约 11 MB）：

| 包 | 版本 | 作用 |
| --- | --- | --- |
| `katex` | `0.19.1` | 上游解析/校验与错误信息 |
| `@vectojs/tex` | `0.1.5` | KaTeX 布局内核，输出自包含 SVG |
| `@resvg/resvg-js` | `2.6.2` | SVG → 透明 PNG 光栅化 |

官方 KaTeX 本身只输出 HTML/MathML，因此运行时用 `katex` 做校验，再配合上面的 SVG 输出器和光栅化器生成 PNG。Node 辅助脚本是 `lua/marking/katex_render.js`：LaTeX 源码和选项通过 JSON 文件传入，脚本写出 PNG 并在 stdout 打印 JSON 结果。

- `install_formula_deps()` 会通过 npm 安装或修复运行时，即使 `auto_install = false` 也可手动调用。
- `npm` 只在安装时需要；正常渲染只运行 `node`。
- 公式命中缓存时不会启动 Node，也不会访问网络。
- 安装失败会在当前会话内缓存错误，公式回退为高亮 TeX 源码；修复 npm/网络问题后调用 `install_formula_deps()` 即可恢复。
- 公式布局：行内 em = `cell_height * 0.9 * font_scale`，块级 em = `cell_height * 1.15 * font_scale`；PNG 以 `em * supersample` 像素渲染，放置时按 `em` 布局像素换算单元格。缓存键包含模板/运行时版本、固定包版本、行内/块级、布局 em、超采样倍率、颜色和 LaTeX 源码。

颜色统一规范化为 CSS 颜色（`#rrggbb` 或 CSS 颜色名）：使用 `formula.color`，否则取 `NormalFloat` 前景色（再回退 `Normal`）。

## 高亮组

所有高亮组均以 `default = true` 定义，可被 colorscheme 或用户配置覆盖：

`MarkingH1`–`MarkingH6`、`MarkingAlert<Type>` / `MarkingAlert<Type>Bg`（Note、Tip、Important、Warning、Caution、Abstract、Todo、Success、Question、Failure、Danger、Bug、Example、Quote）、`MarkingInlineCode`、`MarkingHighlight`、`MarkingMath`、`MarkingLinkAnchor`、`MarkingLinkObsidian`、`MarkingImagePlaceholder`、`MarkingImageError`、`MarkingDetailsBg`、`MarkingDetailsBar`。

## 实现概览

```
源 buffer
  └─ renderer.lua        块级解析：标题/列表/引用/Callout/表格/代码/图片/公式
       ├─ markdown.lua   行内格式、链接、行内公式占位
       ├─ table.lua      GFM 表格布局
       ├─ image.lua      图片解析/下载/转 PNG/尺寸计算（png.lua）
       └─ formula.lua    KaTeX 运行时安装 + Node 渲染器 + PNG 缓存
  └─ mode.lua            src / preview / split 视图、光标与滚动同步
       ├─ mapping.lua    源码行 <-> 渲染行映射
       ├─ code.lua       围栏代码 treesitter 高亮
       └─ vim.ui.img.set(bytes, { row, col, width, height, zindex })
```

- **视图**：预览内容放在 scratch buffer（`buftype=nofile`、`bufhidden=wipe`、只读、`filetype=marking`）中，源 buffer 不会被修改。预览模式窗口会保存/恢复窗口局部选项（`number`、`relativenumber`、`signcolumn`、`foldcolumn`、`wrap`、`list`、`cursorline`、`spell`、`winfixbuf`）。预览窗口使用 `wrap=false`、`number=false`、`signcolumn=no`、`cursorline=true`。
- **光标映射**：渲染行带有 `source_line_map`。折行后的段落行按比例映射到源码行，围栏代码行精确映射，标题/列表/引用映射到对应块的起始源码行。split 同步会按屏幕相对行对齐另一侧窗口，并用 anchor 记录原始光标，使未移动的预览光标能精确恢复原始源码行/列。
- **图片放置**：普通窗口的屏幕坐标来自 `getwininfo().winrow` / `wincol + textoff`，只放置完全可见的 placement；在 `WinScrolled`、`WinResized`、`VimResized`、`TabEnter`、`TabLeave` 时更新可见性。
- **源码编辑**：split 模式下监听源 buffer 的 `TextChanged{,I,P}`，约 120 ms 防抖后重新渲染、重新应用 extmark 并同步预览。
- **公式管线**：KaTeX helper 先用上游 `katex` 校验，再用 `@vectojs/tex` 布局并输出使用主题前景色的 SVG，最后由 `@resvg/resvg-js` 光栅化为透明 PNG。布局尺寸由终端单元格高度推导，不使用固定 DPI。

## 测试

```sh
make test
```

测试均为 headless 运行（`nvim --headless -u NONE --noplugin -l tests/<name>_test.lua`）：

- `tests/markdown_test.lua` — 行内格式、嵌套、转义、代码片段、链接/自动链接、HTML、CJK 空格收紧、公式占位/回退
- `tests/wrap_test.lua` — 英文/中文折行、禁则、硬换行、占位符原子性、连续字节区间
- `tests/render_test.lua` — 各类块的精确行文本、高亮区间与 placement 布局
- `tests/mapping_test.lua` — 源码 ↔ 渲染行映射、anchor 恢复、折行段落与精确代码行映射
- `tests/formula_test.lua` — 颜色/布局/缓存键辅助、fake npm + node 运行时（自动安装、API、失败、缓存、回退），以及真实 npm + node 集成测试
- `tests/image_test.lua` — PNG 尺寸、路径解析、缩放、JPEG/SVG 转换缓存、本地 HTTP 下载、错误
- `tests/mode_test.lua` — `:Marking` 命令与空操作、src/preview/split 切换、窗口选项保存/恢复、光标/滚动同步、编辑防抖重渲染、非 split 模式关闭 split 窗口、外部关闭与清理、降级回退、resize、tab 切换、离屏图片、无默认按键

真实公式集成测试需要 `node`/`npm`（缺失时跳过），fake npm/node 脚本与部分像素/HTTP 检查需要 `python3`。

## 当前范围与限制

这是基础渲染版本，接口保持最小且完全可脚本化：

- 未实现折叠/展开、图片点击放大、链接点击打开、鼠标悬停、目录、页脚进度条
- 未实现其他 UI 形态（浮窗、tab、pager、自动切换），且**没有任何默认按键绑定**
- 每个源 buffer 同时只有一个活动视图；关闭/编辑行为按上述三种模式工作
- 预览模式下源 buffer 被隐藏，不会在后台编辑时自动更新；split 模式在防抖后重新渲染
- 折行段落和多行块内部的光标映射是近似值；代码块行与 anchor 恢复是精确的
- 块级图片/公式只放置完全可见的项，部分可见时先隐藏，完全滚入后显示
- 未实现 Mermaid/PlantUML、视频、GIF 动画（仅首帧）、表格单元格内的图片/公式图像、列表项内嵌围栏代码、嵌套 Callout、4 空格缩进代码块、frontmatter Properties、脚注、定义列表、引用式链接和部分 Obsidian 扩展语法
- 公式渲染依赖固定版本 `@vectojs/tex` 支持的 TeX 子集；不支持或非法的公式会回退为高亮 TeX 源码
- 首次渲染未缓存公式时需要 npm 和网络（除非提前安装好运行时）；不需要 TeX Live，也不使用网页公式 API

## License

MIT
