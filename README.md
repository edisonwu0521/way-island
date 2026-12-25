# Agent Island

> Native Swift macOS Dynamic Island & Pixel OfficeHQ for multi-agent coding harnesses — **Antigravity (`agy`)**, **Codex**, **Claude Code (`cc`)**, and **WorkBuddy / CodeBuddy**.

[中文说明 (README.zh-CN.md)](./README.zh-CN.md) · [Signing & Install Guide](./docs/SIGNING_AND_INSTALL.md)

![Agent Island 14s Demo](./docs/assets/demo.gif)

<p align="center">
  <img src="./docs/assets/preview-overview.png" alt="Agent HQ Overview" width="32%" />
  <img src="./docs/assets/preview-inspector.png" alt="Worker Inspector & Secretary Check-in" width="32%" />
  <img src="./docs/assets/preview-settings.png" alt="Pluggable Harness Settings" width="32%" />
</p>

---

## Why Agent Island?

- **100% Native Swift (~5 MB bundle, 0% idle CPU)** — Zero Python, zero Electron, zero background web servers.
- **Pluggable 1-to-4 Harness Support** — Works with **any single tool or any combination**. Auto-detects installed harnesses on launch, with per-harness `Auto / On / Off` toggles in Settings.
- **Shared Pixel Office (`Agent HQ`)** — Conversations from different harnesses sharing the same workspace merge into the same room with crisp source badges (`AGY`, `CDX`, `CC`, `WB`), unified status colors, auto lights-off when a room is idle, and a walk-over secretary briefing bubble.
- **Dynamic Level-1 Island + Pure Quota Mode** — Top notch adapts dynamically to whichever harnesses you enable. Flip the **看台 / Office** switch off to release the Level-2 window and file watchers while keeping lightweight quota rings alive.
- **Local-First & Privacy-Safe** — All SQLite databases are opened strictly **read-only**. The optional AI secretary enhancement and optional remote GPU SSH monitor are **disabled by default**.

## Supported Harnesses

| Harness | Local Data Read (Read-Only) | Quota Support | One-Click Return |
| --- | --- | --- | --- |
| **Antigravity (`agy`)** | `~/.gemini/antigravity/` & `~/.gemini/antigravity-cli/` | Automatic via `agy usage --json` | Activates app + optional AX sidebar jump |
| **Codex** | `~/.codex/state_5.sqlite` (internal `guardian` records filtered) + `sessions/` | Automatic from rollout `rate_limits` | Copies `codex resume <id>` & opens workspace |
| **Claude Code (`cc`)** | `~/.claude/projects/`, `subagents/`, `teams/`, `tasks/` | Optional `statusLine` bridge script (`5h`/`7d`) | Copies `claude --resume <id>` & opens workspace |
| **WorkBuddy / CodeBuddy** | `~/.workbuddy/workbuddy.db` + `projects/` (+ `~/.codebuddy/` CLI) | Shows `--` (no local quota % file yet) | Activates `WorkBuddy.app` or copies CLI resume |

## Quick Start

```bash
# 1. Run unit tests (synthetic fixtures, zero personal data)
swift test

# 2. Verify privacy / no hardcoded identifiers
./Scripts/check_privacy.sh

# 3. Build ./build/AgentIsland.app (ad-hoc signed by default; does NOT overwrite /Applications)
./Scripts/build_app.sh

# 4. Try the 100% synthetic 4-harness demo mode
./build/AgentIsland.app/Contents/MacOS/AgentIsland --demo

# 5. (Optional) Copy to /Applications/AgentIsland.app
./Scripts/build_app.sh --install
```

See [docs/SIGNING_AND_INSTALL.md](./docs/SIGNING_AND_INSTALL.md) for macOS 27.3+ Live Activity signing details.

## Optional: Claude Code Quota Bridge

Claude Code exposes `five_hour` / `seven_day` usage windows via its `statusLine` JSON hook (on subscription plans). Add to `~/.claude/settings.json`:

```json
{
  "statusLine": {
    "type": "command",
    "command": "/path/to/AgentIsland/Scripts/claude_statusline_bridge.sh"
  }
}
```

The script stores **only** `{five_hour, seven_day, model}` in `~/Library/Caches/AgentIsland/claude_quota_cache.json`.

## Optional: Configuration File

Copy [`config.example.json`](./config.example.json) to `~/.config/agent-island/config.json`, or edit directly inside the in-app **Settings (gear icon)** popover.

## Recording the 15-Second Demo GIF

```bash
./Scripts/record_demo_gif.sh --launch
# Record 15s (Cmd+Shift+5), then convert:
./Scripts/record_demo_gif.sh recording.mov docs/assets/demo.gif
```

## License

[MIT](./LICENSE)
