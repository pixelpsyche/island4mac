<div align="center">

# island4mac

**Turn your MacBook notch into a native Swift Dynamic Island — with music, coding agents, clipboard history, a file shelf, Liquid Glass, and an open plugin ecosystem.**

[![Release](https://img.shields.io/github/v/release/pixelpsyche/island4mac?style=flat-square&color=2F6BFF&labelColor=131315)](https://github.com/pixelpsyche/island4mac/releases/latest)
[![Platform](https://img.shields.io/badge/macOS-26%2B-131315?style=flat-square&labelColor=131315)](https://github.com/pixelpsyche/island4mac/releases/latest)
[![Swift](https://img.shields.io/badge/Built%20with-Swift-F05138?style=flat-square&labelColor=131315)](#build-from-source)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-1FC48B?style=flat-square&labelColor=131315)](./LICENSE)
[![Pixel Psyche](https://img.shields.io/badge/Studio-Pixel%20Psyche%20LLC-131315?style=flat-square&labelColor=131315)](https://software.pixelpsyche.com/island4mac/)

**English** · [简体中文](./README.zh-CN.md)

[Download macOS DMG](https://github.com/pixelpsyche/island4mac/releases/latest/download/island4mac.dmg) · [Website](https://software.pixelpsyche.com/island4mac/) · [Plugins & IslandKit](./plugins/README.md) · [Plugin Protocol](./spec/docs/04-plugin-protocol.md) · [Architecture](./spec/docs/03-architecture.md)

</div>

---

## Highlights

- **Music** — Live Now Playing with album artwork, playback controls, audio visualizer, and synced lyrics (LrcLib & NetEase).
- **Coding Agents** — Live progress from **Claude Code**, **Codex**, and **ZCode** right beside the notch, with interactive permission prompts answered directly in the island.
- **Clipboard** — Persistent local clipboard history for text and images, opened anytime via `⌥⌘V` with one-tap paste.
- **Files** — Drag-and-drop shelf in the notch for holding and moving files across apps and Spaces.
- **Liquid Glass & Solid Themes** — Switch between matte black (or dark gray / deep blue / deep red) and translucent **Liquid Glass** matching macOS Control Center.
- **Plugin Hub** — Up to 6 tabs (three on each side of the camera). Browse, install, and SHA-256-verify plugins directly in **Settings › Plugins**, or install local `.zip`/folder plugins with one click.

---

## Install

Requires **macOS 26.0 or later**.

1. Download [**island4mac.dmg**](https://github.com/pixelpsyche/island4mac/releases/latest/download/island4mac.dmg), open it, and drag **island4mac.app** to **Applications**.
2. **First launch:** Because releases are not Apple-notarized yet, macOS shows a security warning on first open. Click **Done**, then go to **System Settings › Privacy & Security** and click **Open Anyway** beside *island4mac* — or clear the quarantine attribute once in Terminal:
   ```bash
   xattr -dr com.apple.quarantine /Applications/island4mac.app
   ```
3. When prompted, allow **Accessibility** (global hotkeys & full-screen detection) and **Automation** (lyrics, paste, terminal focus).

Release builds automatically check GitHub on launch and verify update signatures before replacing the app in place.

---

## Shortcuts & Gestures

| Input | Action |
| --- | --- |
| `⇧⌘Space` | Open or close the island |
| `⌥⌘Space` | Show or hide the island |
| `⌥⌘V` | Open the Clipboard tab |
| Two-finger swipe on the island | Open or close |

---

## Plugin Ecosystem (`plugins/`)

Everything now lives in one monorepo: **4 bundled plugins** (`BundledPlugins/`) ship inside the app, and **8 official catalog plugins** plus the **IslandKit Swift SDK** live under [`plugins/`](./plugins/).

| Plugin | Folder | Summary |
| --- | --- | --- |
| **Music** *(bundled)* | [`BundledPlugins/music`](./BundledPlugins/music) | Now playing, artwork, spectrum visualizer, and synced lyrics |
| **Agents** *(bundled)* | [`BundledPlugins/agents`](./BundledPlugins/agents) | Claude Code, Codex & ZCode session monitor and permission prompts |
| **Clipboard** *(bundled)* | [`BundledPlugins/clipboard`](./BundledPlugins/clipboard) | Local text & image clipboard history with quick paste |
| **Files** *(bundled)* | [`BundledPlugins/files`](./BundledPlugins/files) | Drag-and-drop file shelf beside the camera |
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
./Launch.command
```

`Launch.command` builds the separate **island4mac Dev** app (`build/`) signed ad hoc and launches it without touching your installed release settings. You can also open `island4mac.xcodeproj` in Xcode and run the `island4mac` scheme.

Design & engineering documentation lives under [`spec/`](./spec/README.md).

---

## Credits & Inspiration

**Inspired by:** from [boring.notch](https://github.com/TheBoredTeam/boring.notch) (GPL-3.0), by way of [mac-dynamic-island](https://github.com/RayTracingON/mac-dynamic-island).

The island's window physics, drag detection, and now-playing foundation originate from **boring.notch** (GPL-3.0), by way of **mac-dynamic-island**, re-architected into a modular Swift plugin hub by **[Pixel Psyche LLC](https://pixelpsyche.com)**.

## License

Licensed under the **GNU General Public License v3.0** — see [LICENSE](./LICENSE) for full details.
