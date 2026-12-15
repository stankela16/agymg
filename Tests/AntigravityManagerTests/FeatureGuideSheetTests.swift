import XCTest
import SwiftUI
import AppKit
@testable import AntigravityManager

@MainActor
final class FeatureGuideSheetTests: XCTestCase {
    private var sandboxDir: URL!
    private var suiteName: String!
    private var isolatedDefaults: UserDefaults!
    private let fm = FileManager.default

    private var previousFeatureGuidePresented: Bool = false
    private var previousFeatureGuideTab: FeatureGuideTab = .howItWorks
    private var previousOmniImportPresented: Bool = false
    private var previousOpenControlCenter: (() -> Void)?

    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    override func setUp() async throws {
        try await super.setUp()
        let dir = fm.temporaryDirectory.appendingPathComponent("FeatureGuideSheetTests_\(UUID().uuidString)", isDirectory: true)
        let geminiDir = dir.appendingPathComponent(".gemini", isDirectory: true)
        let projectsDir = dir.appendingPathComponent("Projects", isDirectory: true)
        try fm.createDirectory(at: geminiDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: projectsDir, withIntermediateDirectories: true)
        sandboxDir = dir

        PathConstants.customGeminiDirectory = geminiDir
        PathConstants.customProjectsDirectory = projectsDir

        suiteName = "agymg.tests.guideSheet.\(UUID().uuidString)"
        isolatedDefaults = UserDefaults(suiteName: suiteName)!
        isolatedDefaults.removePersistentDomain(forName: suiteName)

        previousFeatureGuidePresented = WindowRouter.shared.isFeatureGuidePresented
        previousFeatureGuideTab = WindowRouter.shared.featureGuideInitialTab
        previousOmniImportPresented = WindowRouter.shared.isOmniImportPresented
        previousOpenControlCenter = WindowRouter.shared.openControlCenter

        GuidanceStore.shared.resetAllGuidance()
        GuidanceStore.shared.rememberedInspectorOpen = false
    }

    override func tearDown() async throws {
        WindowRouter.shared.isFeatureGuidePresented = previousFeatureGuidePresented
        WindowRouter.shared.featureGuideInitialTab = previousFeatureGuideTab
        WindowRouter.shared.isOmniImportPresented = previousOmniImportPresented
        WindowRouter.shared.openControlCenter = previousOpenControlCenter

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

    // MARK: - 1. FeatureGuideSheet All 4 Tabs Headless Evaluation & Geometry

    func testFeatureGuideSheetEvaluatesAllFourTabsHeadlessly() {
        let emptyState = AppState(autoload: false)
        defer { emptyState.cancelPendingTasks() }

        for tab in FeatureGuideTab.allCases {
            let sheet = FeatureGuideSheet(
                state: emptyState,
                initialTab: tab,
                onOpenInspector: {},
                onDismiss: {}
            )
            XCTAssertNotNil(sheet.body, "FeatureGuideSheet should evaluate body cleanly for \(tab.rawValue) with empty state")

            let host = NSHostingView(rootView: sheet)
            host.layout()
            XCTAssertEqual(host.fittingSize.width, 720, accuracy: 2.0, "Sheet width should remain 720pt on \(tab.rawValue)")
            XCTAssertEqual(host.fittingSize.height, 560, accuracy: 2.0, "Sheet height should remain 560pt on \(tab.rawValue)")
        }

        let populatedState = makePopulatedState()
        defer { populatedState.cancelPendingTasks() }

        // Exercise dismissed-guidance branch in Tab 1 footer strip as well
        GuidanceStore.shared.dismissChecklist()
        GuidanceStore.shared.dismissTip(.workspaceInspector)

        for tab in FeatureGuideTab.allCases {
            let sheet = FeatureGuideSheet(
                state: populatedState,
                initialTab: tab,
                onOpenInspector: {},
                onDismiss: {}
            )
            XCTAssertNotNil(sheet.body, "FeatureGuideSheet should evaluate body cleanly for \(tab.rawValue) with populated state")

            let host = NSHostingView(rootView: sheet)
            host.layout()
            XCTAssertEqual(host.fittingSize.width, 720, accuracy: 2.0)
            XCTAssertEqual(host.fittingSize.height, 560, accuracy: 2.0)
        }
    }

    // MARK: - 2. Entry Point Views & Commands Headless Evaluation

    func testEntryPointsEvaluateBodyHeadlessly() {
        let state = makePopulatedState()
        defer { state.cancelPendingTasks() }

        // ControlCenterView (default, health, and project routes)
        let ccView = ControlCenterView(state: state)
        XCTAssertNotNil(ccView.body)
        let ccHost = NSHostingView(rootView: ccView.frame(width: 1120, height: 720))
        ccHost.layout()
        XCTAssertGreaterThan(ccHost.fittingSize.width, 0)
        XCTAssertGreaterThan(ccHost.fittingSize.height, 0)

        state.navigationSelection = .health
        XCTAssertNotNil(ControlCenterView(state: state).body)

        // ControlCenterToolbar
        var inspectorOpen = false
        let inspectorBinding = Binding(get: { inspectorOpen }, set: { inspectorOpen = $0 })
        let toolbar = ControlCenterToolbar(state: state, isInspectorPresented: inspectorBinding)
        XCTAssertNotNil(toolbar.body)

        let toolbarHost = NSHostingView(
            rootView: EmptyView().toolbar {
                ControlCenterToolbar(state: state, isInspectorPresented: inspectorBinding)
            }
        )
        toolbarHost.layout()

        // AntigravityCommands
        let commands = AntigravityCommands(state: state)
        XCTAssertNotNil(commands.body)

        // SettingsGeneralTab
        let settingsGeneral = SettingsGeneralTab(state: state)
        XCTAssertNotNil(settingsGeneral.body)
        let settingsHost = NSHostingView(rootView: settingsGeneral.frame(width: 560, height: 460))
        settingsHost.layout()
        XCTAssertGreaterThan(settingsHost.fittingSize.width, 0)
        XCTAssertGreaterThan(settingsHost.fittingSize.height, 0)

        // MenuBarPopoverView
        let popover = MenuBarPopoverView(state: state)
        XCTAssertNotNil(popover.body)
    }

    // MARK: - 3. Inspector Persistence & Health Milestone Synchronization

    func testInspectorPersistenceAndHealthMilestoneViaGuidanceStore() {
        let store = GuidanceStore(userDefaults: isolatedDefaults)
        let state = makePopulatedState()
        defer { state.cancelPendingTasks() }

        XCTAssertFalse(store.rememberedInspectorOpen)
        XCTAssertFalse(store.completedInteractionMilestones.contains(.checkedHealthOrInspector))

        // Opening Inspector persists preference and records milestone
        ControlCenterView.persistInspectorState(true, store: store)
        XCTAssertTrue(store.rememberedInspectorOpen)
        XCTAssertTrue(store.completedInteractionMilestones.contains(.checkedHealthOrInspector))

        // Reloading from isolated defaults preserves open state
        let reloadedOpen = GuidanceStore(userDefaults: isolatedDefaults)
        XCTAssertTrue(reloadedOpen.rememberedInspectorOpen)
        XCTAssertTrue(reloadedOpen.completedInteractionMilestones.contains(.checkedHealthOrInspector))

        // Reset Tips clears milestones while keeping rememberedInspectorOpen == true;
        // restoring the already-open layout must NOT spuriously re-credit checkedHealthOrInspector.
        reloadedOpen.resetAllGuidance()
        XCTAssertTrue(reloadedOpen.rememberedInspectorOpen)
        XCTAssertFalse(reloadedOpen.completedInteractionMilestones.contains(.checkedHealthOrInspector))
        ControlCenterView.persistInspectorState(true, store: reloadedOpen)
        XCTAssertFalse(
            reloadedOpen.completedInteractionMilestones.contains(.checkedHealthOrInspector),
            "Restoring an already-open inspector state must not spuriously re-credit checkedHealthOrInspector"
        )

        // Closing Inspector persists false; re-opening explicitly credits the milestone again
        ControlCenterView.persistInspectorState(false, store: reloadedOpen)
        XCTAssertFalse(reloadedOpen.rememberedInspectorOpen)
        ControlCenterView.persistInspectorState(true, store: reloadedOpen)
        XCTAssertTrue(reloadedOpen.rememberedInspectorOpen)
        XCTAssertTrue(reloadedOpen.completedInteractionMilestones.contains(.checkedHealthOrInspector))

        // Closing Inspector persists false while preserving earned milestone
        ControlCenterView.persistInspectorState(false, store: reloadedOpen)
        XCTAssertFalse(reloadedOpen.rememberedInspectorOpen)
        let reloadedClosed = GuidanceStore(userDefaults: isolatedDefaults)
        XCTAssertFalse(reloadedClosed.rememberedInspectorOpen)
        XCTAssertTrue(reloadedClosed.completedInteractionMilestones.contains(.checkedHealthOrInspector))

        // Initializing ControlCenterView with rememberedInspectorOpen == true must start open without mutating milestones
        GuidanceStore.shared.rememberedInspectorOpen = true
        GuidanceStore.shared.resetAllGuidance()
        let restoredView = ControlCenterView(state: state)
        XCTAssertNotNil(restoredView.body)
        XCTAssertFalse(
            GuidanceStore.shared.completedInteractionMilestones.contains(.checkedHealthOrInspector),
            "Initializing ControlCenterView with rememberedInspectorOpen == true must not spuriously credit milestone"
        )

        // Resetting guidance clears milestone; visiting .health or legacy .syncLogs re-credits it
        reloadedClosed.resetAllGuidance()
        XCTAssertFalse(reloadedClosed.completedInteractionMilestones.contains(.checkedHealthOrInspector))

        ControlCenterView.markHealthMilestoneIfNeeded(for: .libraryMCPs, state: state, store: reloadedClosed)
        XCTAssertFalse(reloadedClosed.completedInteractionMilestones.contains(.checkedHealthOrInspector))

        ControlCenterView.markHealthMilestoneIfNeeded(for: .health, state: state, store: reloadedClosed)
        XCTAssertTrue(reloadedClosed.completedInteractionMilestones.contains(.checkedHealthOrInspector))

        reloadedClosed.resetAllGuidance()
        ControlCenterView.markHealthMilestoneIfNeeded(for: .syncLogs, state: state, store: reloadedClosed)
        XCTAssertTrue(
            reloadedClosed.completedInteractionMilestones.contains(.checkedHealthOrInspector),
            "Legacy .syncLogs normalizes to .health and must mark checkedHealthOrInspector"
        )
    }

    // MARK: - 4. Menu Bar Popover Height Preservation (Zero Footprint Regression)

    func testMenuBarPopoverHeightPreservedWithGuideMenuItem() {
        let emptyState = AppState(autoload: false)
        defer { emptyState.cancelPendingTasks() }
        let emptyHost = NSHostingView(rootView: MenuBarPopoverView(state: emptyState))
        emptyHost.layout()
        XCTAssertEqual(emptyHost.fittingSize.width, DesignTokens.Dimensions.popoverWidth, accuracy: 2.0)
        XCTAssertLessThanOrEqual(
            emptyHost.fittingSize.height,
            DesignTokens.Dimensions.popoverMaxHeight,
            "Empty MenuBarPopoverView must stay within compact popover max height"
        )

        let populatedState = makePopulatedState()
        defer { populatedState.cancelPendingTasks() }
        populatedState.servers = (1...12).map { idx in
            MCPServerDefinition(id: "srv-\(idx)", name: "Server \(idx)", category: "Tools", config: ["command": .string("npx srv-\(idx)")])
        }
        populatedState.globalServerIds = ["srv-1", "srv-2"]
        populatedState.selectedProjectId = populatedState.projects.first?.id

        let populatedHost = NSHostingView(rootView: MenuBarPopoverView(state: populatedState))
        populatedHost.layout()
        XCTAssertEqual(populatedHost.fittingSize.width, DesignTokens.Dimensions.popoverWidth, accuracy: 2.0)
        XCTAssertGreaterThanOrEqual(populatedHost.fittingSize.height, 420.0)
        XCTAssertLessThanOrEqual(populatedHost.fittingSize.height, DesignTokens.Dimensions.popoverMaxHeight + 24.0)
    }

    // MARK: - 5. Source Hygiene, Zero Body I/O, Zero Nested ScrollViews & Entry-Point Wiring

    func testFeatureGuideSheetZeroBodyIOZeroNestedScrollViewsAndEntryPointWiring() throws {
        let sourcesRoot = repoRoot.appendingPathComponent("Sources/AntigravityManager", isDirectory: true)
        let guideSource = try String(
            contentsOf: sourcesRoot.appendingPathComponent("Views/Guide/FeatureGuideSheet.swift"),
            encoding: .utf8
        )

        // Zero disk I/O or forbidden APIs
        for forbidden in ["FileManager", "UserDefaults", "JSONSerialization", "Process(", "Bundle." + "module"] {
            XCTAssertFalse(guideSource.contains(forbidden), "FeatureGuideSheet.swift must not contain '\(forbidden)'")
        }

        // Verify zero nested ScrollViews by tracking brace depth around every `ScrollView {`
        var insideScrollViewDepth: Int? = nil
        var braceDepth = 0
        for line in guideSource.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let opensScrollView = trimmed.hasPrefix("ScrollView {") || trimmed.hasPrefix("ScrollView(") || trimmed.contains(" ScrollView {") || trimmed.contains(" ScrollView(")
            if opensScrollView {
                XCTAssertNil(insideScrollViewDepth, "Nested ScrollView detected inside FeatureGuideSheet.swift at line: \(trimmed)")
                insideScrollViewDepth = braceDepth
            }
            for ch in line {
                if ch == "{" { braceDepth += 1 }
                else if ch == "}" { braceDepth -= 1 }
            }
            if let depth = insideScrollViewDepth, braceDepth <= depth {
                insideScrollViewDepth = nil
            }
        }

        // Entry-point wiring guards
        let commandsSource = try String(contentsOf: sourcesRoot.appendingPathComponent("App/AntigravityCommands.swift"), encoding: .utf8)
        XCTAssertTrue(commandsSource.contains("Feature Guide & Playbooks…"))
        XCTAssertTrue(commandsSource.contains("Keyboard Shortcuts & CLI…"))
        XCTAssertTrue(commandsSource.contains(".keyboardShortcut(\"/\", modifiers: [.command, .shift])"))

        let toolbarSource = try String(contentsOf: sourcesRoot.appendingPathComponent("Views/Components/ControlCenterToolbar.swift"), encoding: .utf8)
        XCTAssertTrue(toolbarSource.contains("questionmark.circle"))
        XCTAssertTrue(toolbarSource.contains("WindowRouter.shared.requestFeatureGuide(tab: .howItWorks, openControlCenterIfNeeded: false)"))

        let controlCenterSource = try String(contentsOf: sourcesRoot.appendingPathComponent("Views/ControlCenterView.swift"), encoding: .utf8)
        XCTAssertTrue(controlCenterSource.contains(".sheet(isPresented: Bindable(WindowRouter.shared).isFeatureGuidePresented, onDismiss:"))
        XCTAssertTrue(controlCenterSource.contains("self._isInspectorPresented = State(initialValue: GuidanceStore.shared.rememberedInspectorOpen)"))
        XCTAssertTrue(controlCenterSource.contains("guard store.rememberedInspectorOpen != isOpen else { return }"))
        XCTAssertTrue(controlCenterSource.contains("markHealthMilestoneIfNeeded"))

        let menuBarSource = try String(contentsOf: sourcesRoot.appendingPathComponent("Views/MenuBarPopoverView.swift"), encoding: .utf8)
        XCTAssertTrue(menuBarSource.contains("Feature Guide & Shortcuts…"))
        XCTAssertTrue(menuBarSource.contains("WindowRouter.shared.requestFeatureGuide(tab: .howItWorks)"))

        let settingsGeneralSource = try String(contentsOf: sourcesRoot.appendingPathComponent("Views/SettingsGeneralTab.swift"), encoding: .utf8)
        XCTAssertTrue(settingsGeneralSource.contains("Section(\"Guidance & Help\")"))
        XCTAssertTrue(settingsGeneralSource.contains("GuidanceStore.shared.resetAllGuidance()"))
        XCTAssertTrue(settingsGeneralSource.contains("Open Guide…"))
    }

    // MARK: - Fixture Helper

    private func makePopulatedState() -> AppState {
        let state = AppState(autoload: false)
        state.isProjectsFolderAuthorized = true
        state.servers = [
            MCPServerDefinition(id: "github", name: "GitHub", category: "Git", config: ["command": .string("npx github")]),
            MCPServerDefinition(id: "supabase", name: "Supabase", category: "Database", config: ["command": .string("npx supabase")])
        ]
        state.globalServerIds = ["github"]
        state.skills = [
            SkillDefinition(
                id: "swiftui-pro",
                name: "SwiftUI Pro",
                description: "Native macOS SwiftUI layout guidelines",
                category: "Swift & Apple",
                path: sandboxDir.appendingPathComponent(".gemini/manager-vault/skills/swiftui-pro").path,
                origin: .vault
            )
        ]
        state.globalSkillIds = ["swiftui-pro"]
        state.plugins = [
            PluginDefinition(
                id: "sentry-plugin",
                name: "Sentry",
                path: sandboxDir.appendingPathComponent(".gemini/manager-vault/plugins/sentry-plugin").path,
                hasMCP: true,
                hasSkills: true
            )
        ]
        state.globalPluginIds = ["sentry-plugin"]

        let projA = ProjectProfile(
            id: "api-service",
            name: "api-service",
            path: sandboxDir.appendingPathComponent("Projects/api-service").path,
            enabledMCPServerIds: ["supabase"],
            enabledSkillIds: ["swiftui-pro"]
        )
        let projB = ProjectProfile(
            id: "ios-client",
            name: "ios-client",
            path: sandboxDir.appendingPathComponent("Projects/ios-client").path
        )
        state.projects = [projA, projB]
        state.selectedProjectId = projA.id
        return state
    }
}
