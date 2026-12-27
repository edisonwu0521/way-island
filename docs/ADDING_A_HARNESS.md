# Adding a New Harness Adapter

Agent Island uses a single lightweight protocol (`HarnessAdapter`) inside `Sources/AgentIslandCore/Harnesses/HarnessAdapter.swift`. Adding a new coding agent (e.g., Cursor, Windsurf, Cline, OpenCode, Gemini CLI, Aider) takes **one file** and ~150 lines of Swift.

## 1. Add the enum case

In `Sources/AgentIslandCore/Models.swift`, add your case to `HarnessKind`:

```swift
case opencode
```

Fill in `shortCode` (2–3 chars, e.g. `"OC"`), `displayName`, `colorKey`, `ringLetter`, and `defaultAvatarKey`.

## 2. Implement `HarnessAdapter`

Create `Sources/AgentIslandCore/Harnesses/OpenCodeAdapter.swift`:

```swift
import Foundation

public final class OpenCodeAdapter: HarnessAdapter, @unchecked Sendable {
    public let kind: HarnessKind = .opencode

    public func isInstalled() -> Bool {
        // Check local DB / directory / CLI binary (read-only!)
        FileManager.default.fileExists(atPath: WorkspaceNormalizer.normalizePath("~/.local/share/opencode"))
    }

    public func watchDirectories() -> [URL] {
        // Return directories to monitor with FSEvents
        []
    }

    public func collectConversations(maxPerProject: Int, isHUDExpanded: Bool) -> HarnessCollectionResult {
        // ALWAYS open SQLite with SQLiteReadOnly.open(path:) — never write to harness data!
        HarnessCollectionResult(projects: [], error: nil)
    }

    public func probeQuota(force: Bool) -> HarnessQuotaSlot {
        HarnessQuotaSlot(harness: .opencode, remainingPct: nil, source: "no_local_quota", available: false)
    }

    public func clearCaches() {}

    public func jumpAction(for conversation: ConversationItem, worker: WorkerItem?, project: ProjectItem) -> HarnessJumpAction {
        HarnessJumpAction(workspacePath: conversation.workspacePath, copyText: nil, toastMessage: "Open OpenCode")
    }
}
```

## 3. Register it

Add `OpenCodeAdapter()` to the default `adapters` array in `Sources/AgentIslandCore/MultiHarnessStateCollector.swift`.

## 4. Add a synthetic unit test

Add a test in `Tests/AgentIslandTests/HarnessAdapterTests.swift` using a temporary directory (never commit real session data!). Run:

```bash
./Scripts/check_privacy.sh
swift test
```

## Rules
- **Strictly read-only** — never modify or delete files inside any tool's data directory.
- **No heavy dependencies** — Foundation + `sqlite3` only in `AgentIslandCore`.
- **Keep idle CPU at ~0%** — use `TailFileReader` and `mtime+size` caching instead of re-reading full logs.
