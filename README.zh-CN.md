<p align="center">
  <img src="assets/app-icon.png" width="112" alt="PaneFinder Icon" />
</p>

<h1 align="center">PaneFinder</h1>

<p align="center">
  轻量、原生、零第三方依赖的 macOS 多窗格文件管理器（Swift / SwiftUI / AppKit）
</p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  结合 macOS 原生质感与 Windows 资源管理器的高效操作习惯：支持 1/2/4 分屏、标签页、命名工作区、原生 Finder 彩色标签、核心配置文件置顶标注、实时右侧预览与 <code>⌘K</code> 快速跳转。
</p>

---

## 界面预览

### 浅色模式
![PaneFinder Light Mode](assets/preview-light-zh.png)

### 深色模式
![PaneFinder Dark Mode](assets/preview-dark-zh.png)

---

## 核心特性

- **多窗格与标签页**：支持单栏、左右双栏、上下双栏、四窗格一键切换（`⌘1`–`⌘4`），每个窗格支持多标签页（`⌘T` / `⌘W`）。
- **命名工作区**：一键保存和切换整套分屏布局、各窗格目录及预览面板状态。
- **原生 AppKit 高帧率列表**：基于 `NSTableView` 单元格复用，支持悬停高亮、响应式列宽、按列排序、拖拽移动/复制（按住 `Option` 复制）与缩略图网格视图切换。
- **Windows 风格顺手操作**：真正的剪切/复制/粘贴（`⌘X` / `⌘C` / `⌘V`，含同名冲突确认）、`Enter` 打开、`Backspace` 返回上级、`F2` 原地重命名、`⌘⇧R` 批量重命名（替换 / 正则 / 前后缀 / 自动编号）、`⌘Z` 撤销栈。
- **核心配置文件置顶与标注**：支持对任意文件或目录置顶并添加自定义标注徽标（如 `核心配置`、`环境变量`、`生产配置`），对 `.env`、`.aws`、`.kube` 等隐藏配置文件置顶后即使隐藏点文件也保持可见，且支持 `⌘K` 按标注关键词直达。
- **右侧可折叠预览面板（`⌘I`）**：支持直接预览 PDF、图片、代码/纯文本（含自动换行与一键复制）、`.zip` / `.tar.gz` 压缩包内部目录，以及 Office 等系统的 QuickLook 预览；支持拖动边界调宽或收起。
- **`⌘K` 快速跳转与地址栏 `Tab` 补全**：`⌘K` / `⌘⇧P` 模糊搜索工作区、置顶标注文件、收藏目录、最近访问与常用命令；`⌘L` 编辑路径并支持 `Tab` 目录补全。
- **原生 macOS Finder 彩色标签**：直接读写系统 `URLResourceKey.tagNamesKey`，与访达双向互通，侧边栏支持按标签通过 `mdfind` 全盘筛选。
- **自动目录与 `.app` 体积计算**：`.app` 包通过 Spotlight 索引毫秒级读取体积，普通文件夹低优先级后台并发计算并缓存。
- **中英双语界面（实时切换）**：默认跟随 macOS 系统语言，也可在顶部 `...` 菜单或 `⌘K` 命令面板里一键切换 English / 简体中文，无需重启。
- **更多效率工具**：递归文件名（`fd`）与内容搜索（`rg`）、ZIP / `tar.gz` 压缩与解压、文件暂存架 / 中转站（`⌘B`）、`root` 权限应用移除直接调用系统管理员授权移入废纸篓。

---

## 环境要求

- macOS 14.0+（Apple Silicon / Intel）
- Xcode Command Line Tools（Swift 5.9+），无需完整版 Xcode
- 可选：`fd`、`ripgrep`（`rg`）用于加速递归子目录文件名与内容搜索（未安装时自动回退至内置遍历）

---

## 从源码编译安装

```bash
git clone https://github.com/mengxiangzhita/panefinder.git
cd panefinder

# 编译发布版并打包为 build/PaneFinder.app（含图标与本地自签名）
./build_app.sh

# 运行内置 10 项端到端自动化自测
./build/PaneFinder.app/Contents/MacOS/PaneFinder --self-test

# 安装到 /Applications 并启动
cp -R build/PaneFinder.app /Applications/PaneFinder.app
open /Applications/PaneFinder.app
```

---

## 常用快捷键

| 快捷键 | 功能 |
| --- | --- |
| `⌘1` / `⌘2` / `⌘3` / `⌘4` | 切换单栏 / 左右双栏 / 上下双栏 / 四窗格 |
| `⌘K` / `⌘⇧P` | 快速跳转与命令面板 |
| `⌘L` + `Tab` | 编辑地址栏并自动补全目录路径 |
| `Tab` | 切换活动窗格 |
| `⌘T` / `⌘W` | 新建 / 关闭当前窗格标签页 |
| `Enter` / `Backspace` | 打开项目 / 返回上一级目录 |
| `⌘X` / `⌘C` / `⌘V` | 剪切 / 复制 / 粘贴 |
| `F2` / `⌘⇧R` | 原地重命名 / 批量重命名 |
| `⌘Z` | 撤销上一步重命名 / 移动 / 复制 |
| `Delete` / `⌘⌫` | 移入废纸篓（需要权限时自动弹出系统授权） |
| `Space` / `⌘I` | QuickLook 大图预览 / 展开或收起右侧预览面板 |
| `⌘F` / `⌘⇧F` | 当前目录筛选 / 递归子目录深度搜索 |
| `⌘B` | 显示或隐藏文件暂存架 |
| `⌘⇧S` | 计算当前目录所有子文件夹大小并按大小排序 |
| `⌘⇧.` | 显示或隐藏隐藏文件 |
| `F5` / `⌘R` | 刷新当前目录 |

---

## License

[MIT](LICENSE)
