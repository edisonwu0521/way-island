# Contributing to WayIsland

Thank you for helping make WayIsland better!

## Core Principles
1. **Stay native & lightweight** — Pure Swift, ~10 MB native bundle, ~0% idle CPU when collapsed, zero Python/Electron runtime dependencies.
2. **Strictly read-only** — Never write to `~/.gemini`, `~/.codex`, `~/.claude`, `~/.workbuddy`, `~/.codebuddy`, or any other tool's local state.
3. **Zero personal data** — Run `./Scripts/check_privacy.sh` before opening every PR. Use synthetic temp directories in tests.
4. **Keep modules small** — Prefer focused files (< 400–600 lines) over monolithic files.

## Quick Local Check

```bash
./Scripts/check_privacy.sh
swift test
./Scripts/build_app.sh
```

Want to add support for Gemini CLI, Windsurf, Cline, OpenCode, or Aider? See [docs/ADDING_A_HARNESS.md](./docs/ADDING_A_HARNESS.md).
