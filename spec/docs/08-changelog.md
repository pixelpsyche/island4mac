# Changelog

What changed in each release, newest first, for users. Every release adds its section before it is published: `Release.command --publish` uses it as the release notes and refuses a version without one (`spec/skills/release`).

## 2.0.0

Signed with Developer ID and Apple-notarized by **Pixel Psyche LLC (`3K364SBQT3`)** under `com.pixelpsyche.island4mac`.

- **Near-zero idle memory (~23 MB `phys_footprint`):** all four built-in modules (`Agents`, `Music`, `Clipboard`, `Files`) run natively in-process with 0 built-in child processes, 0 Hz idle animations, disk-backed clipboard images, collapsed SwiftUI & `NSGlassEffectView` unmounting, MediaRemote artwork downscaling, and automatic 5 s idle memory purge (`malloc_zone_pressure_relief`)
- **AI-Native multi-agent hub:** first-class hooks for **Claude Code**, **Codex**, **Gemini CLI**, **Cursor**, **ZCode**, and custom CLI hooks (`island-agent` / `island-claude-hook`), with one-click **Connect all detected**, live active-tool compact status, and zero-timer idle socket handling
- **Native macOS AppIcon & Apple Notarization:** crisp Liquid Glass obsidian squircle AppIcon, 3.3 MB ULFO DMG, zero Gatekeeper warnings, and Homebrew Cask (`brew install --cask pixelpsyche/tap/island4mac`)
- **Single monorepo:** merged `plugins/` (`IslandKit`, `island-plugin` CLI, catalog `index.json`, and all 8 official plugins) into `pixelpsyche/island4mac` under GPL-3.0
- **Plugin Hub & Protocol 8:** checksum-verified installs, Update All, Install from File, offline catalog cache, on-demand `.shown.json` persistence, and Keychain-backed administrator access (`needs: ["admin"]`)

## 1.1.0

First release on GitHub.

- Music, Agents, Clipboard and Files in the notch, in black or Liquid Glass, with plugins for more
- Installs from a DMG, and checks for a newer release each time it starts and offers to install it
