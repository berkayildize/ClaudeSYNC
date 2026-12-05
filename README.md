<p align="center">
  <img src="docs/assets/hero-banner.png" alt="ClaudeSYNC — Universal Local Session Bridge for Claude Code, Google Antigravity & ChatGPT Codex" width="100%" />
</p>

<p align="center">
  <a href="https://github.com/berkayildize/ClaudeSYNC/releases/latest">
    <img src="https://img.shields.io/badge/Download-macOS%20DMG%20v0.1.0%20(2.1%20MB)-D97757?style=for-the-badge&logo=apple&logoColor=white" alt="Download macOS DMG v0.1.0" />
  </a>
  <img src="https://img.shields.io/badge/Bridge-Claude%20%E2%86%94%20Antigravity%20%E2%86%94%20Codex-15161B?style=for-the-badge" alt="Claude Antigravity Codex Bridge" />
  <img src="https://img.shields.io/badge/macOS-14.0%2B-15161B?style=for-the-badge" alt="macOS 14+" />
  <img src="https://img.shields.io/badge/Languages-English%20%26%20T%C3%BCrk%C3%A7e-15161B?style=for-the-badge" alt="English and Turkish" />
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-MIT-15161B?style=for-the-badge" alt="MIT License" />
  </a>
</p>

# ClaudeSYNC

### The Universal Local Session Bridge for AI Coding Agents on macOS
**Move active coding sessions seamlessly across Claude Code, Google Antigravity, and ChatGPT Codex — plus live 5h / 7d menu bar limits and zero-logout Claude multi-account switching.**

> **Beyond the original name:** ClaudeSYNC began as a local switcher for multiple Claude Code Desktop accounts and has grown into a full **cross-agent session bridge**. Hit a quota limit in Claude, start a prototype in Antigravity, or want to hand a long debugging thread to ChatGPT Codex? Transfer your conversation locally in native formats with **zero wasted tokens** and **zero lost context**.

---

## Bidirectional AI Session Bridge

<p align="center">
  <img src="docs/assets/cross-agent-bridge.png" alt="Bidirectional AI Bridge — Claude Code, Google Antigravity & ChatGPT Codex" width="100%" />
</p>

| Route | Native Local Mechanism | Token Cost | Resume In |
| :--- | :--- | :---: | :--- |
| **Claude Account A ↔ B** | Shared `~/.claude/projects/*.jsonl` + sanitized `local_*.json` card sync & single-window switch | **0 tokens** | Claude Desktop · `claude --resume` |
| **Claude Code → ChatGPT Codex** | Official `codex app-server` JSON-RPC (`externalAgentConfig/import` + `thread/name/set`) | **0 tokens** | ChatGPT Codex Desktop · `codex resume` |
| **Claude Code → Google Antigravity** | Official `agy` CLI (`--project` + live `--model` picker) + `0600` Markdown handoff | 1 ack turn _(or **0** in `.md` mode)_ | Antigravity.app · `agy --conversation` |
| **Google Antigravity → Claude Code** | Read-only SQLite + `.pbtxt` + `transcript.jsonl` → native `.jsonl` + pinned Desktop card | **0 tokens** | Claude Desktop (chosen account) · `claude --resume` |
| **Google Antigravity → ChatGPT Codex** | Synthesized local transcript → official `codex app-server` native rollout (staging auto-cleaned) | **0 tokens** | ChatGPT Codex Desktop · `codex resume` |

---

## Feature Overview

<p align="center">
  <img src="docs/assets/features-bento.png" alt="ClaudeSYNC v0.1.0 Feature Overview" width="100%" />
</p>

- **Universal Cross-Agent Bridge (`Claude ↔ Antigravity ↔ Codex`)**
  - **Dedicated `Antigravity` Workspace Tab** (plus 1-click **✦ Antigravity** shortcut in the Menu Bar popover): Reads `~/.gemini/antigravity/conversation_summaries.db` in strict read-only SQLite mode, decodes `.pbtxt` UTF-8/Turkish titles, filters out internal subagent threads, and lets you export any conversation directly into **Claude Code Desktop** (with target account picker) or **ChatGPT Codex** with **0 tokens**.
  - **Claude → Codex & Antigravity Sheet:** Every Claude session row includes a quick `↗` export button, live `Codex ✓` / `AGY ✓` transfer pills, automatic Antigravity workspace project matching, and a dynamic **`agy models`** selector so stale CLI configs never break transfers.
- **Real-Time Live Usage Telemetry (`Cache_Data` + ZSTD + `kqueue`)**
  - Reads Anthropic's live local `/usage` responses directly from Claude Desktop's `Cache/Cache_Data` via O(1) deterministic 64-bit SHA-1 lookups (`< 0.1 ms`, zero directory scanning, built-in BSD-3-Clause ZSTD + Brotli/Gzip decompression), paired with kernel `kqueue` watchers and automatic `resets_at` window rollover.
  - Displays crisp `@2x` Retina limit bars in the macOS Menu Bar for both accounts (or active `5h / 7d` windows) — toggleable ON/OFF anytime (`⌘⇧M`).
- **Single-Window Zero-Logout Account Switching & Auto-Failover**
  - Uses isolated `--user-data-dir` profiles so multiple Claude accounts stay signed in permanently with **native Google/Gmail OAuth support** and only **1 Claude Desktop window** running at a time (or optional Parallel Dual-Window Mode).
  - Automatically moves active sessions to your healthy account and switches windows on HTTP `429` rate limits or your chosen threshold (e.g., `95%`), while silently mirroring shared session cards in the background.
- **100% Local & Safe by Design**
  - Zero cloud relay. Zero telemetry. No Accessibility, Screen Recording, or Keychain permissions required. Never touches `Cookies` or OAuth tokens.
  - Timestamped automatic backups before every write (`~/Library/Application Support/ClaudeSYNC/backups/`), account-bound metadata hygiene (`bridgeSessionIds` / `remoteMcpServersConfig` stripped), and atomic `0600` POSIX writes.

---

## Local-First Multi-Agent Architecture

<p align="center">
  <img src="docs/assets/architecture.png" alt="ClaudeSYNC Local-First Three-Ecosystem Architecture" width="100%" />
</p>

ClaudeSYNC operates exclusively on local filesystems, read-only SQLite snapshots, and official local CLI / JSON-RPC interfaces:

1. **Claude Code Desktop:** Bridges per-account `local_*.json` sidebar cards across `~/.claude/projects/*/*.jsonl`, monitors live usage directly from `Cache/Cache_Data`, and synthesizes clean native `.jsonl` + `local_*.json` cards when importing from Antigravity.
2. **Google Antigravity:** Discovers top-level conversations via read-only SQLite (`conversation_summaries.db`), `.pbtxt` annotations, and `brain/*/.system_generated/logs/transcript.jsonl`; exports into Antigravity using official `agy --project --model` alongside portable `0600` `.md` handoffs.
3. **ChatGPT Codex:** Speaks the official `codex app-server` JSON-RPC 2.0 protocol (`externalAgentConfig/import` + `thread/name/set`) to register native rollouts inside `~/.codex/sessions/` with SHA-256 deduplication and zero OpenAI token spend.

---

## Guided Setup Wizard (60-Second First Launch)

<p align="center">
  <img src="docs/assets/onboarding-showcase.png" alt="ClaudeSYNC First-Launch Setup Wizard" width="100%" />
</p>

---

## Native Dark & Light Design (0.0% Idle CPU)

<p align="center">
  <img src="docs/assets/dark-light-split.png" alt="ClaudeSYNC Dark and Light Mode Showcase" width="100%" />
</p>

<details>
<summary><strong>Explore All App Screenshots (Sessions, Antigravity Bridge, Export Sheets, Limits, Profiles, Menu Bar, Settings)</strong></summary>

| Sessions Workspace (Claude + `Codex ✓` / `AGY ✓`) | Antigravity Bridge (`→ Claude` / `Codex`) |
| :---: | :---: |
| ![Sessions](docs/assets/app-main-dark.png) | ![Antigravity Bridge](docs/assets/app-antigravity-dark.png) |

| Claude → Codex & Antigravity Sheet | Antigravity → Claude & Codex Sheet |
| :---: | :---: |
| ![Claude Export Sheet](docs/assets/app-cross-agent-sheet-dark.png) | ![Antigravity Export Sheet](docs/assets/app-antigravity-sheet-dark.png) |

| Live Limits & Auto-Failover | Dual Profiles Manager |
| :---: | :---: |
| ![Limits](docs/assets/app-limits-dark.png) | ![Profiles](docs/assets/app-profiles-dark.png) |

| Menu Bar Popover (+ `✦ Antigravity` Shortcut) | Menu Bar Styles (Dark & Light) |
| :---: | :---: |
| ![Popover](docs/assets/menubar-popover-dark.png) | ![Menu Bar Bars](docs/assets/menubar-bars.png) |

| Settings (EN & TR) | Light Mode (Antigravity Bridge) |
| :---: | :---: |
| ![Settings](docs/assets/app-settings-dark.png) | ![Antigravity Light](docs/assets/app-antigravity-light.png) |

</details>

---

## Installation

### Option 1: Download Prebuilt DMG (Recommended)

1. Download **`ClaudeSYNC-v0.1.0-macOS.dmg`** from [**GitHub Releases**](https://github.com/berkayildize/ClaudeSYNC/releases/latest) (see [CHANGELOG.md](CHANGELOG.md) for full version history from `v0.0.1`).
2. Drag **`ClaudeSYNC.app`** into your **`Applications`** folder.
3. Because this is an unsigned open-source build, right-click `ClaudeSYNC.app` → **Open** on first launch, or clear macOS quarantine:
   ```bash
   xattr -dr com.apple.quarantine /Applications/ClaudeSYNC.app
   ```

### Option 2: Build from Source

Requires **macOS 14.0+** and **Xcode Command Line Tools** (`swift` 5.10+).

```bash
git clone https://github.com/berkayildize/ClaudeSYNC.git
cd ClaudeSYNC

# Run the full unit & E2E test suite (26 tests)
swift test

# Build Release .app bundle, install into /Applications, and relaunch
bash scripts/build-app.sh --install --relaunch

# Optional: package a custom Retina DMG installer in dist/
bash scripts/build-app.sh --dmg
```

---

## Good to Know

- **Extended Thinking blocks across Claude organizations:** Anthropic cryptographically binds extended thinking blocks to the organization that produced them. When continuing a transferred session on a second Claude account, your **full conversation history, code edits, and tool outputs are preserved**, while prior signed thinking blocks are safely skipped on the next turn.
- **Avoid concurrent writes to the same Claude session:** Do not send prompts to the exact same session simultaneously in two open Claude Desktop windows, as both append to the same local `.jsonl` file.
- **Optional CLI tools for cross-agent bridges:** Antigravity → Claude works out-of-the-box with zero external CLIs. Native Codex import uses `codex` CLI (`codex app-server`), and live Antigravity seeding uses `agy` CLI — if either CLI is not installed, ClaudeSYNC automatically falls back to instant `0600` Markdown handoff + clipboard copy.

---

## Project Structure

```text
ClaudeSYNC/
├── Sources/
│   ├── CZstd/                      # Vendored BSD-3-Clause ZSTD decoder for live Cache_Data reading
│   ├── ClaudeSYNCCore/             # Pure Swift core:
│   │   ├── SessionDiscovery.swift          # Multi-profile account/session discovery & usage merging
│   │   ├── SessionSyncEngine.swift         # Atomic 0600 card sync, backups & account hygiene
│   │   ├── LiveUsageReader.swift           # O(1) Chromium Simple Cache SHA-1 + ZSTD/Brotli/Gzip reader
│   │   ├── RateLimitWatcher.swift          # .jsonl 429 tail watcher & auto-failover evaluator
│   │   ├── AntigravitySessionReader.swift  # Read-only SQLite + .pbtxt UTF-8 + transcript.jsonl parser
│   │   ├── ClaudeTranscriptExtractor.swift # Bounded large-JSONL extractor & Markdown handoff renderer
│   │   ├── CrossAgentTransferEngine.swift  # Bidirectional Claude ↔ Antigravity ↔ Codex orchestrator
│   │   └── ProcessMonitor.swift            # Live Claude PID detection & single-window switching
│   └── ClaudeSYNC/                 # Native macOS AppKit + SwiftUI desktop UI, Antigravity Bridge,
│                                   # Setup Wizard, EN/TR L10n & @2x Retina Menu Bar widget
├── Tests/
│   └── ClaudeSYNCTests/            # 26 isolated unit & live E2E tests (zero mutation of live user data)
├── docs/assets/                    # Fresh v0.1.0 synthetic demo screenshots & showcase visuals
└── scripts/
    ├── build-app.sh                # Release .app bundle + optional --install, --relaunch & --dmg
    ├── generate-dmg-bg.swift       # Retina 660×420 custom DMG installer artwork generator
    ├── generate-icon.swift         # Vector CoreGraphics AppIcon.icns generator
    └── generate-launch-kit.swift   # Bilingual (EN + TR) GitHub banners & promo visual generator
```

---

## Creator

Built by **[@berkayildize](https://github.com/berkayildize/)**

- GitHub: https://github.com/berkayildize/
- X (Twitter): https://x.com/berkayildize/

---

## License

MIT — see [LICENSE](LICENSE).

> **Disclaimer:** ClaudeSYNC is an independent, community-built open-source utility and is not affiliated with or endorsed by Anthropic, Google, or OpenAI.
