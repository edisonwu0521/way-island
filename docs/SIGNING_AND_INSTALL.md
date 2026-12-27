# Signing & Installation Guide

## Requirements

- **macOS 15.0+** to build and run Agent Island (menu bar + floating status pill + full Level-2 Pixel Office).
- **macOS 27.3+ SDK** additionally enables the native `ActivityKit` / `WidgetKit` macOS Live Activity extension (`AgentIslandWidget.appex`). `Scripts/build_app.sh` automatically detects your installed SDK version and skips the widget extension gracefully on macOS 15–27.2 SDKs (or when `SKIP_WIDGET=1` is set).
- **Xcode with Swift 6+** (`arm64` Apple Silicon tested).
- **Optional:** `ffmpeg` (`brew install ffmpeg`) only if manually converting a 15-second screen recording with `Scripts/record_demo_gif.sh` (the automatic 14-second `--auto` capture needs no `ffmpeg`).

---

## Option 1: Ad-Hoc Local Build (Free, Zero Developer Account)

```bash
./Scripts/check_privacy.sh
./Scripts/build_app.sh
```

- Output is placed in `./build/AgentIsland.app`.
- Uses ad-hoc signing (`SIGN_IDENTITY="-"`).
- **Caveat on macOS Live Activities:** macOS may require a valid local `Apple Development` certificate for persistent `WidgetKit` Live Activity authorization across reboots. If the native Live Activity widget fails to connect with ad-hoc signing, use Option 2 below.

---

## Option 2: Sign with Your Own Apple Development Certificate

1. List available code-signing identities in your Keychain:
   ```bash
   security find-identity -v -p codesigning
   ```
2. Export your own bundle ID and signing identity (never commit them!):
   ```bash
   export BUNDLE_ID="com.example.AgentIsland"
   export SIGN_IDENTITY="Apple Development: Your Name (TEAMID)"
   ./Scripts/build_app.sh --install
   ```
3. Verify signatures (widget check runs only when the macOS 27.3+ widget was built):
   ```bash
   if [[ -d /Applications/AgentIsland.app/Contents/PlugIns/AgentIslandWidget.appex ]]; then
     codesign --verify --strict /Applications/AgentIsland.app/Contents/PlugIns/AgentIslandWidget.appex
   fi
   codesign --verify --strict /Applications/AgentIsland.app
   ```

See above for Option 2 code signing.

---

## Option 3: Notarized `.dmg` Distribution (Hardened Runtime + Apple Notary)

For distributing a zero-Gatekeeper-warning double-click installer (e.g., via Creem / direct download):

1. In Xcode → `Settings → Accounts → Manage Certificates`, create a **Developer ID Application** certificate (do not commit it or your Team ID).
2. Store an app-specific password in your local Keychain once:
   ```bash
   xcrun notarytool store-credentials agent-island-notary \
     --apple-id "<your-apple-id>" \
     --team-id "<TEAMID>" \
     --password "<app-specific-password>"
   ```
3. Build, sign with hardened runtime, package as drag-to-Applications `.dmg`, notarize, and staple:
   ```bash
   export SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
   export NOTARY_PROFILE="agent-island-notary"
   export VERSION="1.0.0"
   ./Scripts/build_notarized_dmg.sh
   ```
   Output: `./build/AgentIsland-1.0.0-macos-arm64.dmg` (with SHA256 checksum printed at the end).

---

## Permissions

- **Accessibility (optional):** Needed only if you want one-click automatic sidebar switching inside Antigravity (`System Settings → Privacy & Security → Accessibility → AgentIsland`).
- **No Full Disk Access required** for standard `~/.gemini`, `~/.codex`, `~/.claude`, `~/.workbuddy`, `~/.codebuddy` read-only monitoring.

---

## Optional Extensions

### 1. Remote GPU Monitor (SSH)
Disabled by default. Supports **Linux NVIDIA (`nvidia-smi`)** and **Windows (PowerShell)** hosts over passwordless SSH (`BatchMode=yes`). Enable in the in-app **Settings (gear icon)** or copy `config.example.json` to `~/.config/agent-island/config.json` and fill in your SSH host alias.

### 2. Optional AI Secretary Enhancement
Disabled by default; pure local briefings and walk-over bubbles work out of the box with zero API cost. If desired, toggle it on in Settings and choose from 7 providers (Google Gemini, OpenAI, Anthropic Claude, DeepSeek, OpenRouter, local keyless Ollama, or any Custom OpenAI-compatible endpoint). API keys are stored in your local macOS Keychain (scoped strictly by provider and endpoint origin under `io.github.agent-island.AgentIsland.llm`) or read from matching local environment variables for official default origins only; if upgrading from an older un-scoped build, re-enter your API key once in Settings.
