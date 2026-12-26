<div align="center">

# Agent Island

**Turn your Mac's notch into a live mission control for AI coding agents.**

Native Swift macOS Dynamic Island & Pixel Office HQ for **Claude Code (`cc`)**, **Cursor (`cur`)**, **Codex**, **Antigravity (`agy`)**, and **WorkBuddy / CodeBuddy**.

[![macOS CI](https://github.com/edisonwu0521/agent-island/actions/workflows/ci.yml/badge.svg)](https://github.com/edisonwu0521/agent-island/actions/workflows/ci.yml)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![macOS](https://img.shields.io/badge/macOS-15%2B%20%7C%2027.3%2B%20Notch-000000?logo=apple&logoColor=white)
![Bundle Size](https://img.shields.io/badge/Bundle-~6%20MB-2ea44f)
![Idle CPU](https://img.shields.io/badge/Idle%20CPU-0%25-0ea5e9)
![License](https://img.shields.io/badge/License-MIT-blue.svg)

**[中文说明 (README.zh-CN.md)](./README.zh-CN.md)** · **[Quick Start](#quick-start)** · **[Add a Harness](./docs/ADDING_A_HARNESS.md)** · **[Signing Guide](./docs/SIGNING_AND_INSTALL.md)**

</div>

---

![Agent Island 14s Pixel Office HQ Demo](./docs/assets/demo-en.gif)

```bash
brew install --cask edisonwu0521/tap/agent-island
```

**Free Apple-notarized `.dmg` (3.2 MB, Apple Silicon):** [Download Latest Release](https://github.com/edisonwu0521/agent-island/releases/latest) · **Try 100% synthetic demo:** `make demo-en`

![Native macOS Dynamic Island — All 4 States](./docs/assets/island-showcase.png)

<p align="center">
  <img src="./docs/assets/preview-overview-en.png" alt="Agent HQ Overview (EN)" width="32%" />
  <img src="./docs/assets/preview-inspector-en.png" alt="Worker Inspector & Secretary Check-in" width="32%" />
  <img src="./docs/assets/preview-settings-en.png" alt="Pluggable Harness Settings" width="32%" />
</p>

<details>
  <summary><b>Preview Simplified Chinese UI (点击展开中文界面预览)</b></summary>
  <p align="center">
    <img src="./docs/assets/demo-zh.gif" alt="Agent Island 14秒中文演示" width="96%" />
  </p>
</details>

---

## Why Agent Island?

If you run multiple AI coding agents in parallel across terminals and editors, you constantly lose track of **who is still running, who is waiting on your reply, whose context is about to overflow, and how much weekly quota is left**.

| | **Agent Island** | Typical Electron / Web Dashboards |
| --- | --- | --- |
| **App Size** | **~6 MB** (100% Native Swift + SpriteKit) | 180–400 MB |
| **Idle CPU** | **0%** (FSEvents + Pure Quota Mode) | 2–8% constant polling |
| **Runtime Deps** | **Zero** (no Python, Node, or local server) | Node / Python sidecars |
| **Data Access** | **100% Read-Only SQLite & JSONL** | Often requires hooks or daemons |
| **Privacy** | **Local-first** (AI secretary & SSH GPU off by default) | Telemetry / cloud logins |
| **Language** | **English & 中文** (auto-detect or toggle in Settings) | Usually single-language |

---

## Free Forever + Optional Early Supporter

**Agent Island's entire local macOS monitor is 100% free, MIT-licensed, and Apple-notarized.** Zero paywalls, zero license checks in source, zero telemetry.

| | **Free Download — \$0** | **Early Supporter — \$9.90 (one-time)** |
| --- | :---: | :---: |
| **Install** | `brew install --cask` or notarized `.dmg` | Same notarized `.dmg` via Creem |
| **Features** | 100% full local monitor & Pixel HQ (MIT) | Supports indie development |
| **Upcoming Pro 1.x** | — | Lifetime license to planned local Pro 1.x features (cross-tool cost caps, push-only phone alerts via Bark/ntfy/Telegram, multi-Mac LAN overview, extra themes; excludes any future hosted cloud services) |
| **Refund Guarantee** | — | 14-day refund + 100% refund if Pro 1.x doesn't ship within 6 months |

- **Free Homebrew:** `brew install --cask edisonwu0521/tap/agent-island`
- **Free Notarized `.dmg`:** [GitHub Releases](https://github.com/edisonwu0521/agent-island/releases/latest)
- **Back Development (Optional):** [Early Supporter on Creem (\$9.90)](https://www.creem.io/product/prod_PHmH8FSQddCHXpXspNBIy) · [Official Website](https://agentisland.waystudio.dev/)

---

## Verifiable Read-Only Trust Sheet

Agent Island **never modifies your coding tool data, injects hooks, or runs a background server.**

- **Exact local paths read (read-only connections: `SQLITE_OPEN_READONLY` + `PRAGMA query_only=ON`; zero data/schema writes, zero sidecar creation on closed WAL DBs; live WAL DBs attach via standard SQLite shared-memory coordination):**
  - `~/.claude/` (`projects/`, `subagents/`, `teams/`, `tasks/`, `sessions/`)
  - `~/Library/Application Support/Cursor/User/` (`workspaceStorage/` & indexed PK lookups in `globalStorage/state.vscdb`)
  - `~/.codex/` (`sqlite/state_5.sqlite` or `state_5.sqlite`, `sessions/`)
  - `~/.gemini/antigravity/` & `~/.gemini/antigravity-cli/`
  - `~/.workbuddy/` (`workbuddy.db`, `projects/`) & `~/.codebuddy/`
- **Network behavior:**
  - **Zero telemetry and zero background calls from Claude Code, Cursor, Codex, or WorkBuddy** (strictly local disk reads).
  - **Optional Antigravity quota polling:** When Antigravity is enabled, Agent Island periodically invokes `agy usage --json` (cached 5 min) to display remaining quota; turn off **Antigravity auto-check quota** in Settings for strict offline mode (manual refresh still works).
  - The only built-in HTTP request is the **manual** menu item `Check for Updates…` (single GET to GitHub Releases API, never uploads local data).
  - Optional AI Secretary (Google Gemini, OpenAI, Anthropic Claude, DeepSeek, OpenRouter, local keyless Ollama, or any Custom OpenAI-compatible endpoint; API keys stored only in macOS Keychain) and optional SSH remote GPU monitor are **disabled by default**.

---

## Supported Harnesses (Pick Any 1 to 5)

Use one tool or all five together. Agent Island auto-detects what's installed on launch, and every harness can be toggled `Auto / On / Off` in Settings.

| Harness | Badge | Read-Only Data Sources | Quota Monitoring | Return Action |
| --- | :---: | --- | --- | --- |
| **Claude Code (`cc`)** | `CC` | `~/.claude/projects/`, `subagents/`, `teams/`, `tasks/` | Optional `statusLine` bridge (`5h`/`7d`) | Copies `claude --resume <id>` + opens dir |
| **Cursor (`cur`)** | `CUR` | `~/Library/Application Support/Cursor/User/` (indexed PK reads only) | `--` (no local quota file yet) | Activates `Cursor.app` + opens workspace |
| **Codex** | `CDX` | `~/.codex/sqlite/state_5.sqlite` or `state_5.sqlite` (internal `guardian` filtered) + `sessions/` | Auto from rollout `rate_limits` | Copies `codex resume <id>` + opens dir |
| **Antigravity (`agy`)** | `AGY` | `~/.gemini/antigravity/` & `antigravity-cli/` | Auto via `agy usage --json` | Activates app + optional AX jump |
| **WorkBuddy / CodeBuddy** | `WB` | `~/.workbuddy/workbuddy.db` + `projects/` (+ `~/.codebuddy/` CLI) | `--` (no local quota file yet) | Activates `WorkBuddy.app` or CLI resume |

> **Note:** Same-workspace sessions across different harnesses automatically merge into **one shared room**, color-coded by `CC / CUR / CDX / AGY / WB` badges. Rooms where every worker is idle **turn their lights off automatically**.

---

## Architecture

```mermaid
flowchart LR
    D["ClaudeCodeAdapter\n(projects + subagents + teams)"] --> C["MultiHarnessStateCollector\n(Read-only · Workspace Merger)"]
    F1["CursorAdapter\n(workspace + indexed PK lookups)"] --> C
    B["CodexAdapter\n(state_5.sqlite + JSONL)"] --> C
    A["AntigravityAdapter\n(SQLite + CLI)"] --> C
    E["WorkBuddyAdapter\n(workbuddy.db + CodeBuddy CLI)"] --> C
    C --> F["Level-1 Dynamic Island\n(Dynamic Quota Rings + Office Toggle)"]
    C --> G["Level-2 Pixel HQ\n(SpriteKit + Bilingual Inspector + Local Secretary)"]
```

---

## Quick Start

### Homebrew Cask (Recommended — 10 Seconds, Apple-Notarized)

```bash
brew install --cask edisonwu0521/tap/agent-island
```

Or download the free notarized `.dmg` (`arm64`, 3.2 MB) directly from [GitHub Releases](https://github.com/edisonwu0521/agent-island/releases/latest).

### Build From Source (Alternative)

```bash
curl -fsSL https://raw.githubusercontent.com/edisonwu0521/agent-island/main/Scripts/install.sh | bash
```

This builds locally against your exact macOS SDK (automatically enabling the native Dynamic Island widget on macOS 27.3+ or the notch pill / menu bar mode on macOS 15.0–27.2) and installs to `/Applications/AgentIsland.app`.

### Build From Source / Try the Synthetic Demo

```bash
# Clone
git clone https://github.com/edisonwu0521/agent-island.git
cd agent-island

# Run privacy scan, unit tests & release build
make privacy
make test
make build

# Try the 100% synthetic 6-room demo (reads zero real session data!)
make demo-en   # or: make demo-zh

# Install to /Applications/AgentIsland.app (optional)
make install
```

Want zero Xcode setup? Grab the Developer ID signed, Apple-notarized `.dmg` installer at [the official download page](https://agentisland.waystudio.dev/#download) (\$9.90 one-time). Source releases are tracked on [GitHub Releases](https://github.com/edisonwu0521/agent-island/releases).

### macOS Version Support
- **macOS 27.3+ SDK:** Builds host app **plus** the native `ActivityKit` / `WidgetKit` Dynamic Island extension (`AgentIslandWidget.appex`).
- **macOS 15.0 – 27.2 SDK:** Automatically falls back to menu bar + floating pill mode with the full Level-2 Pixel Office (verified on GitHub Actions `macos-latest`).

See [docs/SIGNING_AND_INSTALL.md](./docs/SIGNING_AND_INSTALL.md) for code-signing details.

---

## Optional: Claude Code Quota Bridge

Claude Code passes `five_hour` and `seven_day` usage limits to your `statusLine` command on subscription plans. Add to `~/.claude/settings.json`:

```json
{
  "statusLine": {
    "type": "command",
    "command": "/path/to/agent-island/Scripts/claude_statusline_bridge.sh"
  }
}
```

The script stores **only** `{five_hour, seven_day, model}` in `~/Library/Caches/AgentIsland/claude_quota_cache.json`.

---

## Honest Limitations & Roadmap

- **Claude Code real-world feedback wanted:** Our adapter is covered by synthetic unit tests and the bridge CI check; real-world edge-case PRs and reports from daily Claude Code users are very welcome.
- **WorkBuddy quota:** WorkBuddy currently does not persist remaining quota percentages on disk, so its ring honestly displays `--`.
- **Planned community adapters:** OpenCode, Gemini CLI, Cline, Windsurf, and Aider — each takes a single focused Swift adapter! See **[docs/ADDING_A_HARNESS.md](./docs/ADDING_A_HARNESS.md)**.

## Contributing & License

Contributions are warmly welcome — see [CONTRIBUTING.md](./CONTRIBUTING.md) and [docs/ADDING_A_HARNESS.md](./docs/ADDING_A_HARNESS.md).

Released under the [MIT License](./LICENSE).
