import Foundation
import AppKit

/// Top-level tabs presented inside the interactive `FeatureGuideSheet`.
public enum FeatureGuideTab: String, CaseIterable, Identifiable, Sendable {
    case howItWorks
    case playbooks
    case features
    case shortcutsAndCLI

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .howItWorks: return "How It Works"
        case .playbooks: return "Playbooks"
        case .features: return "Features"
        case .shortcutsAndCLI: return "Shortcuts & CLI"
        }
    }

    public var systemImage: String {
        switch self {
        case .howItWorks: return "square.3.layers.3d"
        case .playbooks: return "list.bullet.rectangle.portrait"
        case .features: return "square.grid.2x2"
        case .shortcutsAndCLI: return "command"
        }
    }

    public var subtitle: String {
        switch self {
        case .howItWorks:
            return "See how Master Vault, scopes, and harnesses stay in sync."
        case .playbooks:
            return "Step-by-step workflows with direct actions."
        case .features:
            return "Search every capability across agymg."
        case .shortcutsAndCLI:
            return "Keyboard shortcuts and copyable headless CLI commands."
        }
    }
}

/// Action routes triggered by Playbooks, Feature Atlas entries, and the Mastery Checklist.
public enum FeatureGuideAction: Equatable, Hashable, Sendable {
    case openHealth
    case openQuickSwitcher
    case openOmniImport
    case openActiveWorkspace
    case openLibraryMCPs
    case openLibrarySkills
    case openLibraryPlugins
    case toggleInspector
    case openSettings

    public var defaultLabel: String {
        switch self {
        case .openHealth: return "Open Health"
        case .openQuickSwitcher: return "Open Quick-Switcher"
        case .openOmniImport: return "Open Import"
        case .openActiveWorkspace: return "Open Workspace"
        case .openLibraryMCPs: return "Open MCP Servers"
        case .openLibrarySkills: return "Open Skills"
        case .openLibraryPlugins: return "Open Plugins"
        case .toggleInspector: return "Toggle Inspector"
        case .openSettings: return "Open Settings"
        }
    }

    public var systemImage: String {
        switch self {
        case .openHealth: return "heart.text.square"
        case .openQuickSwitcher: return "bolt.horizontal.circle"
        case .openOmniImport: return "plus.circle"
        case .openActiveWorkspace: return "folder"
        case .openLibraryMCPs: return "server.rack"
        case .openLibrarySkills: return "sparkles"
        case .openLibraryPlugins: return "puzzlepiece.extension"
        case .toggleInspector: return "sidebar.right"
        case .openSettings: return "gearshape"
        }
    }

    /// Executes the action cleanly against live `AppState` and `WindowRouter`.
    @MainActor
    public func perform(
        state: AppState,
        onOpenInspector: (() -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil
    ) {
        switch self {
        case .openHealth:
            state.navigationSelection = .health
            GuidanceStore.shared.markMilestone(.checkedHealthOrInspector)
        case .openQuickSwitcher:
            WindowRouter.shared.toggleQuickSwitcher()
        case .openOmniImport:
            WindowRouter.shared.requestOmniImport(openControlCenterIfNeeded: false)
        case .openActiveWorkspace:
            if let project = state.selectedProject ?? state.projects.first {
                state.selectedProjectId = project.id
                state.navigationSelection = .project(project.id)
            } else if !PathConstants.isRunningUnderTests {
                state.openProjectDialog()
            }
        case .openLibraryMCPs:
            state.navigationSelection = .libraryMCPs
        case .openLibrarySkills:
            state.navigationSelection = .librarySkills
        case .openLibraryPlugins:
            state.navigationSelection = .libraryPlugins
        case .toggleInspector:
            if let onOpenInspector {
                GuidanceStore.shared.markMilestone(.checkedHealthOrInspector)
                onOpenInspector()
            } else {
                WindowRouter.shared.requestToggleInspector()
            }
        case .openSettings:
            if let onOpenSettings {
                onOpenSettings()
            } else if !PathConstants.isRunningUnderTests {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
        }
    }
}

/// Outcome-focused workflow recipe displayed in Tab 2 (`Playbooks`).
public struct FeaturePlaybook: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let summary: String
    public let icon: String
    public let steps: [String]
    public let actionLabel: String
    public let action: FeatureGuideAction

    public init(
        id: String,
        title: String,
        summary: String,
        icon: String,
        steps: [String],
        actionLabel: String,
        action: FeatureGuideAction
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.icon = icon
        self.steps = steps
        self.actionLabel = actionLabel
        self.action = action
    }
}

/// Searchable capability definition displayed in Tab 3 (`Features`).
public struct FeatureAtlasEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let category: String
    public let icon: String
    public let summary: String
    public let whenToUse: String
    public let whereToFind: String
    public let keywords: [String]
    public let actionLabel: String?
    public let action: FeatureGuideAction?

    public init(
        id: String,
        title: String,
        category: String,
        icon: String,
        summary: String,
        whenToUse: String,
        whereToFind: String,
        keywords: [String],
        actionLabel: String? = nil,
        action: FeatureGuideAction? = nil
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.icon = icon
        self.summary = summary
        self.whenToUse = whenToUse
        self.whereToFind = whereToFind
        self.keywords = keywords
        self.actionLabel = actionLabel
        self.action = action
    }
}

/// Keyboard shortcut reference item displayed in Tab 4 (`Shortcuts & CLI`).
public struct ShortcutReferenceItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let category: String
    public let keys: String
    public let title: String
    public let detail: String

    public init(
        id: String,
        category: String,
        keys: String,
        title: String,
        detail: String
    ) {
        self.id = id
        self.category = category
        self.keys = keys
        self.title = title
        self.detail = detail
    }
}

/// Copyable headless CLI 2.0 command example displayed in Tab 4 (`Shortcuts & CLI`).
public struct CLICommandExample: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let command: String
    public let description: String
    public let category: String

    public init(
        id: String,
        title: String,
        command: String,
        description: String,
        category: String
    ) {
        self.id = id
        self.title = title
        self.command = command
        self.description = description
        self.category = category
    }
}

/// Pure, static, zero-I/O catalog backing the interactive Feature Guide, Playbooks,
/// searchable Feature Atlas, Keyboard Shortcuts, and verified CLI 2.0 reference.
public enum FeatureGuideCatalog: Sendable {
    // MARK: - 5 Outcome Playbooks

    public static let playbooks: [FeaturePlaybook] = [
        FeaturePlaybook(
            id: "isolate-per-project",
            title: "Keep Global Core Lean, Isolate Heavy Tools per Project",
            summary: "Stay well under the 100-tool ceiling by keeping everyday essentials global and turning specialized MCP servers on only in the repositories that need them.",
            icon: "folder.badge.gearshape",
            steps: [
                "Keep 3 to 5 daily essentials switched on in Global Core under Library -> MCP Servers.",
                "Select a workspace in the sidebar and enable specialized tools (databases, cloud, deploy) only for that project.",
                "agymg hides generated workspace wrappers in git info/exclude so your repository stays clean without editing .gitignore."
            ],
            actionLabel: "Open Workspace",
            action: .openActiveWorkspace
        ),
        FeaturePlaybook(
            id: "quick-switcher-workflow",
            title: "Toggle Any Tool Mid-Coding with Quick-Switcher",
            summary: "Enable or disable MCP servers, skills, and plugins in two seconds from any editor or terminal without leaving your keyboard.",
            icon: "bolt.horizontal.circle",
            steps: [
                "Press your global Quick-Switcher hotkey anywhere on macOS (or press ⌘K inside Control Center).",
                "Press Tab to switch between your active workspace and Global Core, then type a few letters to filter.",
                "Press Return to toggle the selected tool immediately while agymg syncs Antigravity, Claude Code, and OpenCode."
            ],
            actionLabel: "Try Quick-Switcher",
            action: .openQuickSwitcher
        ),
        FeaturePlaybook(
            id: "omni-import-anything",
            title: "Import Any MCP Server or Skill in Seconds",
            summary: "Add new capabilities from Claude or Cursor JSON snippets, npx/uvx commands, remote HTTP URLs, or GitHub SKILL.md links in one step.",
            icon: "plus.circle",
            steps: [
                "Press ⌘I or click the + button in the Control Center toolbar to open Omni-Import.",
                "Paste a JSON block, CLI command, remote MCP URL, or GitHub skill link — agymg detects the format automatically.",
                "Choose whether to store it in Master Vault only, enable it in Global Core, or scope it directly to one workspace."
            ],
            actionLabel: "Open Import",
            action: .openOmniImport
        ),
        FeaturePlaybook(
            id: "trim-context-diet",
            title: "Trim Startup Context & Prune 30-Day Dormant Tools",
            summary: "Lower startup token usage and keep tool counts healthy by unchecking tools with zero calls over the past 30 days — without deleting anything from Master Vault.",
            icon: "gauge.with.dots.needle.33percent",
            steps: [
                "Open Health & Diagnostics (⌘4) or expand the Context Diet strip at the top of any workspace.",
                "Review MCP servers, skills, and plugins marked dormant across the last 30 days of agent transcripts.",
                "Click Prune Dormant or Used Projects Only to disable unused entries safely while keeping every definition in Master Vault."
            ],
            actionLabel: "Open Health",
            action: .openHealth
        ),
        FeaturePlaybook(
            id: "audit-and-agent-pulse",
            title: "Inspect Sync Status, Safety Audits & Jump to Waiting Agents",
            summary: "Verify target config files, catch git hygiene issues early, and jump straight to any Antigravity, Claude Code, or OpenCode session waiting for approval.",
            icon: "waveform.path.ecg",
            steps: [
                "Press ⌥⌘I to open the Right Inspector and review live Target Sync Status, Git & Safety Audits, and Runtime Manifests.",
                "Open Health & Diagnostics (⌘4) to monitor Live Agent Pulse and click any waiting session to focus its IDE or terminal.",
                "Use Auto-Fix on Proactive Guardrails to clean up duplicate plugin MCPs, broken hooks, or config drift safely."
            ],
            actionLabel: "Toggle Inspector",
            action: .toggleInspector
        )
    ]

    // MARK: - 12 Searchable Feature Atlas Entries

    public static let atlasEntries: [FeatureAtlasEntry] = [
        FeatureAtlasEntry(
            id: "vault-library",
            title: "Master Vault & Unified Library",
            category: "Core Architecture",
            icon: "archivebox",
            summary: "Your single source of truth at ~/.gemini/manager-vault for every MCP server, SKILL.md skill, and plugin bundle.",
            whenToUse: "Store tools once and enable or disable them freely; turning a tool off never deletes it from Master Vault.",
            whereToFind: "Sidebar -> Library (MCP Servers ⌘1, Skills ⌘2, Plugins ⌘3)",
            keywords: ["vault", "library", "catalog", "master", "mcp", "skills", "plugins", "storage", "safe", "unified"],
            actionLabel: "Open Library",
            action: .openLibraryMCPs
        ),
        FeatureAtlasEntry(
            id: "scope-isolation",
            title: "Global Core vs. Project Scope",
            category: "Core Architecture",
            icon: "square.split.2x1",
            summary: "Run lightweight essentials everywhere in Global Core while isolating specialized tools inside individual repositories.",
            whenToUse: "Prevent heavy database, cloud, or domain MCPs from loading in unrelated projects across Antigravity, Claude Code, and OpenCode.",
            whereToFind: "Library rows (Global switch + Scope menu) and any Workspace view",
            keywords: ["global", "project", "scope", "isolation", "gitignore", "exclude", "symlink", "wrapper", "antigravity", "claude", "opencode"],
            actionLabel: "Manage Scopes",
            action: .openLibraryMCPs
        ),
        FeatureAtlasEntry(
            id: "workspaces-autofollow",
            title: "Workspaces & Auto-Follow",
            category: "Core Architecture",
            icon: "folder.badge.person.crop",
            summary: "Connect repositories and let agymg follow your frontmost IDE or terminal window automatically.",
            whenToUse: "Switch between repos during the day and immediately see that repository's active tools in the Menu Bar and Quick-Switcher.",
            whereToFind: "Sidebar -> Workspaces and Menu Bar popover workspace selector",
            keywords: ["workspace", "workspaces", "project", "repo", "auto-follow", "autofollow", "focus", "ide", "folder"],
            actionLabel: "Open Workspace",
            action: .openActiveWorkspace
        ),
        FeatureAtlasEntry(
            id: "quick-switcher",
            title: "Quick-Switcher HUD",
            category: "Fast Access",
            icon: "bolt.horizontal.circle",
            summary: "A Spotlight-style floating palette for toggling MCPs, skills, and plugins from any app on your Mac.",
            whenToUse: "Turn a tool on or off mid-conversation without opening Control Center or hunting through JSON files.",
            whereToFind: "Global hotkey (default ⌃⌥A), ⌘K in Control Center, or the toolbar bolt button",
            keywords: ["quick", "switcher", "hud", "hotkey", "shortcut", "spotlight", "toggle", "palette", "keyboard"],
            actionLabel: "Try Quick-Switcher",
            action: .openQuickSwitcher
        ),
        FeatureAtlasEntry(
            id: "omni-import",
            title: "Omni-Import",
            category: "Fast Access",
            icon: "plus.circle",
            summary: "One universal paste box that recognizes MCP JSON blocks, npx/uvx commands, remote URLs, and GitHub SKILL.md links.",
            whenToUse: "Copy an installation snippet from documentation and add it straight into Master Vault or an active workspace.",
            whereToFind: "Toolbar + button, File -> Import MCP or Skill… (⌘I)",
            keywords: ["import", "omni", "paste", "json", "npx", "uvx", "github", "url", "add", "install"],
            actionLabel: "Open Import",
            action: .openOmniImport
        ),
        FeatureAtlasEntry(
            id: "context-diet",
            title: "Context Diet & 100-Tool Ceiling",
            category: "Health & Safety",
            icon: "gauge.with.dots.needle.33percent",
            summary: "Measures startup token overhead, tracks Antigravity's 100-tool limit, and highlights tools unused for 30 days.",
            whenToUse: "Keep prompts fast and stop Antigravity from dropping tools when too many MCP servers are enabled together.",
            whereToFind: "Top strip of any Workspace and Health & Diagnostics (⌘4)",
            keywords: ["context", "diet", "token", "tokens", "bloat", "100", "ceiling", "limit", "dormant", "prune", "deferred", "startup", "30d"],
            actionLabel: "Open Health",
            action: .openHealth
        ),
        FeatureAtlasEntry(
            id: "live-agent-pulse",
            title: "Live Agent Pulse",
            category: "Health & Safety",
            icon: "waveform.path.ecg",
            summary: "Read-only live monitor for active Antigravity, Claude Code, and OpenCode sessions with 1-click window focus.",
            whenToUse: "Spot when a background coding agent is waiting for approval and jump straight to its editor or terminal.",
            whereToFind: "Health & Diagnostics (⌘4) and the Menu Bar popover pulse strip",
            keywords: ["pulse", "live", "agent", "session", "running", "approval", "waiting", "notification", "focus", "terminal", "ide"],
            actionLabel: "View Live Pulse",
            action: .openHealth
        ),
        FeatureAtlasEntry(
            id: "proactive-guardrails",
            title: "Proactive Guardrails & Drift Repair",
            category: "Health & Safety",
            icon: "shield.lefthalf.filled",
            summary: "Detects duplicate plugin MCPs, broken session hooks, expired OAuth tokens, and harness config drift with safe Auto-Fix.",
            whenToUse: "Resolve silent tool conflicts or recover when an external CLI modifies a config file outside agymg.",
            whereToFind: "Health & Diagnostics (⌘4) and the toolbar status pill",
            keywords: ["guardrail", "guardrails", "drift", "duplicate", "oauth", "expired", "hook", "health", "autofix", "fix", "repair", "diagnostics"],
            actionLabel: "Review Guardrails",
            action: .openHealth
        ),
        FeatureAtlasEntry(
            id: "stack-presets",
            title: "Stack Presets & Copy Setup",
            category: "Authoring & Automation",
            icon: "square.stack.3d.up",
            summary: "Apply curated tool bundles for a tech stack or copy an existing workspace's setup via Merge or Replace.",
            whenToUse: "Bootstrap a new repository in seconds instead of checking MCPs and skills one by one.",
            whereToFind: "Workspace header menu (Presets & Copy Setup) and Recommendations bar",
            keywords: ["preset", "presets", "stack", "template", "copy", "setup", "merge", "replace", "recommend", "recommendations"],
            actionLabel: "Open Workspace",
            action: .openActiveWorkspace
        ),
        FeatureAtlasEntry(
            id: "skill-editor",
            title: "Skill Editor & Built-in Forking",
            category: "Authoring & Automation",
            icon: "doc.text.magnifyingglass",
            summary: "Browse multi-file SKILL.md directories, edit Vault skills with line numbers, and fork read-only built-in skills into Master Vault.",
            whenToUse: "Customize an agent instruction file or adapt a system built-in skill without touching the read-only original.",
            whereToFind: "Library -> Skills (⌘2) -> click Edit or Fork on any skill row",
            keywords: ["skill", "skills", "editor", "markdown", "fork", "builtin", "built-in", "custom", "edit", "skill.md"],
            actionLabel: "Open Skills",
            action: .openLibrarySkills
        ),
        FeatureAtlasEntry(
            id: "right-inspector",
            title: "Right Inspector & Safety Audits",
            category: "Health & Safety",
            icon: "sidebar.right",
            summary: "Contextual side panel displaying resource token costs, environment keys, Target Sync Status, git hygiene audits, and runtime manifests.",
            whenToUse: "Verify exactly what agymg wrote to disk for a workspace or inspect any selected MCP server, skill, or plugin.",
            whereToFind: "Toolbar Inspector button or View -> Toggle Inspector (⌥⌘I)",
            keywords: ["inspector", "audit", "safety", "manifest", "git", "sync", "status", "env", "preview", "sidebar"],
            actionLabel: "Toggle Inspector",
            action: .toggleInspector
        ),
        FeatureAtlasEntry(
            id: "backups-cli",
            title: "Backups, Snapshots & Headless CLI 2.0",
            category: "Authoring & Automation",
            icon: "terminal",
            summary: "Automatic pre-sync configuration snapshots (10 retained) plus a full headless CLI for scripts, CI, and AI agents.",
            whenToUse: "Restore previous harness configs safely or automate workspace provisioning with machine-readable --json commands.",
            whereToFind: "Settings -> Vault & Harnesses (⌘,) and the `agymg` command in Terminal",
            keywords: ["backup", "backups", "snapshot", "restore", "undo", "cli", "terminal", "headless", "json", "automation", "doctor", "opencode", "uninstall"],
            actionLabel: "Open Settings",
            action: .openSettings
        )
    ]

    /// Filters Feature Atlas entries using multi-token case-insensitive matching across title,
    /// category, summary, usage notes, locations, and keywords.
    public static func filteredAtlasEntries(query: String) -> [FeatureAtlasEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return atlasEntries }

        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return atlasEntries.filter { entry in
            let searchableFields: [String] = [
                entry.title.lowercased(),
                entry.category.lowercased(),
                entry.summary.lowercased(),
                entry.whenToUse.lowercased(),
                entry.whereToFind.lowercased()
            ] + entry.keywords.map { $0.lowercased() }

            return tokens.allSatisfy { token in
                searchableFields.contains { $0.contains(token) }
            }
        }
    }

    // MARK: - Keyboard Shortcuts (Dynamic Quick-Switcher Hotkey)

    public static func shortcutItems(quickSwitcherShortcut: String) -> [ShortcutReferenceItem] {
        let trimmedShortcut = quickSwitcherShortcut.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedGlobalShortcut = trimmedShortcut.isEmpty
            ? GlobalHotkeyShortcut.defaultShortcut.displayString
            : trimmedShortcut

        return [
            // Global
            ShortcutReferenceItem(
                id: "global-quick-switcher",
                category: "Global",
                keys: resolvedGlobalShortcut,
                title: "Quick-Switcher HUD (Anywhere)",
                detail: "Toggle MCP servers, skills, and plugins from any app on macOS."
            ),

            // Navigation
            ShortcutReferenceItem(
                id: "nav-control-center",
                category: "Navigation",
                keys: "⌘0",
                title: "Control Center",
                detail: "Open or bring the main agymg window to the front."
            ),
            ShortcutReferenceItem(
                id: "nav-library-mcps",
                category: "Navigation",
                keys: "⌘1",
                title: "Library: MCP Servers",
                detail: "View and scope all MCP servers in Master Vault."
            ),
            ShortcutReferenceItem(
                id: "nav-library-skills",
                category: "Navigation",
                keys: "⌘2",
                title: "Library: Skills",
                detail: "Manage Vault, built-in, and repository-local SKILL.md files."
            ),
            ShortcutReferenceItem(
                id: "nav-library-plugins",
                category: "Navigation",
                keys: "⌘3",
                title: "Library: Plugins",
                detail: "Manage Marketplace and custom plugin bundles."
            ),
            ShortcutReferenceItem(
                id: "nav-health",
                category: "Navigation",
                keys: "⌘4",
                title: "Health & Diagnostics",
                detail: "Inspect Live Agent Pulse, Context Diet, and Proactive Guardrails."
            ),
            ShortcutReferenceItem(
                id: "nav-quick-switcher",
                category: "Navigation",
                keys: "⌘K",
                title: "Quick-Switcher (In App)",
                detail: "Open the keyboard-first resource palette inside Control Center."
            ),
            ShortcutReferenceItem(
                id: "nav-find",
                category: "Navigation",
                keys: "⌘F",
                title: "Find in Current View",
                detail: "Focus the search bar in Library or Workspace views."
            ),
            ShortcutReferenceItem(
                id: "nav-inspector",
                category: "Navigation",
                keys: "⌥⌘I",
                title: "Toggle Right Inspector",
                detail: "Show or hide sync status, safety audits, and resource details."
            ),
            ShortcutReferenceItem(
                id: "nav-sidebar",
                category: "Navigation",
                keys: "⌃⌘S",
                title: "Toggle Sidebar",
                detail: "Show or hide the workspace and library navigation sidebar."
            ),

            // Actions
            ShortcutReferenceItem(
                id: "action-omni-import",
                category: "Actions",
                keys: "⌘I",
                title: "Import MCP or Skill",
                detail: "Open Omni-Import to paste JSON, CLI commands, URLs, or skills."
            ),
            ShortcutReferenceItem(
                id: "action-new-project",
                category: "Actions",
                keys: "⌘N",
                title: "New Workspace",
                detail: "Create and register a new workspace directory."
            ),
            ShortcutReferenceItem(
                id: "action-open-project",
                category: "Actions",
                keys: "⌘O",
                title: "Open Workspace",
                detail: "Connect an existing repository folder to agymg."
            ),
            ShortcutReferenceItem(
                id: "action-sync-all",
                category: "Actions",
                keys: "⌘R",
                title: "Sync All Workspaces",
                detail: "Write Global Core and every workspace config to all harnesses."
            ),
            ShortcutReferenceItem(
                id: "action-sync-active",
                category: "Actions",
                keys: "⌥⌘R",
                title: "Sync Active Workspace",
                detail: "Synchronize only the currently selected workspace."
            ),
            ShortcutReferenceItem(
                id: "action-reveal-vault",
                category: "Actions",
                keys: "⇧⌘R",
                title: "Reveal Master Vault",
                detail: "Open ~/.gemini/manager-vault in Finder."
            ),
            ShortcutReferenceItem(
                id: "action-reload-data",
                category: "Actions",
                keys: "⌥⇧⌘R",
                title: "Reload System Data",
                detail: "Rescan harnesses, plugins, and workspace files from disk."
            ),

            // Help & Settings
            ShortcutReferenceItem(
                id: "help-feature-guide",
                category: "Help & Settings",
                keys: "⇧⌘/",
                title: "Feature Guide & Playbooks",
                detail: "Open this interactive guide and workflow reference."
            ),
            ShortcutReferenceItem(
                id: "help-settings",
                category: "Help & Settings",
                keys: "⌘,",
                title: "Settings",
                detail: "Configure hotkeys, harnesses, backups, and guidance preferences."
            )
        ]
    }

    // MARK: - Headless CLI 2.0 Examples (Every Verb Validated Against CLIRunner.supportedSubcommands)

    public static let cliExamples: [CLICommandExample] = [
        CLICommandExample(
            id: "cli-status",
            title: "Check Vault & Sync Status",
            command: "agymg status --json",
            description: "Print Vault resource counts, active workspace summary, and health status as JSON.",
            category: "Inspect"
        ),
        CLICommandExample(
            id: "cli-list",
            title: "List Available MCP Servers",
            command: "agymg list mcps --json",
            description: "Inspect catalog MCP servers, skills, plugins, or registered workspaces.",
            category: "Inspect"
        ),
        CLICommandExample(
            id: "cli-brief",
            title: "Workspace Brief & Recommendations",
            command: "agymg brief --project .",
            description: "Show active tools, detected tech stack, and smart recommendations for the current repo.",
            category: "Inspect"
        ),
        CLICommandExample(
            id: "cli-set-project",
            title: "Enable Tools for Current Project",
            command: "agymg set --project . --enable-mcp supabase --enable-skill swiftui-pro",
            description: "Scope MCP servers, skills, or plugins to a single repository from the terminal.",
            category: "Configure"
        ),
        CLICommandExample(
            id: "cli-set-global",
            title: "Update Global Core",
            command: "agymg set --global --disable-mcp sequential-thinking",
            description: "Toggle Global Core resources across Antigravity, Claude Code, and OpenCode.",
            category: "Configure"
        ),
        CLICommandExample(
            id: "cli-sync",
            title: "Sync Active Repository",
            command: "agymg sync --project .",
            description: "Re-write managed harness manifests and git info/exclude rules for this project.",
            category: "Configure"
        ),
        CLICommandExample(
            id: "cli-health-fix",
            title: "Run Guardrails & Auto-Fix",
            command: "agymg health --fix",
            description: "Check for drift, duplicate plugin MCPs, and broken hooks, repairing safe issues automatically.",
            category: "Automate"
        ),
        CLICommandExample(
            id: "cli-doctor",
            title: "Full Diagnostic Report",
            command: "agymg doctor --json",
            description: "Verify Vault integrity, symlinks, file locks, and harness target health.",
            category: "Automate"
        ),
        CLICommandExample(
            id: "cli-import-skill",
            title: "Import a Skill into Master Vault",
            command: "agymg import-skill https://github.com/org/repo/tree/main/skills/my-skill",
            description: "Fetch a SKILL.md directory from a local path or GitHub URL into Master Vault.",
            category: "Automate"
        ),
        CLICommandExample(
            id: "cli-hook-session",
            title: "Emit Session-Start Hook Summary",
            command: "agymg hook-session-start --format claude-text",
            description: "Output a compact workspace tool summary for automated session-start hooks.",
            category: "Automate"
        ),
        CLICommandExample(
            id: "cli-uninstall-restore",
            title: "Restore Standalone Configs Safely",
            command: "agymg uninstall --restore",
            description: "Convert managed symlinks back into standalone directories and clean up wrappers.",
            category: "Automate"
        )
    ]
}
