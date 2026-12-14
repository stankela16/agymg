# AGENTS.md — Contributor & AI Coding Agent Guide

`agymg` is a native macOS 14+ (Sonoma / Sequoia) Menu Bar First application, OrbStack-style Control Center, and headless CLI (v2.0) written in Swift 6 and SwiftUI. It acts as a single **Master Vault** (`~/.gemini/manager-vault/`) that synchronizes MCP servers, `SKILL.md` skills, and plugins across **Google Antigravity (2.40+)**, **Claude Code**, and **OpenCode** — both globally and per repository.

---

## 1. Architecture Overview

### Master Vault (`~/.gemini/manager-vault/`)
- `master_mcp.json` — Canonical catalog of MCP server definitions (`command`/`args`/`env` for stdio, `url`/`serverUrl`/`headers` for remote HTTP/SSE).
- `skills/<skill-id>/SKILL.md` — Canonical skill directories synced globally via POSIX symlinks and per-workspace via managed copies.
- `plugins/<plugin-id>/` — Reusable plugin bundles (`plugin.json`, `mcp_config.json`, `skills/`).
- `global_selection.json` & `projects.json` — Global Core resource IDs and per-repository `ProjectProfile` selections, guarded by cross-process advisory `FileLock` (`flock`) and atomic writes.
- `backups/snapshot-<timestamp>/` — Automatic pre-first-sync, pre-restore, and manual configuration snapshots (retains the 10 most recent snapshots).

### Synchronization Targets (`SyncEngine`, `SyncEngine+Project`, `SyncEngine+OpenCode`)
1. **Global Core**:
   - **Antigravity 2.40+**: Writes `~/.gemini/config/mcp_config.json` (`"disabled": false` for enabled global servers, `"disabled": true` for catalog-only servers, preserving `"url"` and `"serverUrl"`), toggles Marketplace plugins cleanly in `~/.gemini/config/config.json`, symlinks enabled global skills into `~/.gemini/config/skills/` and universal `~/.agents/skills/`, and links custom plugins into `~/.gemini/config/plugins/`.
   - **Claude Code**: Performs a single `FileLock`-guarded atomic write to user-scope `mcpServers` in `~/.claude.json` (preserving all unrelated keys and `projects` entries, translating `serverUrl` -> `url` + `"type": "http"` or `"stdio"`), and symlinks enabled global skills into `~/.claude/skills/`.
   - **OpenCode (`SyncEngine+OpenCode`)**: When `~/.config/opencode/` exists, syncs enabled global MCP servers into `~/.config/opencode/opencode.json` (`"type": "local"` / `"remote"`, `"environment"`) while preserving unrelated keys and unmanaged MCP entries.
2. **Project Isolation (`SyncEngine+Project`)**:
   - **Antigravity**: Generates a local plugin wrapper at `<repo>/.agents/plugins/agy-manager/plugin.json` + `mcp_config.json` (`0600`), materializes managed project skills/plugins with `.agymg-managed` markers under `<repo>/.agents/skills/` and `<repo>/.agents/plugins/` with discovery manifests (`.agents/skills.json`, `.agents/plugins.json`), and hides managed paths via `<git-common-dir>/info/exclude` (supporting standard repos, worktrees, and submodules) without mutating committed `.gitignore` files.
   - **Claude Code**: Writes project-scoped `mcpServers` under `projects["<repo_path>"].mcpServers` in `~/.claude.json` and symlinks project skills into `<repo>/.claude/skills/` (excluded via `info/exclude`) without touching committed repository-local skills.
3. **Event-Driven Watching & External Adoption (`VaultFileWatcher`, `VaultService.adoptExternalChanges`)**:
   - `VaultFileWatcher` uses debounced `DispatchSourceFileSystemObject` kernel watchers across Vault, Antigravity, Claude Code, `~/.agents/skills/`, and OpenCode paths with zero idle polling and automatic re-arming across atomic file replacements.
   - Newly added external MCP servers (`claude mcp add`, `agy mcp`) and skills (older than 30s) are adopted into the Master Vault instead of being overwritten.
4. **Context Footprint, Guardrails & Live Agent Pulse**:
   - **`ContextUsageService`**: Background `actor` using a single-pass streaming UTF-8 parser with a disk-persisted incremental `mtime` + size cache over a rolling 30-day window to compute `ContextHealthLevel` (`Clean` / `Heavy` / `Bloated`), 100-tool ceiling usage, and dormant counts. Disabled by default under `PathConstants.isRunningUnderTests`.
   - **`LiveAgentPulseService`**: Read-only session monitor across Antigravity, Claude Code, and OpenCode (`Running`, `Waiting for Approval`, `Completed`, `Idle`) with 1-click IDE/Terminal focus and optional approval notifications.
   - **`MCPDiagnosticsService`**: Proactive drift, conflict, and hygiene guardrails with safe 1-click auto-remediation.
   - Domain vocabulary is documented in `GLOSSARY.md` and key trade-offs in `docs/adr/`.
5. **Menu Bar First Lifecycle, Hotkey & CLI 2.0**:
   - Packaged with `LSUIElement = true` (`.accessory` policy): launches silently into the menu bar, elevates to `.regular` only while Control Center or Settings is open, and provides a native Carbon `RegisterEventHotKey` Quick-Switcher HUD (`GlobalHotkeyManager`, default `⌃⌥A`).
   - Headless CLI 2.0 (`CLIRunner`): `status`, `list`, `sync`, `health [--fix]`, `brief`, `set`, `doctor`, `import-skill`, `hook-session-start`, `install-app`, and `uninstall` with machine-readable `--json` output.

---

## 2. Swift 6 & macOS HIG Engineering Standards

1. **Strict Concurrency**:
   - Release builds compile with `-Xswiftc -strict-concurrency=complete`.
   - UI state lives in `@MainActor @Observable final class AppState`. File I/O, locking, and manifest generation run inside `actor SyncEngine`, `actor VaultService`, `actor ContextUsageService`, and `actor LiveAgentPulseService`.
2. **Zero I/O in `View.body`**:
   - Never call `FileManager`, `UserDefaults`, `JSONSerialization`, or `Process` inside SwiftUI `body` properties. Precompute or load asynchronously via `.task` / `@Observable` state.
3. **Apple HIG & 8pt Grid**:
   - Use `DesignTokens.Spacing` (`4pt`, `8pt`, `12pt`, `16pt`, `24pt`, `32pt`), semantic `NSColor`-backed SwiftUI colors, `>= 11pt` typography, and translucent macOS materials.
   - Do not introduce nested vertical `ScrollView`s inside `LibraryView` or `Project*Tab` views; the outer detail container (`LibraryView` / `ProjectDetailView`) owns the single vertical `ScrollView`.
4. **Test Airlock**:
   - `PathConstants.isRunningUnderTests` routes all fallback paths to a temporary sandbox directory (`AntigravityTestAirlock`) so `swift test` never touches a developer's real `~/.gemini`, `~/.claude.json`, or `~/.config/opencode/`.

---

## 3. Build, Test & Package Commands

```bash
# Run unit & adversarial test suite
swift test

# Build release binary with strict concurrency checks
swift build -c release -Xswiftc -strict-concurrency=complete

# Assemble & ad-hoc sign agymg.app
./Scripts/package_app.sh release
```
