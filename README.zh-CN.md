# marking.nvim

在 **Neovim 0.13+** 中渲染和预览 Markdown 的插件：通过原生 `vim.ui.img` API 显示图片和 KaTeX 公式，渲染风格复刻 [md-render.nvim](https://github.com/delphinus/md-render.nvim)。

[English](README.md) | 中文

![marking.nvim 在 Ghostty 中的左右分屏预览](assets/screenshot.png)

## 功能

- **md-render 风格渲染**：Nerd Font 标题图标、加粗/斜体/删除线/行内代码/高亮/链接、列表与任务图标、引用块、GitHub 与 Obsidian Callout、围栏代码 + treesitter 高亮、GFM 表格、分割线、CJK 折行与标记旁空格收紧。
- **三种模式**：
  - `src`：普通 Markdown 源码。
  - `preview`：用渲染内容替换当前窗口的源 buffer。
  - `split`：左侧源码，右侧同步渲染预览。
  - 切换模式时映射光标位置；split 双向同步光标和滚动，源码编辑后自动重新渲染。
  - 源码 buffer 没有未保存修改时，文件被外部修改后会自动刷新预览（依赖 Neovim 0.13 `'autoread'` 文件监听）。
  - **没有任何默认按键绑定**，按键完全留给用户自定义。
- **图片**：PNG 通过 `vim.ui.img.set` 显示；JPEG / WebP / GIF（首帧）/ SVG 自动转换并缓存；支持相对路径、`file://` 和 HTTP(S) 链接（`curl`）。
- **公式**：`$...$` / `\(...\)` 行内公式与 `$$...$$` / `\[...\]` 块级公式，使用插件隔离的 KaTeX npm 运行时渲染（不需要 TeX Live，也不使用网页公式 API），宿主机只需 `node` 和 `npm`。
- **原生放置**：滚动和缩放时重新定位可见图片/公式，离屏或切换 tab 时隐藏，关闭时清理；终端不支持或公式解析失败时回退为高亮 TeX 源码 / 下划线图片标题。

## 环境要求

- **Neovim 0.13+**
- 显示图片/公式需要支持 **Kitty 图形协议** 的终端（Ghostty、Kitty、WezTerm 等），已在 Ghostty 1.4.0 实测；通过 tmux passthrough 等间接支持时可设 `force_images = true`。
- 公式需要 **Node.js + npm**。首次渲染公式时会把固定版本依赖安装到 `stdpath("data")/marking/katex`（约 11 MB），也可手动执行 `:lua require("marking").install_formula_deps()`。
- 可选：ImageMagick（`magick`/`convert`）或 `rsvg-convert` 处理非 PNG 图片，`curl` 下载远程图片，Nerd Font 改善图标显示。

## 安装

只使用 Neovim 原生插件管理器（`vim.pack`，Neovim 0.12+）：

```lua
vim.pack.add({ "https://github.com/Muuuush/marking.nvim" })
require("marking").setup {}
```

首次安装后重启 Neovim，使 `:Marking` 命令生效。

## 使用

| 命令 | 作用 |
| --- | --- |
| `:Marking src` | 源码模式（不渲染） |
| `:Marking preview` | 用渲染内容替换当前窗口的 buffer |
| `:Marking split` | 左侧源码，右侧同步预览 |

- 只有在当前 buffer 为 `filetype=markdown` 或光标位于 marking 预览窗口内时才生效，其他情况静默空操作。
- 切换到 `src` 或 `preview` 时，会自动关闭当前 tab 下对应的 split 预览窗口。
- 预览行宽只在进入 `preview` 或 `split` 时从当前窗口检测一次；调整窗口宽度后，再次执行对应命令即可按新宽度重新渲染。
- 交互式 UI 中 split 预览内容会在下一个事件循环 tick 渲染完成（创建窗口不阻塞），随后自动完成光标同步和图片放置。
- 快速体验：打开 [`examples/demo.md`](examples/demo.md) 后执行 `:Marking split`。

Lua API：

```lua
local marking = require("marking")
marking.setup({})
marking.src()             -- 模式切换成功返回 true
marking.preview()
marking.split()
marking.install_formula_deps() -- 显式安装 / 修复 KaTeX 运行时
```

## 配置

```lua
require("marking").setup {
  indent = "  ",
  zindex = 50,
  max_image_rows = 25,
  force_images = false,    -- 跳过 Kitty 支持探测
  image_download = true,
  image_cache_dir = nil,   -- nil = stdpath("cache")/marking/images
  formula = {
    enabled = true,
    font_scale = 1.0,
    supersample = 2,
    timeout = 10000,
    install_timeout = 120000,
    color = nil,           -- nil = NormalFloat 前景色；"#e6e6e6" / "crimson" / 0xRRGGBB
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

公式 PNG 会缓存并支持离线复用，命中缓存时不启动 Node、不访问网络。公式渲染使用固定版本 `katex@0.19.1`、`@vectojs/tex@0.1.5`、`@resvg/resvg-js@2.6.2`，由 `lua/marking/katex_render.js` 校验并光栅化为使用主题前景色的透明 PNG。

## 测试

```sh
make test
```

Headless 测试覆盖 Markdown 解析、折行、块渲染、光标映射、KaTeX 运行时（fake npm/node 以及真实 npm 集成测试）、图片和三种 UI 模式。部分测试需要 `node`/`npm` 和 `python3`。

## 限制

- 未实现折叠、图片放大、链接点击、目录、页脚或其他布局。
- 每个源 buffer 只有一个活动视图；preview 模式不跟踪隐藏源 buffer 的手动编辑（会跟随外部文件重载），split 模式在约 120 ms 防抖后重新渲染。
- 折行段落内的光标映射为近似值；代码块行与未移动过的 anchor 精确恢复。
- 图片/公式仅在完全可见时显示；不支持 Mermaid、视频、GIF 动画、表格内图片/公式、frontmatter Properties、脚注和嵌套 Callout。
- 公式渲染依赖 `@vectojs/tex` 支持的 TeX 子集，不支持或非法的表达式回退为高亮 TeX 源码。

## License

MIT
