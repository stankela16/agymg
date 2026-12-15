import XCTest
import SwiftUI
@testable import AntigravityManager

@MainActor
final class FeatureGuidanceTests: XCTestCase {
    private var sandboxDir: URL!
    private var suiteName: String!
    private var isolatedDefaults: UserDefaults!
    private let fm = FileManager.default

    private var previousFeatureGuidePresented: Bool = false
    private var previousFeatureGuideTab: FeatureGuideTab = .howItWorks
    private var previousOmniImportPresented: Bool = false
    private var previousOpenControlCenter: (() -> Void)?
    private var previousToggleQuickSwitcher: (@MainActor @Sendable () -> Void)?

    override func setUp() async throws {
        try await super.setUp()
        let dir = fm.temporaryDirectory.appendingPathComponent("FeatureGuidanceTests_\(UUID().uuidString)", isDirectory: true)
        let geminiDir = dir.appendingPathComponent(".gemini", isDirectory: true)
        let projectsDir = dir.appendingPathComponent("Projects", isDirectory: true)
        try fm.createDirectory(at: geminiDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: projectsDir, withIntermediateDirectories: true)
        sandboxDir = dir

        PathConstants.customGeminiDirectory = geminiDir
        PathConstants.customProjectsDirectory = projectsDir

        suiteName = "agymg.tests.guidance.\(UUID().uuidString)"
        isolatedDefaults = UserDefaults(suiteName: suiteName)!
        isolatedDefaults.removePersistentDomain(forName: suiteName)

        previousFeatureGuidePresented = WindowRouter.shared.isFeatureGuidePresented
        previousFeatureGuideTab = WindowRouter.shared.featureGuideInitialTab
        previousOmniImportPresented = WindowRouter.shared.isOmniImportPresented
        previousOpenControlCenter = WindowRouter.shared.openControlCenter
        previousToggleQuickSwitcher = WindowRouter.shared.onToggleQuickSwitcher

        GuidanceStore.shared.resetAllGuidance()
        GuidanceStore.shared.rememberedInspectorOpen = false
    }

    override func tearDown() async throws {
        WindowRouter.shared.isFeatureGuidePresented = previousFeatureGuidePresented
        WindowRouter.shared.featureGuideInitialTab = previousFeatureGuideTab
        WindowRouter.shared.isOmniImportPresented = previousOmniImportPresented
        WindowRouter.shared.openControlCenter = previousOpenControlCenter
        WindowRouter.shared.onToggleQuickSwitcher = previousToggleQuickSwitcher

        GuidanceStore.shared.resetAllGuidance()
        GuidanceStore.shared.rememberedInspectorOpen = false

        if let suiteName {
            isolatedDefaults?.removePersistentDomain(forName: suiteName)
        }
        isolatedDefaults = nil
        suiteName = nil

        if let sandboxDir {
            try? fm.removeItem(at: sandboxDir)
        }
        PathConstants.customGeminiDirectory = nil
        PathConstants.customProjectsDirectory = nil
        try await super.tearDown()
    }

    // MARK: - 1. GuidanceStore Endowed Progress & Persistence

    func testGuidanceStoreEndowedProgressAcrossEmptyPartialAndCompleteAppState() {
        let store = GuidanceStore(userDefaults: isolatedDefaults)
        let state = AppState(autoload: false)
        defer { state.cancelPendingTasks() }

        // Empty state: 0/5
        XCTAssertEqual(store.completedCount(for: state), 0)
        XCTAssertEqual(store.milestones(for: state).count, 5)
        XCTAssertTrue(store.milestones(for: state).allSatisfy { !$0.isCompleted })

        // Vault populated: 1/5
        state.servers = [
            MCPServerDefinition(id: "supabase", name: "Supabase", config: ["command": .string("npx")])
        ]
        XCTAssertEqual(store.completedCount(for: state), 1)
        XCTAssertTrue(store.milestones(for: state).first(where: { $0.milestone == .vaultReady })?.isCompleted == true)

        // Workspace connected without project-scoped tools: 2/5
        let projectPath = sandboxDir.appendingPathComponent("Projects/web-app").path
        state.projects = [ProjectProfile(id: "web-app", name: "Web App", path: projectPath)]
        XCTAssertEqual(store.completedCount(for: state), 2)
        XCTAssertTrue(store.milestones(for: state).first(where: { $0.milestone == .workspacesConnected })?.isCompleted == true)
        XCTAssertTrue(store.milestones(for: state).first(where: { $0.milestone == .isolatedProjectTool })?.isCompleted == false)

        // Project-scoped tool added: 3/5
        state.projects[0].enabledMCPServerIds = ["supabase"]
        XCTAssertEqual(store.completedCount(for: state), 3)
        XCTAssertTrue(store.milestones(for: state).first(where: { $0.milestone == .isolatedProjectTool })?.isCompleted == true)

        // Interaction milestones complete remaining 2 -> 5/5
        store.markMilestone(.triedQuickSwitcher)
        XCTAssertEqual(store.completedCount(for: state), 4)
        store.markMilestone(.checkedHealthOrInspector)
        XCTAssertEqual(store.completedCount(for: state), 5)
        XCTAssertTrue(store.milestones(for: state).allSatisfy(\.isCompleted))
    }

    func testGuidanceStorePersistenceTipDismissalInspectorPreferenceAndReset() {
        let store = GuidanceStore(userDefaults: isolatedDefaults)

        // Default values
        XCTAssertFalse(store.isChecklistDismissed)
        XCTAssertFalse(store.rememberedInspectorOpen)
        XCTAssertTrue(store.isTipVisible(.workspaceInspector))
        XCTAssertTrue(store.isTipVisible(.globalCoreLean))
        XCTAssertTrue(store.completedInteractionMilestones.isEmpty)

        // Mutate state
        store.dismissChecklist()
        store.dismissTip(.workspaceInspector)
        store.markMilestone(.triedQuickSwitcher)
        store.markMilestone(.checkedHealthOrInspector)
        store.rememberedInspectorOpen = true

        XCTAssertTrue(store.isChecklistDismissed)
        XCTAssertFalse(store.isTipVisible(.workspaceInspector))
        XCTAssertTrue(store.isTipVisible(.globalCoreLean))
        XCTAssertTrue(store.rememberedInspectorOpen)

        // Reload from isolated suite -> all mutations must persist
        let reloaded = GuidanceStore(userDefaults: isolatedDefaults)
        XCTAssertTrue(reloaded.isChecklistDismissed)
        XCTAssertFalse(reloaded.isTipVisible(.workspaceInspector))
        XCTAssertTrue(reloaded.isTipVisible(.globalCoreLean))
        XCTAssertEqual(reloaded.completedInteractionMilestones, [.triedQuickSwitcher, .checkedHealthOrInspector])
        XCTAssertTrue(reloaded.rememberedInspectorOpen)

        // Reset restores checklist, tips, and interaction milestones while preserving layout preference
        reloaded.resetAllGuidance()
        XCTAssertFalse(reloaded.isChecklistDismissed)
        XCTAssertTrue(reloaded.isTipVisible(.workspaceInspector))
        XCTAssertTrue(reloaded.isTipVisible(.globalCoreLean))
        XCTAssertTrue(reloaded.completedInteractionMilestones.isEmpty)
        XCTAssertTrue(reloaded.rememberedInspectorOpen)

        // Reload after reset verifies persistence of cleared flags
        let afterReset = GuidanceStore(userDefaults: isolatedDefaults)
        XCTAssertFalse(afterReset.isChecklistDismissed)
        XCTAssertTrue(afterReset.isTipVisible(.workspaceInspector))
        XCTAssertTrue(afterReset.completedInteractionMilestones.isEmpty)
        XCTAssertTrue(afterReset.rememberedInspectorOpen)
    }

    func testGuidanceStoreStandardDefaultsAirlockNeverWritesHostDefaultsUnderTests() {
        let hostChecklistBefore = UserDefaults.standard.object(forKey: GuidanceStore.checklistDismissedKey)
        let hostTipsBefore = UserDefaults.standard.object(forKey: GuidanceStore.dismissedTipIdsKey)
        let hostMilestonesBefore = UserDefaults.standard.object(forKey: GuidanceStore.completedMilestonesKey)
        let hostInspectorBefore = UserDefaults.standard.object(forKey: GuidanceStore.rememberedInspectorOpenKey)

        let standardStore = GuidanceStore(userDefaults: .standard)
        XCTAssertFalse(standardStore.isChecklistDismissed)
        XCTAssertFalse(standardStore.rememberedInspectorOpen)
        XCTAssertTrue(standardStore.dismissedTipIds.isEmpty)

        standardStore.dismissChecklist()
        standardStore.dismissTip(.globalCoreLean)
        standardStore.markMilestone(.triedQuickSwitcher)
        standardStore.rememberedInspectorOpen = true

        // In-memory state updates work normally
        XCTAssertTrue(standardStore.isChecklistDismissed)
        XCTAssertFalse(standardStore.isTipVisible(.globalCoreLean))
        XCTAssertTrue(standardStore.rememberedInspectorOpen)

        // Host UserDefaults.standard remains untouched
        XCTAssertEqual(
            UserDefaults.standard.object(forKey: GuidanceStore.checklistDismissedKey) as? Bool,
            hostChecklistBefore as? Bool
        )
        XCTAssertEqual(
            UserDefaults.standard.object(forKey: GuidanceStore.dismissedTipIdsKey) as? [String],
            hostTipsBefore as? [String]
        )
        XCTAssertEqual(
            UserDefaults.standard.object(forKey: GuidanceStore.completedMilestonesKey) as? [String],
            hostMilestonesBefore as? [String]
        )
        XCTAssertEqual(
            UserDefaults.standard.object(forKey: GuidanceStore.rememberedInspectorOpenKey) as? Bool,
            hostInspectorBefore as? Bool
        )
    }

    // MARK: - 2. FeatureGuideCatalog Integrity & Search

    func testFeatureGuideCatalogTabsPlaybooksAtlasShortcutsAndCLISubcommands() {
        // Tabs
        XCTAssertEqual(FeatureGuideTab.allCases.count, 4)
        for tab in FeatureGuideTab.allCases {
            XCTAssertFalse(tab.title.isEmpty)
            XCTAssertFalse(tab.systemImage.isEmpty)
            XCTAssertFalse(tab.subtitle.isEmpty)
        }

        // Playbooks (5 recipes, 3 concrete steps each)
        XCTAssertEqual(FeatureGuideCatalog.playbooks.count, 5)
        XCTAssertEqual(Set(FeatureGuideCatalog.playbooks.map(\.id)).count, 5)
        for playbook in FeatureGuideCatalog.playbooks {
            XCTAssertFalse(playbook.title.isEmpty)
            XCTAssertFalse(playbook.summary.isEmpty)
            XCTAssertFalse(playbook.icon.isEmpty)
            XCTAssertFalse(playbook.actionLabel.isEmpty)
            XCTAssertEqual(playbook.steps.count, 3, "Playbook '\(playbook.id)' should have 3 concrete steps")
            XCTAssertTrue(playbook.steps.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        }

        // Atlas (12 searchable entries)
        XCTAssertEqual(FeatureGuideCatalog.atlasEntries.count, 12)
        XCTAssertEqual(Set(FeatureGuideCatalog.atlasEntries.map(\.id)).count, 12)
        for entry in FeatureGuideCatalog.atlasEntries {
            XCTAssertFalse(entry.title.isEmpty)
            XCTAssertFalse(entry.category.isEmpty)
            XCTAssertFalse(entry.icon.isEmpty)
            XCTAssertFalse(entry.summary.isEmpty)
            XCTAssertFalse(entry.whenToUse.isEmpty)
            XCTAssertFalse(entry.whereToFind.isEmpty)
            XCTAssertFalse(entry.keywords.isEmpty)
        }

        // Search filtering
        XCTAssertEqual(FeatureGuideCatalog.filteredAtlasEntries(query: "").count, 12)
        XCTAssertEqual(FeatureGuideCatalog.filteredAtlasEntries(query: "   ").count, 12)
        XCTAssertTrue(FeatureGuideCatalog.filteredAtlasEntries(query: "token").contains(where: { $0.id == "context-diet" }))
        XCTAssertTrue(FeatureGuideCatalog.filteredAtlasEntries(query: "symlink").contains(where: { $0.id == "scope-isolation" }))
        XCTAssertTrue(FeatureGuideCatalog.filteredAtlasEntries(query: "fork").contains(where: { $0.id == "skill-editor" }))
        XCTAssertTrue(FeatureGuideCatalog.filteredAtlasEntries(query: "preset").contains(where: { $0.id == "stack-presets" }))
        XCTAssertTrue(FeatureGuideCatalog.filteredAtlasEntries(query: "token prune").contains(where: { $0.id == "context-diet" }))
        XCTAssertTrue(FeatureGuideCatalog.filteredAtlasEntries(query: "cli json").contains(where: { $0.id == "backups-cli" }))
        XCTAssertTrue(FeatureGuideCatalog.filteredAtlasEntries(query: "nonexistent-xyz-query").isEmpty)

        // Shortcuts inject dynamic Quick-Switcher hotkey and fall back safely when empty
        let customShortcuts = FeatureGuideCatalog.shortcutItems(quickSwitcherShortcut: "⌥Space")
        XCTAssertFalse(customShortcuts.isEmpty)
        XCTAssertEqual(customShortcuts.first?.keys, "⌥Space")
        XCTAssertTrue(customShortcuts.contains(where: { $0.keys == "⇧⌘/" }))
        XCTAssertTrue(customShortcuts.contains(where: { $0.keys == "⌥⌘I" }))
        XCTAssertTrue(customShortcuts.contains(where: { $0.keys == "⌘I" }))

        let fallbackShortcuts = FeatureGuideCatalog.shortcutItems(quickSwitcherShortcut: "   ")
        XCTAssertEqual(fallbackShortcuts.first?.keys, GlobalHotkeyShortcut.defaultShortcut.displayString)

        // Every CLI example MUST start with `agymg <verb>` where `<verb>` is in CLIRunner.supportedSubcommands
        XCTAssertFalse(FeatureGuideCatalog.cliExamples.isEmpty)
        XCTAssertEqual(Set(FeatureGuideCatalog.cliExamples.map(\.id)).count, FeatureGuideCatalog.cliExamples.count)
        for example in FeatureGuideCatalog.cliExamples {
            XCTAssertFalse(example.title.isEmpty)
            XCTAssertFalse(example.description.isEmpty)
            XCTAssertFalse(example.category.isEmpty)
            let tokens = example.command.split(separator: " ").map(String.init)
            XCTAssertGreaterThanOrEqual(tokens.count, 2, "CLI example '\(example.id)' must contain 'agymg <subcommand>'")
            XCTAssertEqual(tokens[0], "agymg", "CLI example '\(example.id)' must start with 'agymg'")
            XCTAssertTrue(
                CLIRunner.supportedSubcommands.contains(tokens[1]),
                "CLI example '\(example.command)' uses unsupported subcommand '\(tokens[1])'"
            )
        }
    }

    // MARK: - 3. WindowRouter Feature Guide & Milestone Hooks

    func testWindowRouterFeatureGuideRoutingAndMilestoneRecording() {
        let router = WindowRouter(userDefaults: isolatedDefaults, observeWindowLifecycle: false)
        var openCount = 0
        router.openControlCenter = { openCount += 1 }

        XCTAssertFalse(router.isFeatureGuidePresented)
        XCTAssertEqual(router.featureGuideInitialTab, .howItWorks)

        // Without opening Control Center
        router.requestFeatureGuide(tab: .shortcutsAndCLI, openControlCenterIfNeeded: false)
        XCTAssertTrue(router.isFeatureGuidePresented)
        XCTAssertEqual(router.featureGuideInitialTab, .shortcutsAndCLI)
        XCTAssertEqual(openCount, 0)

        // With opening Control Center
        router.isFeatureGuidePresented = false
        router.requestFeatureGuide(tab: .playbooks, openControlCenterIfNeeded: true)
        XCTAssertTrue(router.isFeatureGuidePresented)
        XCTAssertEqual(router.featureGuideInitialTab, .playbooks)
        XCTAssertEqual(openCount, 1)

        // Static convenience wrapper forwards to WindowRouter.shared
        WindowRouter.shared.isFeatureGuidePresented = false
        WindowRouter.requestFeatureGuide(tab: .features, openControlCenterIfNeeded: false)
        XCTAssertTrue(WindowRouter.shared.isFeatureGuidePresented)
        XCTAssertEqual(WindowRouter.shared.featureGuideInitialTab, .features)

        // toggleQuickSwitcher() and requestToggleInspector() record interaction milestones
        GuidanceStore.shared.resetAllGuidance()
        var quickSwitcherCalled = false
        router.onToggleQuickSwitcher = { quickSwitcherCalled = true }
        router.toggleQuickSwitcher()
        XCTAssertTrue(quickSwitcherCalled)
        XCTAssertTrue(GuidanceStore.shared.completedInteractionMilestones.contains(.triedQuickSwitcher))

        let tokenBefore = router.toggleInspectorToken
        router.requestToggleInspector()
        XCTAssertNotEqual(router.toggleInspectorToken, tokenBefore)
        XCTAssertTrue(GuidanceStore.shared.completedInteractionMilestones.contains(.checkedHealthOrInspector))
    }

    func testFeatureGuideActionPerformRoutesCleanly() {
        let state = AppState(autoload: false)
        defer { state.cancelPendingTasks() }

        let proj = ProjectProfile(id: "api-repo", name: "API Repo", path: sandboxDir.path)
        state.projects = [proj]

        FeatureGuideAction.openLibrarySkills.perform(state: state)
        XCTAssertEqual(state.navigationSelection, .librarySkills)

        FeatureGuideAction.openLibraryPlugins.perform(state: state)
        XCTAssertEqual(state.navigationSelection, .libraryPlugins)

        FeatureGuideAction.openLibraryMCPs.perform(state: state)
        XCTAssertEqual(state.navigationSelection, .libraryMCPs)

        FeatureGuideAction.openActiveWorkspace.perform(state: state)
        XCTAssertEqual(state.navigationSelection, .project("api-repo"))
        XCTAssertEqual(state.selectedProjectId, "api-repo")

        GuidanceStore.shared.resetAllGuidance()
        FeatureGuideAction.openHealth.perform(state: state)
        XCTAssertEqual(state.navigationSelection, .health)
        XCTAssertTrue(GuidanceStore.shared.completedInteractionMilestones.contains(.checkedHealthOrInspector))

        WindowRouter.shared.isOmniImportPresented = false
        FeatureGuideAction.openOmniImport.perform(state: state)
        XCTAssertTrue(WindowRouter.shared.isOmniImportPresented)

        var quickToggled = false
        WindowRouter.shared.onToggleQuickSwitcher = { quickToggled = true }
        FeatureGuideAction.openQuickSwitcher.perform(state: state)
        XCTAssertTrue(quickToggled)

        var inspectorToggled = false
        FeatureGuideAction.toggleInspector.perform(state: state, onOpenInspector: { inspectorToggled = true })
        XCTAssertTrue(inspectorToggled)

        var settingsOpened = false
        FeatureGuideAction.openSettings.perform(state: state, onOpenSettings: { settingsOpened = true })
        XCTAssertTrue(settingsOpened)
    }

    // MARK: - 4. Headless View Body Evaluation (Zero I/O, Zero Crashes)

    func testReusableGuidanceComponentsEvaluateBodyHeadlessly() {
        let state = AppState(autoload: false)
        defer { state.cancelPendingTasks() }

        let store = GuidanceStore(userDefaults: isolatedDefaults)

        // InfoPopoverButton (minimal & full)
        let minimalInfo = InfoPopoverButton(
            title: "Scope Isolation",
            summary: "Global Core loads everywhere; Project Scope loads in one repo."
        )
        XCTAssertNotNil(minimalInfo.body)

        let fullInfo = InfoPopoverButton(
            title: "Context Diet",
            summary: "Tracks active startup tokens and Antigravity's 100-tool limit.",
            points: [
                InfoPopoverPoint(
                    icon: "gauge.with.dots.needle.33percent",
                    heading: "100-Tool Ceiling",
                    detail: "Keep total active tools below 100 so Antigravity loads every tool reliably."
                ),
                InfoPopoverPoint(
                    icon: "clock.arrow.circlepath",
                    heading: "30-Day Dormant",
                    detail: "Flags enabled tools with zero recorded invocations over 30 days."
                )
            ],
            reassuranceNote: "Non-destructive: unchecking a tool never deletes it from Master Vault.",
            guideTab: .howItWorks
        )
        XCTAssertNotNil(fullInfo.body)

        // InlineGuidanceTipStrip (with and without CTA)
        let plainTip = InlineGuidanceTipStrip(
            message: "Press ⌥⌘I to open the Right Inspector for sync status and safety audits.",
            onDismiss: {}
        )
        XCTAssertNotNil(plainTip.body)

        let actionTip = InlineGuidanceTipStrip(
            icon: "sidebar.right",
            message: "Right Inspector shows Target Sync Status, Git & Safety Audits, and Runtime Manifests.",
            actionLabel: "Show Inspector",
            onAction: {},
            onDismiss: {}
        )
        XCTAssertNotNil(actionTip.body)

        // GuidanceChecklistStrip: collapsed (0/5), expanded (3/5), completed (5/5), dismissed
        let collapsedStrip = GuidanceChecklistStrip(state: state, store: store)
        XCTAssertNotNil(collapsedStrip.body)

        state.servers = [MCPServerDefinition(id: "github", name: "GitHub", config: ["command": .string("npx")])]
        state.projects = [ProjectProfile(id: "repo", name: "Repo", path: sandboxDir.path, enabledMCPServerIds: ["github"])]
        let expandedStrip = GuidanceChecklistStrip(state: state, store: store, initiallyExpanded: true)
        XCTAssertNotNil(expandedStrip.body)

        store.markMilestone(.triedQuickSwitcher)
        store.markMilestone(.checkedHealthOrInspector)
        let completedStrip = GuidanceChecklistStrip(state: state, store: store)
        XCTAssertNotNil(completedStrip.body)

        store.dismissChecklist()
        let dismissedStrip = GuidanceChecklistStrip(state: state, store: store)
        XCTAssertNotNil(dismissedStrip.body)
    }

    func testGuidanceComponentsContainZeroBodyIOAndZeroNestedScrollViews() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let componentsDir = repoRoot.appendingPathComponent("Sources/AntigravityManager/Views/Components", isDirectory: true)
        let files = [
            "InfoPopoverButton.swift",
            "InlineGuidanceTipStrip.swift",
            "GuidanceChecklistStrip.swift"
        ]
        let forbiddenTokens = [
            "FileManager",
            "UserDefaults",
            "JSONSerialization",
            "Process(",
            "ScrollView",
            "Bundle." + "module"
        ]

        for filename in files {
            let content = try String(contentsOf: componentsDir.appendingPathComponent(filename), encoding: .utf8)
            for token in forbiddenTokens {
                XCTAssertFalse(
                    content.contains(token),
                    "\(filename) must not contain '\(token)'"
                )
            }
        }
    }
}
