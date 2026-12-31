<div align="center">

<img src="./island4mac/Resources/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="96" height="96" alt="island4mac App Icon" />

# island4mac

**AI-native macOS Dynamic Island in pure Swift — 23 MB idle footprint, Liquid Glass, coding agents, music & lyrics, clipboard history, file shelf, and an open plugin ecosystem.**

[![Release](https://img.shields.io/github/v/release/pixelpsyche/island4mac?style=flat-square&color=2F6BFF&labelColor=131315)](https://github.com/pixelpsyche/island4mac/releases/latest)
[![Apple Notarized](https://img.shields.io/badge/Apple-Notarized%20%26%20Stapled-131315?style=flat-square&labelColor=131315)](https://github.com/pixelpsyche/island4mac/releases/latest)
[![Homebrew Cask](https://img.shields.io/badge/Homebrew-Cask-2F6BFF?style=flat-square&labelColor=131315)](https://github.com/pixelpsyche/homebrew-tap)
[![Platform](https://img.shields.io/badge/macOS-26%2B-131315?style=flat-square&labelColor=131315)](https://github.com/pixelpsyche/island4mac/releases/latest)
[![Swift](https://img.shields.io/badge/Pure-Swift-F05138?style=flat-square&labelColor=131315)](#build-from-source)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-1FC48B?style=flat-square&labelColor=131315)](./LICENSE)

**English** · [简体中文](./README.zh-CN.md)

[Download macOS DMG (3.5 MB)](https://github.com/pixelpsyche/island4mac/releases/latest/download/island4mac.dmg) · [Homebrew Cask](https://github.com/pixelpsyche/homebrew-tap) · [Website](https://software.pixelpsyche.com/island4mac/) · [Plugins & IslandKit](./plugins/README.md) · [Plugin Protocol](./spec/docs/04-plugin-protocol.md)

</div>

---

## Why island4mac 2.0?

| Metric | island4mac 2.0 |
| --- | --- |
| **Idle Physical Memory (`footprint`)** | **~23 MB** total · `< 0.35 MB` GPU/image memory · **0 built-in child processes** |
| **Idle Refresh / Wakeups** | **0 Hz** when paused or collapsed · automatic `malloc_zone_pressure_relief` after 5 s idle |
| **AI-Native Coding Agents** | **Claude Code**, **Codex**, **Gemini CLI**, **Cursor**, **ZCode** + custom CLI hooks |
| **Architecture** | **100% pure Swift** (zero Electron, zero third-party deps) · 3.5 MB notarized DMG · GitHub Releases auto-updater |
| **Signing & Trust** | **Developer ID signed & Apple notarized** by **Pixel Psyche LLC (`3K364SBQT3`)** |

---

## Highlights

- **AI-Native Notch Hub** — Live session status beside the notch for **Claude Code**, **Codex**, **Gemini CLI**, **Cursor**, **ZCode**, and any custom CLI agent (`island-agent` / `island-claude-hook`). Shows active tool + elapsed time + multi-agent queue (`+N`), answers permission prompts and multi-step questions right inside the island, and connects all detected agents in one click. Pure event-driven Unix domain socket (0% idle CPU).
- **Engineered for Near-Zero Idle Overhead** — All 4 built-in modules (**Agents**, **Music**, **Clipboard**, **Files**) run natively in-process with zero persistent helper child processes. Expanded SwiftUI views and `NSGlassEffectView` backdrop surfaces unmount on collapse, adaptive clipboard polling pauses on sleep/lock, image bytes stay on disk only, and idle caches purge automatically after 5 seconds.
- **Music & Synced Lyrics** — Live Now Playing with downscaled artwork, playback controls, audio visualizer (0 Hz when paused), and synced lyrics (LRCLIB & NetEase).
- **Clipboard History & File Shelf** — Persistent local text & image clipboard (`⌥⌘V` one-tap paste) plus a lazy on-demand drag-and-drop shelf right beside the camera.
- **Liquid Glass & Solid Themes** — Matte black (plus dark gray, deep blue, deep red) or translucent **Liquid Glass** matching macOS Control Center.
- **Open Plugin Ecosystem** — Up to 6 tabs (3 on each side of the camera). Install SHA-256-verified plugins in **Settings › Plugins**; external on-demand plugins sleep to **0 MB** between runs.

---

## Install

Requires **macOS 26.0 or later** (Apple Silicon). Signed with Developer ID and notarized by Apple — opens cleanly with zero Gatekeeper warnings.

### Homebrew (recommended)

```bash
brew install --cask pixelpsyche/tap/island4mac
```

### Direct Download

1. Download [**island4mac-2.0.1.dmg**](https://github.com/pixelpsyche/island4mac/releases/latest/download/island4mac.dmg) (`3.5 MB`, Apple notarized), open it, and drag **island4mac.app** into **Applications**.
2. On first launch, grant **Accessibility** (global hotkeys & full-screen video detection) and **Automation** (lyrics, paste, terminal focus).

Release builds check GitHub on launch and verify update signatures against Pixel Psyche LLC's signing requirement before updating in place.

---

## Shortcuts & Gestures

| Input | Action |
| --- | --- |
| `⇧⌘Space` | Open or close the island |
| `⌥⌘Space` | Show or hide the island |
| `⌥⌘V` | Open the Clipboard tab |
| Two-finger swipe on the island | Open or close |

---

## Built-In Modules & Plugin Catalog (`plugins/`)

Everything lives in one monorepo: **4 native in-process built-in modules** (`BundledPlugins/` + `Drivers/`) and **8 official catalog plugins** plus the **IslandKit Swift SDK** under [`plugins/`](./plugins/).

| Module / Plugin | Path | Summary |
| --- | --- | --- |
| **Agents** *(in-process)* | [`BundledPlugins/agents`](./BundledPlugins/agents) | Claude Code, Codex, Gemini CLI, Cursor, ZCode & custom CLI hooks |
| **Music** *(in-process)* | [`BundledPlugins/music`](./BundledPlugins/music) | Now playing, artwork, spectrum visualizer, and synced lyrics |
| **Clipboard** *(in-process)* | [`BundledPlugins/clipboard`](./BundledPlugins/clipboard) | Disk-backed text & image clipboard history with adaptive polling |
| **Files** *(in-process)* | [`BundledPlugins/files`](./BundledPlugins/files) | Lazy on-demand drag-and-drop file shelf beside the camera |
| **Battery** | [`plugins/battery`](./plugins/battery) | Mac & Bluetooth device batteries with low-battery alerts |
| **Timer** | [`plugins/timer`](./plugins/timer) | Notch countdown with presets, custom durations, and pause/resume |
| **System** | [`plugins/system-monitor`](./plugins/system-monitor) | CPU, memory, network, disk, and busiest apps |
| **Storage** | [`plugins/storage`](./plugins/storage) | macOS System Data inspector rated by risk with guided cleanup |
| **Notes** | [`plugins/notes`](./plugins/notes) | Quick scratchpad for text, links, and dropped files |
| **Wi-Fi Helper** | [`plugins/wifi-helper`](./plugins/wifi-helper) | Finds captive portals and clears blocking TUN/proxy/DNS state |
| **GitHub Status** | [`plugins/github-status`](./plugins/github-status) | Live GitHub service status refreshed every 5 minutes |
| **Clash** *(Go)* | [`plugins/mihomac`](./plugins/mihomac) | Clash Verge core, mode, rules, and node health via Go protocol plugin |

### Write Your Own Plugin

A plugin declares *what* to show, never *how* — the island renders every plugin natively in its own theme and layout. Write plugins declaratively in Swift with **IslandKit**, or in any language (Go, Python, Rust, Node) over JSON-lines stdio ([Protocol Spec](./spec/docs/04-plugin-protocol.md)).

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

See [`plugins/README.md`](./plugins/README.md) for the complete IslandKit API (`@State`, `@Stored`, `@Preference`, `@Fetched`, on-demand timelines, `Island.sudo`, `Card`, `Media`, and CI publishing).

---

## Build from Source

Requires **macOS 26.0+** and **Xcode 26**. No external dependencies or sibling repositories required:

```bash
git clone https://github.com/pixelpsyche/island4mac.git
cd island4mac
open island4mac.xcodeproj
```

Or run `xcodebuild -project island4mac.xcodeproj -scheme island4mac build`. Design and architecture docs live under [`spec/`](./spec/README.md).

---

## Credits & Inspiration

**Inspired by:** from [boring.notch](https://github.com/TheBoredTeam/boring.notch) (GPL-3.0), by way of [mac-dynamic-island](https://github.com/RayTracingON/mac-dynamic-island).

The island's window physics, drag detection, and now-playing foundation originate from **boring.notch** (GPL-3.0), by way of **mac-dynamic-island**, re-architected into an AI-native, low-memory pure-Swift plugin hub by **[Pixel Psyche LLC](https://pixelpsyche.com)**.

## License

Licensed under the **GNU General Public License v3.0** — see [LICENSE](./LICENSE) for full details.
