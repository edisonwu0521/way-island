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

![Native macOS Dynamic Island — All 4 States](./docs/assets/island-showcase.png)

![Agent Island 14s Demo](./docs/assets/demo-en.gif)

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

## Get Agent Island

Like [Maccy](https://maccy.app/), **Agent Island is 100% open source (MIT) and free to build yourself**. If you prefer a ready-to-run, Apple-notarized download with zero Xcode setup, grab the one-time convenience build.

| | **Notarized `.dmg` — \$9.9** | **Build From Source — Free** |
| --- | :---: | :---: |
| **Setup** | Double-click install (2 seconds) | Requires Xcode CLT (~1 min build) |
| **Code Signing** | Developer ID + Apple Notarized | Local build on your Mac |
| **Features** | 100% identical | 100% identical (MIT) |
| **Supports development** | Yes — funds new adapters | Star & PRs welcome |

- **[Download Notarized `.dmg` (\$9.9 one-time)](https://agentisland.waystudio.dev/#download)**
- **Free 1-line source install:**
  ```bash
  curl -fsSL https://raw.githubusercontent.com/edisonwu0521/agent-island/main/Scripts/install.sh | bash
  ```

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

### One-Line Install (Recommended — Zero Gatekeeper Warning)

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
