<div align="center">

<img src="./island4mac/Resources/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="96" height="96" alt="island4mac App Icon" />

# island4mac

**纯 Swift 原生 AI-Native macOS 灵动岛——闲置仅 23 MB 物理内存、Liquid Glass 液态玻璃、多 AI 编程代理监控、音乐歌词、剪贴板、文件暂存架与开放插件生态。**

[![Release](https://img.shields.io/github/v/release/pixelpsyche/island4mac?style=flat-square&color=2F6BFF&labelColor=131315)](https://github.com/pixelpsyche/island4mac/releases/latest)
[![Apple Notarized](https://img.shields.io/badge/Apple-Notarized%20%26%20Stapled-131315?style=flat-square&labelColor=131315)](https://github.com/pixelpsyche/island4mac/releases/latest)
[![Homebrew Cask](https://img.shields.io/badge/Homebrew-Cask-2F6BFF?style=flat-square&labelColor=131315)](https://github.com/pixelpsyche/homebrew-tap)
[![Platform](https://img.shields.io/badge/macOS-26%2B-131315?style=flat-square&labelColor=131315)](https://github.com/pixelpsyche/island4mac/releases/latest)
[![Swift](https://img.shields.io/badge/Pure-Swift-F05138?style=flat-square&labelColor=131315)](#从源码构建)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-1FC48B?style=flat-square&labelColor=131315)](./LICENSE)

[English](./README.md) · **简体中文**

[下载 macOS DMG (3.5 MB)](https://github.com/pixelpsyche/island4mac/releases/latest/download/island4mac.dmg) · [Homebrew Cask](https://github.com/pixelpsyche/homebrew-tap) · [产品主页](https://software.pixelpsyche.com/island4mac/) · [插件与 IslandKit](./plugins/README.md) · [插件协议规范](./spec/docs/04-plugin-protocol.md)

</div>

---

## 为什么选择 island4mac 2.0？

| 指标 | island4mac 2.0 |
| --- | --- |
| **实测闲置物理内存（`footprint`）** | 总计约 **23 MB** · GPU/图片缓存 `< 0.35 MB` · **0 个常驻内置子进程** |
| **闲置刷新与唤醒** | 折叠/暂停时 **0 Hz** 动画 · 折叠闲置 5 秒自动触发 `malloc_zone_pressure_relief` 回收 |
| **AI Native 多代理支持** | **Claude Code**、**Codex**、**Gemini CLI**、**Cursor**、**ZCode** + 通用自定义 CLI Hook |
| **技术栈与体积** | **100% 纯 Swift 原生**（零 Electron、零第三方依赖）· 仅 3.5 MB 公证 DMG · 内置 GitHub Releases 自动更新 |
| **签名与安全** | **Pixel Psyche LLC (`3K364SBQT3`) Developer ID 签名 + Apple 官方公证装订** |

---

## 核心特性

- **AI Native 刘海中枢** — 在刘海旁实时监控 **Claude Code**、**Codex**、**Gemini CLI**、**Cursor**、**ZCode** 以及任意自定义 CLI 代理（`island-agent` / `island-claude-hook`）。实时展示当前工具名、耗时与多会话队列（`+N`），直接在灵动岛内响应权限审批与多步提问，支持一键“连接全部已检测代理”。纯事件驱动 Unix Socket（无会话时 0% CPU、零定时器）。
- **极致低内存架构** — 4 大内置模块（**Agents**、**Music**、**Clipboard**、**Files**）全部改为进程内原生驱动，彻底消除 4 个常驻子进程内存开销；折叠时完全卸载 SwiftUI 展开树与 `NSGlassEffectView` 显存层；剪贴板图片仅落盘不驻留内存，息屏/锁屏自动挂起轮询；折叠闲置 5 秒自动清理缓存并向系统归还脏页。
- **音乐控制与同步歌词** — 实时封面（MediaRemote 端自动缩放压缩）、播放控制、暂停即停的频谱动效与同步歌词（LRCLIB / 网易云）。
- **剪贴板历史与文件暂存架** — 磁盘持久化文本/图片剪贴板（`⌥⌘V` 一键粘贴）与纯按需加载的刘海拖放文件架。
- **Liquid Glass 与纯色主题** — 支持纯黑（及深灰 / 深蓝 / 深红）与贴合 macOS 控制中心质感的 **Liquid Glass 液态玻璃** 外观。
- **开放插件生态** — 摄像头左右最多支持 6 个标签页；**Settings › Plugins** 内置 SHA-256 校验安装与更新；外部按需插件空闲 15 秒自动休眠回落至 **0 MB**。

---

## 安装使用

系统要求：**macOS 26.0 及以上**（Apple Silicon）。已由 **Pixel Psyche LLC** 使用 Apple Developer ID 签名并通过 **Apple 官方公证装订**，开箱即用、零 Gatekeeper 拦截弹窗。

### Homebrew 安装（推荐）

```bash
brew install --cask pixelpsyche/tap/island4mac
```

### 直接下载 DMG

1. 下载 [**island4mac-2.0.1.dmg**](https://github.com/pixelpsyche/island4mac/releases/latest/download/island4mac.dmg)（`3.5 MB`，Apple 已公证），打开后将 **island4mac.app** 拖入 **应用程序（Applications）**。
2. 首次启动按系统提示授予 **辅助功能（Accessibility）**（全局快捷键与全屏视频避让）与 **自动化（Automation）**（歌词、粘贴与终端聚焦）权限即可。

正式版每次启动会自动检查 GitHub 新版本，并在校验与 Pixel Psyche LLC 签名身份一致后原地更新。

---

## 快捷键与手势

| 操作 | 功能 |
| --- | --- |
| `⇧⌘Space` | 展开 / 收起灵动岛 |
| `⌥⌘Space` | 显示 / 隐藏灵动岛 |
| `⌥⌘V` | 直接打开剪贴板标签页 |
| 灵动岛上双指滑动 | 展开 / 收起 |

---

## 内置模块与官方插件目录（`plugins/`）

主程序与插件生态已合并为单一仓库：**4 个进程内原生模块**位于 [`BundledPlugins/`](./BundledPlugins/)，**8 个官方目录插件**与 **IslandKit Swift SDK** 位于 [`plugins/`](./plugins/)。

| 模块 / 插件 | 目录 | 功能简介 |
| --- | --- | --- |
| **Agents** *(进程内)* | [`BundledPlugins/agents`](./BundledPlugins/agents) | Claude Code、Codex、Gemini CLI、Cursor、ZCode 与自定义 CLI 代理 |
| **Music** *(进程内)* | [`BundledPlugins/music`](./BundledPlugins/music) | 正在播放、压缩封面、频谱动效与同步歌词 |
| **Clipboard** *(进程内)* | [`BundledPlugins/clipboard`](./BundledPlugins/clipboard) | 磁盘化文本/图片剪贴板历史、自适应休眠轮询 |
| **Files** *(进程内)* | [`BundledPlugins/files`](./BundledPlugins/files) | 纯按需加载的刘海拖放文件暂存架 |
| **Battery** | [`plugins/battery`](./plugins/battery) | Mac 与蓝牙设备电量监控及低电量提醒 |
| **Timer** | [`plugins/timer`](./plugins/timer) | 刘海倒计时，支持预设时长、自定义与暂停/继续 |
| **System** | [`plugins/system-monitor`](./plugins/system-monitor) | CPU、内存、网络、磁盘占用与最忙进程一览 |
| **Storage** | [`plugins/storage`](./plugins/storage) | macOS「系统数据」按风险分级透视与清理 |
| **Notes** | [`plugins/notes`](./plugins/notes) | 随手记事板，支持输入或拖入文字、链接与文件，点击即复制 |
| **Wi-Fi Helper** | [`plugins/wifi-helper`](./plugins/wifi-helper) | 自动定位公共 Wi-Fi 登录页并清理阻塞网络的 TUN/代理/DNS |
| **GitHub Status** | [`plugins/github-status`](./plugins/github-status) | 每 5 分钟刷新 GitHub 官方服务状态 |
| **Clash** *(Go)* | [`plugins/mihomac`](./plugins/mihomac) | 基于 Go 协议插件的 Clash Verge 核心状态、模式、规则与节点健康监控 |

### 编写你自己的插件

插件只声明「展示什么（*what*）」，不操心「怎么画（*how*）」——所有界面由灵动岛统一以原生风格渲染。可以用 Swift 声明式 SDK **IslandKit** 快速开发，也可以用任意语言（Go / Python / Rust / Node）通过标准输入输出 JSON 行协议接入（详见 [插件协议规范](./spec/docs/04-plugin-protocol.md)）。

```swift
import IslandKit

@main
struct HelloPlugin: IslandPlugin {
    static let id = "hello"
    static let name = "Hello"
    static let symbol = "sparkles"
    static let version = "1.0.0"

    @State var count = 0

    var body: some IslandContent {
        if count > 0 { Compact(symbol: Self.symbol, text: "\(count)") }
        Row("Tapped \(count) times", symbol: "hand.tap") { count += 1 }
        Button("Reset", symbol: "arrow.counterclockwise") { count = 0 }
    }
}
```

```bash
cd plugins
swift build -c release --product island-plugin
.build/release/island-plugin new my-plugin
cd my-plugin && ../.build/release/island-plugin dev
```

完整 IslandKit API 请参见 [`plugins/README.md`](./plugins/README.md)。

---

## 从源码构建

需要 **macOS 26.0+** 与 **Xcode 26**。合并为单仓库后，无需再额外 clone 任何相邻仓库：

```bash
git clone https://github.com/pixelpsyche/island4mac.git
cd island4mac
open island4mac.xcodeproj
```

完整架构与开发规范见 [`spec/`](./spec/README.md)。

---

## 致谢与灵感来源

**Inspired by:** from [boring.notch](https://github.com/TheBoredTeam/boring.notch) (GPL-3.0), by way of [mac-dynamic-island](https://github.com/RayTracingON/mac-dynamic-island).

灵动岛的窗口物理动效、拖拽检测与媒体播放基础源自 **boring.notch**（GPL-3.0），经由 **mac-dynamic-island** 演化而来，并由 **[Pixel Psyche LLC](https://pixelpsyche.com)** 彻底重构为 AI 原生、极低内存占用的纯 Swift 模块化插件中心。

## 开源协议

本项目遵循 **GNU General Public License v3.0 (GPL-3.0)** 协议开源，完整条款见 [LICENSE](./LICENSE)。
