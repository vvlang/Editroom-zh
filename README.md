<p align="center"><img src="docs/readme-icon.png" width="108" alt="Editroom 图标"></p>

# Editroom 中文汉化版

专为 Mac 打造的轻量、高速且功能强大的视频剪辑工具。免费、开源，完全由你掌控。

> 本仓库为开源项目 [robbietilton/Editroom](https://github.com/robbietilton/Editroom) 的简体中文汉化版，由 **VVLANG** 维护开发，并通过 GitHub Actions 自动构建发布 macOS DMG 安装包。

Editroom 在仅约 7.5 MB 的轻巧体积内集成了专业剪辑所需的核心功能——调色、变速曲线、转场、音频混音、响度标准化以及任意画幅导出，无需代理或缓冲即可流畅实时播放 4K 素材。只需说出你的想法，就能让 Claude、ChatGPT 或你的 Mac 本地模型为你自动剪辑。

![Editroom](docs/screenshot.webp)

## 安装方法

前往 [GitHub Releases](https://github.com/vvlang/Editroom-zh/releases/latest) 下载最新的 `.dmg` 安装包，双击打开后将 **Editroom** 拖入 **应用程序（Applications）** 文件夹即可。

> **首次打开提示**：由于 GitHub Actions 自动构建的社区汉化版未使用 Apple Developer ID 签名与公证，若 macOS 提示“已损坏”或“无法验证开发者”，请在终端运行以下命令后重新打开：
> ```bash
> xattr -cr /Applications/Editroom.app
> ```

## 功能特性

### 剪辑
- 从剪辑到导出全程 4K 实时流畅，无需卡顿、缓冲或生成代理文件
- 支持几乎所有格式：iPhone、佳能、索尼、尼康、富士等拍摄素材，以及 macOS 原生不支持的格式（MXF、MKV、WebM 等）
- 标记与入点/出点：快速标记精彩瞬间，并支持仅针对区间剪辑或导出
- 分割、波纹删除、关闭空隙、分离音频、制作副本、定格帧与倒放
- 支持任意数量的视频与音频轨道及自定义轨道命名，内置文字标题（含字间距、描边与多角度阴影）与纯色背景
- 支持带 Alpha 透明通道的视频叠加层（ProRes 4444 与带 Alpha 的 HEVC），播放、浏览与导出全程保留透明效果
- 支持自定义全部键盘快捷键

### 调色与效果
- 专业调色：支持 Apple Log 全动态范围调节、载入自定义 `.cube` 3D LUT 或选用内置胶片风格，精细调节色轮、曝光、对比度、色温、色调与饱和度
- 视频示波器：在检视器旁实时显示波形图、RGB 分量图与矢量示波器，支持 SDR 与 HDR
- 效果系统：支持色相/饱和度、色阶（含黑场/中间调/白场直方图交互）、胶片颗粒、混合模式（悬停实时预览）、圆角/羽化遮罩、绿幕/蓝幕抠像与投影
- 变换关键帧动画：支持缩放与 X/Y 位置关键帧动画曲线，可精确输入起点/终点数值
- 支持在不同片段间一键拷贝和粘贴属性或调色（`⌘⇧C` / `⌘⇧V`）

### 速度与转场
- 变速曲线（Speed Ramp）：平滑减速突出重点，再自然恢复正常速度
- 片段间支持叠化、淡至黑色与划像转场，并可在时间线上直接拖拽调整时长
- 支持画面与声音淡入淡出，可选多种淡入淡出曲线

### 音频
- 人声隔离（Voice Isolation）：一键分离背景噪声并平滑调节人声隔离强度
- 音频均衡器（Equalizer）：支持「清晰人声」「背景音乐」「饱满浑厚」「清脆明亮」「电话音效」预设，或自由调节低音、中音、高音与低切
- 音乐卡点：自动对齐背景音乐节拍完成切换
- 分轨独奏（Solo）、静音（Mute）、自动闪避（Duck Under）与独立音量电平表
- 一键均衡多个音频片段的音量电平

### 导出
- 响度目标预设：内置适配网络/YouTube（-14 LUFS）、播客（-16 LUFS）、广播电视（-23 LUFS）的响度标准，配备真峰值限制器并显示实际达成响度
- 任意画幅导出：一键将横屏工程裁剪为竖屏 9:16、方形 1:1 或人像 4:5，并可拖拽调整画面构图区域
- 支持在 **设置 › 通用 › 导出** 中开启 **FCPXML 1.10 时间线导出**，便于导入 Final Cut Pro 或 DaVinci Resolve 继续后期制作

### 精准定位素材
- 智能场景搜索：按画面中的人物、场景或物体搜索素材
- 本地语音转写与字幕：自动识别人声对白，支持按台词搜索片段及自动生成时间线字幕

### 魔法剪辑（Magic）
用自然语言描述你想制作的视频，看它自动在时间线上完成剪辑，支持四种模式（可在 **设置 › 魔法剪辑** 中自由勾选显示）：

- **Claude** — 直接使用你现有的 Claude 订阅（通过 Claude 应用 / Claude Code）
- **ChatGPT** — 直接使用你现有的 ChatGPT 订阅（通过 ChatGPT / Codex）
- **Gemini** — 直接使用你现有的 Google 订阅（通过 Antigravity / Antigravity CLI）
- **本地** — 完全在你的 Mac 上借助 Apple 智能本地运行，数据不出本机

支持使用 `@` 引用指定素材、文件夹、片段、标记或 `@playhead` 播放头位置。每次魔法剪辑均可一键撤销。

### 支持 AI 智能体协作（MCP）
- 可在 **设置 › 魔法剪辑** 中一键连接 **Antigravity**、**Claude** 或 **ChatGPT**，让 AI 通过 MCP 协议直接编辑打开的项目，并在时间线上实时显示专属光标，无需 API Key。
- Antigravity 一键连接会自动配置 `~/.gemini/config/mcp_config.json`，支持通过 `Editroom --mcp` 按需自动唤起并实时剪辑。

## 系统要求

- Apple 芯片 Mac，macOS 14 或更高版本
- 魔法剪辑的“本地”自然语言模式需要支持 Apple 智能的 Mac（macOS 26 或更高版本）
- 魔法剪辑的 Claude / ChatGPT 模式需本机已安装并登录对应应用
- 从源码构建需要 Xcode 27 或更高版本

## 自动构建与发布

本仓库配置了 GitHub Actions 工作流 [`.github/workflows/release.yml`](.github/workflows/release.yml)：
- 每次推送到 `main` 分支、推送 `v*` 标签，或在 Actions 页面手动触发时，会自动在 Apple Silicon Xcode 27 环境下编译 Release 版本、打包 DMG 并同步发布到 GitHub Releases。

## 版权与开源许可

- **中文版本开发者**：[VVLANG](https://github.com/vvlang/Editroom-zh)（Copyright © 2026 VVLANG）
- **原版项目与协议**：基于 [robbietilton/Editroom](https://github.com/robbietilton/Editroom)，遵循 MIT 协议 — 详见 [LICENSE](LICENSE)。

Editroom 内置 [FFmpeg](https://ffmpeg.org) 9.1（基于 GNU LGPL 2.1 或更高版本授权），以独立进程运行用于解码 macOS 原生不支持的格式，详见 [Vendor/ffmpeg](Vendor/ffmpeg/README.md)。更新框架基于 [Sparkle](https://sparkle-project.org)（MIT）。
