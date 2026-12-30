<div align="center">

# WayIsland

**When several AI coding agents run at once, you shouldn't have to hunt across terminals and editors.**

WayIsland brings them quietly into your Mac's notch — showing who is running, waiting for a reply, unread, or low on quota at a glance. Built in native Swift for **Claude Code**, **Cursor**, **Codex**, **Antigravity**, and **WorkBuddy / CodeBuddy**.

[![macOS CI](https://github.com/waystudio-dev/way-island/actions/workflows/ci.yml/badge.svg)](https://github.com/waystudio-dev/way-island/actions/workflows/ci.yml)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![macOS](https://img.shields.io/badge/macOS-15%2B%20%7C%2027.3%2B%20Live%20Activity-000000)
![Bundle Size](https://img.shields.io/badge/Bundle-~10%20MB-2ea44f)
![Idle CPU](https://img.shields.io/badge/Idle%20CPU-~0%25-0ea5e9)
![License](https://img.shields.io/badge/License-MIT-blue.svg)

**[中文说明 (README.zh-CN.md)](./README.zh-CN.md)** · **[Quick Start](#quick-start)** · **[Add a Harness](./docs/ADDING_A_HARNESS.md)** · **[Signing Guide](./docs/SIGNING_AND_INSTALL.md)**

</div>

---

![WayIsland 16s Pixel Office Demo](./docs/assets/demo-en.gif)

- **Clear state at a glance.** Green is running, red needs a reply, blue has unread output, amber warns on context. Click to return straight to the matching editor or terminal tab.
- **Quiet when you need focus.** Switch to Quota-Only Mode to fold the pixel office away and keep only remaining quota rings at ~0% idle CPU.
- **Read-only by design.** Never alters your tool configs, injects hooks, or uploads conversations. 100% free and MIT open source.

### Try or install

Explore the synthetic 6-room demo first without touching any real session data:

```bash
git clone https://github.com/waystudio-dev/way-island.git && cd way-island && make demo-en
```

Or build and install directly to `/Applications/WayIsland.app`:

```bash
curl -fsSL https://raw.githubusercontent.com/waystudio-dev/way-island/v1.0.4/Scripts/install.sh | bash
```

<sub>Apple Silicon · macOS 15.0+ · Builds locally with Xcode (Swift 6+) in ~20s · [Official Website](https://island.waystudio.dev/)</sub>

![WayIsland 5-Tool Pixel Office & Mac Notch Pill](./docs/assets/island-showcase.png)

<p align="center">
  <img src="./docs/assets/preview-overview-en.png" alt="WayIsland Pixel Office Overview (EN)" width="32%" />
  <img src="./docs/assets/preview-inspector-en.png" alt="Worker Inspector & AI Secretary Check-in" width="32%" />
  <img src="./docs/assets/preview-settings-en.png" alt="Pluggable Harness Settings" width="32%" />
</p>

<details>
  <summary><b>Preview Simplified Chinese UI (点击展开中文界面预览)</b></summary>
  <p align="center">
    <img src="./docs/assets/demo-zh.gif" alt="WayIsland 16秒中文演示" width="96%" />
  </p>
</details>

---

## Architecture & Comparison

> **How it differs from Pixel Agents, Claude Squad, and cmux:** Pixel Agents runs as a VS Code panel or local browser office, Claude Squad drives tmux sessions, and cmux is a terminal you switch into. WayIsland (an independent Way Studio project, unaffiliated with `agentisland.si` or `agent-island.dev`) is an **out-of-process, read-only macOS notch observer** across five harnesses that merges same-repo sessions into one room — without taking over your PTY.

| | **WayIsland** | Typical Electron / Web Dashboards |
| --- | --- | --- |
| **App Size** | **~10 MB** native Swift app bundle | 180–400 MB |
| **Idle Behavior** | **Pauses animations & session scans** when closed | 2–8% constant polling |
| **Runtime Deps** | **Zero** (no Python, Node, or local server) | Node / Python sidecars |
| **Data Access** | **100% Read-Only SQLite & JSONL** | Often requires hooks or daemons |
| **Privacy** | **Local-first** (AI secretary & SSH GPU off by default) | Telemetry / cloud logins |
| **Language** | **English & 中文** (auto-detect or toggle in Settings) | Usually single-language |

---

## 100% Free & MIT Open Source

**WayIsland is 100% free and open source under the MIT License.** Zero paywalls, zero license checks, zero telemetry. Built locally against your exact macOS SDK from this repository.

- **Official Website:** [https://island.waystudio.dev/](https://island.waystudio.dev/)
- **Source Release (`v1.0.4`):** [GitHub Releases](https://github.com/waystudio-dev/way-island/releases/tag/v1.0.4)

---

## Verifiable Read-Only Trust Sheet

WayIsland **never modifies your coding tool data, injects hooks, or runs a background server.**

- **Exact local paths read (read-only connections: `SQLITE_OPEN_READONLY` + `PRAGMA query_only=ON`; zero data/schema writes, zero sidecar creation on closed WAL DBs; live WAL DBs attach via standard SQLite shared-memory coordination):**
  - `~/.claude/` (`projects/`, `subagents/`, `teams/`, `tasks/`, `sessions/`)
  - `~/Library/Application Support/Cursor/User/` (`workspaceStorage/` & indexed PK lookups in `globalStorage/state.vscdb` — legacy Cursor pre-Grok Build rebrand; tracking new Grok Build adapter in [issue #4](https://github.com/waystudio-dev/way-island/issues/4))
  - `~/.codex/` (`state_<N>.sqlite`, currently `state_5.sqlite`, or under `CODEX_HOME` / `CODEX_SQLITE_HOME`, plus `sessions/`)
  - `~/.gemini/antigravity/` & `~/.gemini/antigravity-cli/`
  - `~/.workbuddy/` (`workbuddy.db`, `projects/`) & `~/.codebuddy/`
- **Local cache on your Mac:**
  - WayIsland keeps a local cache in `~/Library/Caches/WayIsland/` (`telemetry_cache.json` with parsed session titles, short activity excerpts, background command/prompt previews and log tails, optional AI summaries in `flash_lite_cache.json`, and a local navigation log in `ax_nav.log`) so restarts stay fast. It never leaves your Mac; deleting `~/Library/Caches/WayIsland/` clears all cached records.
- **Network behavior:**
  - **Zero telemetry and zero background network calls by default.** Claude Code, Cursor, Codex, and WorkBuddy are strictly local disk reads.
  - **Optional Antigravity quota polling (off by default):** Turn on **Antigravity auto-check quota** in Settings to invoke `agy usage --json` every 5 min (contacts Google via your own `agy` CLI). Manual Refresh still works when off.
  - With optional AI Secretary and Antigravity quota polling disabled (the default), the only built-in HTTP request is the **manual** menu item `Check for Updates…` (single GET to GitHub Releases API, never uploads local data).
  - Optional AI Secretary (Google Gemini, OpenAI, Anthropic Claude, DeepSeek, OpenRouter, local keyless Ollama, or any Custom OpenAI-compatible endpoint; keys stored in macOS Keychain scoped by provider + endpoint origin, or read from local env vars for official default origins only) and optional SSH remote GPU monitor are **disabled by default**.
- **Optional jump-to-session macOS permissions:**
  - **Automation / Apple Events (optional, on first CLI click):** WayIsland inspects your own matching CLI processes read-only (`ps`, `lsof`, and macOS `KERN_PROCARGS2` argv in memory) to locate the right tab, then requests macOS **Automation** permission solely to bring the matching `Terminal.app` or `iTerm2` tab to the front. It never injects commands, installs hooks, or reads/uploads terminal screen output; declining still copies the exact resume command.
  - **Accessibility (optional):** Needed only if you want automatic sidebar switching inside the Antigravity desktop app.
  - **Cursor workspace focus:** Zero extra macOS permissions.
  - **Legacy `AgentIsland` upgrade:** Missing app preferences copy once locally from `io.github.agent-island.AgentIsland` (read-only on legacy domain, never uploaded). Keychain items use `io.github.way-island.WayIsland.*`, and old `/Applications/AgentIsland.app` can be removed manually.

---

## Supported Harnesses (Pick Any 1 to 5)

Use one tool or all five together. WayIsland auto-detects what's installed on launch, and every harness can be toggled `Auto / On / Off` in Settings.

| Harness | Badge | Read-Only Data Sources | Quota Monitoring | Return Action |
| --- | :---: | --- | --- | --- |
| **Claude Code (`cc`)** | `CC` | `~/.claude/projects/`, `subagents/`, `teams/`, `tasks/` | Optional `statusLine` bridge (`5h`/`7d`) | Focuses live Terminal/iTerm2 tab (read-only process lookup + optional Automation permission) or copies `claude --resume <id>` |
| **Cursor (`cur`)** | `CUR` | `~/Library/Application Support/Cursor/User/` (indexed PK reads only) | `--` (no local quota file yet) | Opens exact `Cursor.app` workspace window (zero extra permissions) |
| **Codex** | `CDX` | `~/.codex/state_<N>.sqlite` (currently `state_5.sqlite`, supports `CODEX_HOME` / `CODEX_SQLITE_HOME`; internal `guardian` filtered) + `sessions/` | Auto from rollout `rate_limits` | Focuses live Terminal/iTerm2 tab (optional Automation permission) or activates `Codex.app` + copies `codex resume <id>` |
| **Antigravity (`agy`)** | `AGY` | `~/.gemini/antigravity/` & `antigravity-cli/` | Optional `agy usage --json` (off by default) | CLI: focuses live tab (optional Automation) / copies `agy --conversation <id>`; Desktop: optional AX jump |
| **WorkBuddy / CodeBuddy** | `WB` | `~/.workbuddy/workbuddy.db` + `projects/` (+ `~/.codebuddy/` CLI) | `--` (no local quota file yet) | Activates `WorkBuddy.app` or CLI tab focus (optional Automation) / copies resume command |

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
    C --> F["Level-1 Notch Pill & Live Activity\n(Dynamic Quota Rings + Office Toggle)"]
    C --> G["Level-2 Pixel Office\n(SpriteKit + Bilingual Inspector + Local AI Secretary)"]
```

---

## Quick Start

### One-Line Source Install (Pinned `v1.0.4`)

```bash
curl -fsSL https://raw.githubusercontent.com/waystudio-dev/way-island/v1.0.4/Scripts/install.sh | bash
```

This builds locally against your exact macOS SDK (requires full **Xcode with Swift 6+**, produces a local ad-hoc signed build, and fails closed if the pinned tag cannot be cloned). On macOS 27.3+ it adds the native Live Activity extension — Dynamic Island on supported Macs, menu bar on others; on macOS 15.0–27.2 it uses the floating notch pill / menu bar mode — and installs to `/Applications/WayIsland.app`.

### Clone, Test & Try Synthetic Demo

```bash
# Clone
git clone https://github.com/waystudio-dev/way-island.git
cd way-island

# Run privacy scan, unit tests & release build
make privacy
make test
make build

# Try the 100% synthetic 6-room demo (reads zero real session data!)
make demo-en   # or: make demo-zh

# Install to /Applications/WayIsland.app (optional)
make install
```

### macOS Version Support
- **macOS 27.3+ SDK:** Builds host app **plus** the native `ActivityKit` / `WidgetKit` Live Activity extension (`WayIslandWidget.appex` — displays in Dynamic Island on supported Macs and in the menu bar on other Macs).
- **macOS 15.0 – 27.2 SDK:** Automatically falls back to menu bar + floating pill mode with the full Level-2 Pixel Office (verified on GitHub Actions `macos-latest`).

See [docs/SIGNING_AND_INSTALL.md](./docs/SIGNING_AND_INSTALL.md) for code-signing details.

---

## Optional: Claude Code Quota Bridge

Claude Code passes `five_hour` and `seven_day` usage limits to your `statusLine` command on subscription plans. Add to `~/.claude/settings.json`:

```json
{
  "statusLine": {
    "type": "command",
    "command": "/path/to/way-island/Scripts/claude_statusline_bridge.sh"
  }
}
```

The script stores **only** `{five_hour, seven_day, model}` in `~/Library/Caches/WayIsland/claude_quota_cache.json`.

---

## Honest Limitations & Roadmap

- **Claude Code real-world feedback wanted:** Our adapter is covered by synthetic unit tests and the bridge CI check; real-world edge-case PRs and reports from daily Claude Code users are very welcome.
- **WorkBuddy quota:** WorkBuddy currently does not persist remaining quota percentages on disk, so its ring honestly displays `--`.
- **Planned community adapters:** OpenCode, Gemini CLI, Cline, Windsurf, and Aider — each takes a single focused Swift adapter! See **[docs/ADDING_A_HARNESS.md](./docs/ADDING_A_HARNESS.md)**.

## Contributing & License

Contributions are warmly welcome — see [CONTRIBUTING.md](./CONTRIBUTING.md) and [docs/ADDING_A_HARNESS.md](./docs/ADDING_A_HARNESS.md).

Released under the [MIT License](./LICENSE).
