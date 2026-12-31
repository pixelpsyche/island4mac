<div align="center">

# island4mac

**把 MacBook 刘海变成原生 Swift 灵动岛——集音乐歌词、AI 编程代理监控、剪贴板历史、文件暂存架、Liquid Glass 液态玻璃与开放插件生态于一体。**

[![Release](https://img.shields.io/github/v/release/pixelpsyche/island4mac?style=flat-square&color=2F6BFF&labelColor=131315)](https://github.com/pixelpsyche/island4mac/releases/latest)
[![Platform](https://img.shields.io/badge/macOS-26%2B-131315?style=flat-square&labelColor=131315)](https://github.com/pixelpsyche/island4mac/releases/latest)
[![Swift](https://img.shields.io/badge/Built%20with-Swift-F05138?style=flat-square&labelColor=131315)](#从源码构建)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-1FC48B?style=flat-square&labelColor=131315)](./LICENSE)
[![Pixel Psyche](https://img.shields.io/badge/Studio-Pixel%20Psyche%20LLC-131315?style=flat-square&labelColor=131315)](https://software.pixelpsyche.com/island4mac/)

[English](./README.md) · **简体中文**

[下载 macOS DMG](https://github.com/pixelpsyche/island4mac/releases/latest/download/island4mac.dmg) · [产品主页](https://software.pixelpsyche.com/island4mac/) · [插件与 IslandKit](./plugins/README.md) · [插件协议规范](./spec/docs/04-plugin-protocol.md) · [架构文档](./spec/docs/03-architecture.md)

</div>

---

## 核心特性

- **音乐控制（Music）** — 实时展示正在播放的封面、播放控制、音频频谱与同步歌词（支持 LrcLib 与网易云歌词）。
- **AI 编程代理（Agents）** — 在刘海旁实时查看 **Claude Code**、**Codex** 与 **ZCode** 的任务进度，并可直接在灵动岛内响应权限确认弹窗。
- **剪贴板历史（Clipboard）** — 本地持久化保存文字与图片剪贴板记录，`⌥⌘V` 一键唤出、轻点即粘贴。
- **文件暂存架（Files）** — 将文件拖向刘海即可暂存，跨应用、跨桌面随拖随取。
- **Liquid Glass 与纯色主题** — 支持纯黑（及深灰 / 深蓝 / 深红）与贴合 macOS 控制中心质感的 **Liquid Glass 液态玻璃** 外观。
- **插件中心（Plugin Hub）** — 摄像头左右最多支持 6 个标签页。在 **Settings › Plugins** 中直接浏览官方插件目录、校验 SHA-256 一键安装和更新，或导入本地 `.zip`/目录插件。

---

## 安装使用

系统要求：**macOS 26.0 及以上**。

1. 下载 [**island4mac.dmg**](https://github.com/pixelpsyche/island4mac/releases/latest/download/island4mac.dmg)，打开后将 **island4mac.app** 拖入 **应用程序（Applications）**。
2. **首次启动提示**：目前发布包尚未经过 Apple 公证，首次打开时系统会弹窗提示无法验证开发者。请点击 **完成（Done）**，前往 **系统设置 › 隐私与安全性** 点击 *island4mac* 旁的 **仍要打开（Open Anyway）**，或在终端执行一次：
   ```bash
   xattr -dr com.apple.quarantine /Applications/island4mac.app
   ```
3. 按系统提示授予 **辅助功能（Accessibility）**（用于全局快捷键与全屏视频检测）和 **自动化（Automation）**（用于歌词、粘贴与终端聚焦）权限。

正式版每次启动会自动检查 GitHub 新版本，并在校验签名身份一致后自动原地更新。

---

## 快捷键与手势

| 操作 | 功能 |
| --- | --- |
| `⇧⌘Space` | 展开 / 收起灵动岛 |
| `⌥⌘Space` | 显示 / 隐藏灵动岛 |
| `⌥⌘V` | 直接打开剪贴板标签页 |
| 灵动岛上双指滑动 | 展开 / 收起 |

---

## 插件生态（`plugins/`）

主程序与插件生态已合并为单一仓库：**4 个内置插件**位于 [`BundledPlugins/`](./BundledPlugins/)，**8 个官方目录插件**与 **IslandKit Swift SDK** 位于 [`plugins/`](./plugins/)。

| 插件 | 目录 | 功能简介 |
| --- | --- | --- |
| **Music** *(内置)* | [`BundledPlugins/music`](./BundledPlugins/music) | 正在播放、专辑封面、频谱动效与同步歌词 |
| **Agents** *(内置)* | [`BundledPlugins/agents`](./BundledPlugins/agents) | Claude Code、Codex 与 ZCode 会话进度监控与权限审批 |
| **Clipboard** *(内置)* | [`BundledPlugins/clipboard`](./BundledPlugins/clipboard) | 本地文本与图片剪贴板历史，一键粘贴 |
| **Files** *(内置)* | [`BundledPlugins/files`](./BundledPlugins/files) | 刘海拖放文件暂存架 |
| **Battery** | [`plugins/battery`](./plugins/battery) | Mac 与蓝牙设备电量监控及低电量提醒 |
| **Timer** | [`plugins/timer`](./plugins/timer) | 刘海倒计时，支持预设时长、自定义与暂停/继续 |
| **System** | [`plugins/system-monitor`](./plugins/system-monitor) | CPU、内存、网络、磁盘占用与最忙进程一览 |
| **Storage** | [`plugins/storage`](./plugins/storage) | macOS「系统数据」按风险分级透视与清理 |
| **Notes** | [`plugins/notes`](./plugins/notes) | 随手记事板，支持输入或拖入文字、链接与文件，点击即复制 |
| **Wi-Fi Helper** | [`plugins/wifi-helper`](./plugins/wifi-helper) | 自动定位公共 Wi-Fi 登录页并清理阻塞网络的 TUN/代理/DNS |
| **GitHub Status** | [`plugins/github-status`](./plugins/github-status) | 每 5 分钟刷新 GitHub 官方服务状态 |
| **Clash** *(Go)* | [`plugins/mihomac`](./plugins/mihomac) | 基于 Go 协议插件的 Clash Verge 核心状态、模式、规则与节点健康监控 |

### 编写你自己的插件

插件只声明「展示什么（*what*）」，不操心「怎么画（*how*）」——所有界面由灵动岛统一以原生风格渲染。你可以用 Swift 声明式 SDK **IslandKit** 快速开发，也可以用任意语言（Go / Python / Rust / Node）通过标准输入输出 JSON 行协议接入（详见 [插件协议规范](./spec/docs/04-plugin-protocol.md)）。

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

完整 IslandKit API（`@State`、`@Stored`、`@Preference`、`@Fetched`、按需时间线、`Island.sudo`、`Card`、`Media` 与 CI 自动发布流程）请参见 [`plugins/README.md`](./plugins/README.md)。

---

## 从源码构建

需要 **macOS 26.0+** 与 **Xcode 26**。合并为单仓库后，无需再额外 clone 任何相邻仓库：

```bash
git clone https://github.com/pixelpsyche/island4mac.git
cd island4mac
./Launch.command
```

运行 `Launch.command` 会自动以 ad-hoc 签名构建独立的开发版 **island4mac Dev**（输出至 `build/`）并启动，不会干扰你已安装正式版的配置与数据；也可以直接用 Xcode 打开 `island4mac.xcodeproj` 运行 `island4mac` scheme。

完整架构与开发规范见 [`spec/`](./spec/README.md)。

---

## 致谢与灵感来源

**Inspired by:** from [boring.notch](https://github.com/TheBoredTeam/boring.notch) (GPL-3.0), by way of [mac-dynamic-island](https://github.com/RayTracingON/mac-dynamic-island).

灵动岛的窗口物理动效、拖拽检测与媒体播放基础源自 **boring.notch**（GPL-3.0），经由 **mac-dynamic-island** 演化而来，并由 **[Pixel Psyche LLC](https://pixelpsyche.com)** 彻底重构为纯 Swift 模块化插件中心。

## 开源协议

本项目继续遵循 **GNU General Public License v3.0 (GPL-3.0)** 协议开源，完整条款见 [LICENSE](./LICENSE)。
