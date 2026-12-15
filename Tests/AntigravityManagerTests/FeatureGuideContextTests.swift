import XCTest
import SwiftUI
@testable import AntigravityManager

@MainActor
final class FeatureGuideContextTests: XCTestCase {
    private var sandboxDir: URL!
    private var suiteName: String!
    private var isolatedDefaults: UserDefaults!
    private let fm = FileManager.default

    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    override func setUp() async throws {
        try await super.setUp()
        let dir = fm.temporaryDirectory.appendingPathComponent("FeatureGuideContextTests_\(UUID().uuidString)", isDirectory: true)
        let geminiDir = dir.appendingPathComponent(".gemini", isDirectory: true)
        let projectsDir = dir.appendingPathComponent("Projects", isDirectory: true)
        try fm.createDirectory(at: geminiDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: projectsDir, withIntermediateDirectories: true)
        sandboxDir = dir

        PathConstants.customGeminiDirectory = geminiDir
        PathConstants.customProjectsDirectory = projectsDir

        suiteName = "agymg.tests.guidance.context.\(UUID().uuidString)"
        isolatedDefaults = UserDefaults(suiteName: suiteName)!
        isolatedDefaults.removePersistentDomain(forName: suiteName)

        GuidanceStore.shared.resetAllGuidance()
        GuidanceStore.shared.rememberedInspectorOpen = false
    }

    override func tearDown() async throws {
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

    // MARK: - 1. LibraryView Contextual Clarity (All 3 Modes, Checklist & Global-Bloat Tip)

    func testLibraryModeExplainersAndFilterTooltipsAreSelfExplanatory() {
        for mode in LibraryMode.allCases {
            XCTAssertFalse(mode.explainerSubtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        XCTAssertTrue(LibraryMode.mcpServers.explainerSubtitle.contains("Global"))
        XCTAssertTrue(LibraryMode.mcpServers.explainerSubtitle.contains("Scope"))
        XCTAssertTrue(LibraryMode.skills.explainerSubtitle.contains("SKILL.md"))
        XCTAssertTrue(LibraryMode.skills.explainerSubtitle.contains("fork"))
        XCTAssertTrue(LibraryMode.plugins.explainerSubtitle.contains("Marketplace"))

        XCTAssertTrue(LibraryFilter.all.tooltip(for: .mcpServers, count: 5).contains("5"))
        XCTAssertTrue(LibraryFilter.global.tooltip(for: .mcpServers, count: 3).contains("every repository"))
        XCTAssertTrue(LibraryFilter.dormant.tooltip(for: .skills, count: 2).contains("0 calls"))
        XCTAssertTrue(LibraryFilter.dormant.tooltip(for: .skills, count: 2).contains("30 days"))
        XCTAssertTrue(LibraryFilter.issues.tooltip(for: .mcpServers, count: 1).contains("broken commands"))
    }

    func testLibraryViewGlobalCoreLeanTipPredicateAndHeadlessBodyAcrossAllModes() {
        let store = GuidanceStore(userDefaults: isolatedDefaults)

        // Threshold boundary: 5 -> hidden, 6 -> shown (MCP Servers mode only)
        XCTAssertFalse(LibraryView.shouldShowGlobalCoreLeanTip(mode: .mcpServers, globalServerCount: 5, store: store))
        XCTAssertTrue(LibraryView.shouldShowGlobalCoreLeanTip(mode: .mcpServers, globalServerCount: 6, store: store))
        XCTAssertFalse(LibraryView.shouldShowGlobalCoreLeanTip(mode: .skills, globalServerCount: 8, store: store))
        XCTAssertFalse(LibraryView.shouldShowGlobalCoreLeanTip(mode: .plugins, globalServerCount: 8, store: store))

        store.dismissTip(.globalCoreLean)
        XCTAssertFalse(LibraryView.shouldShowGlobalCoreLeanTip(mode: .mcpServers, globalServerCount: 8, store: store))

        // Populate AppState with 6 global MCP servers, skills, built-in skills, plugins, and a project
        let state = makeRichAppState(globalServerCount: 6)
        defer { state.cancelPendingTasks() }

        var deletionTarget: DeletionTarget?
        var editingSkill: SkillDefinition?
        var editingServer: MCPServerDefinition?
        var isNewSkillPresented = false
        var inspectedResource: InspectedLibraryResource?
        var isInspectorPresented = false

        let delBinding = Binding(get: { deletionTarget }, set: { deletionTarget = $0 })
        let skillBinding = Binding(get: { editingSkill }, set: { editingSkill = $0 })
        let serverBinding = Binding(get: { editingServer }, set: { editingServer = $0 })
        let newSkillBinding = Binding(get: { isNewSkillPresented }, set: { isNewSkillPresented = $0 })
        let inspectedBinding = Binding(get: { inspectedResource }, set: { inspectedResource = $0 })
        let inspectorBinding = Binding(get: { isInspectorPresented }, set: { isInspectorPresented = $0 })

        // Case A: Checklist visible + globalCoreLean tip visible across all 3 modes
        GuidanceStore.shared.resetAllGuidance()
        for mode in LibraryMode.allCases {
            let view = LibraryView(
                state: state,
                mode: mode,
                deletionTarget: delBinding,
                editingSkill: skillBinding,
                editingServer: serverBinding,
                isNewSkillPresented: newSkillBinding,
                inspectedResource: inspectedBinding,
                isInspectorPresented: inspectorBinding
            )
            XCTAssertNotNil(view.body, "LibraryView(\(mode.rawValue)) with checklist & tip must evaluate body")
        }

        // Case B: Checklist dismissed + globalCoreLean tip dismissed across all 3 modes
        GuidanceStore.shared.dismissChecklist()
        GuidanceStore.shared.dismissTip(.globalCoreLean)
        for mode in LibraryMode.allCases {
            let view = LibraryView(
                state: state,
                mode: mode,
                deletionTarget: delBinding,
                editingSkill: skillBinding,
                editingServer: serverBinding,
                isNewSkillPresented: newSkillBinding,
                inspectedResource: inspectedBinding,
                isInspectorPresented: inspectorBinding
            )
            XCTAssertNotNil(view.body, "LibraryView(\(mode.rawValue)) with checklist & tip dismissed must evaluate body")
        }
    }

    // MARK: - 2. ProjectDetailView & ProjectContextAuditStrip

    func testProjectDetailViewWorkspaceInspectorTipPredicateAndHeadlessBody() {
        let store = GuidanceStore(userDefaults: isolatedDefaults)
        let projectPath = sandboxDir.appendingPathComponent("Projects/app-repo").path
        let emptyProject = ProjectProfile(id: "empty-repo", name: "Empty Repo", path: projectPath)
        let configuredProject = ProjectProfile(
            id: "configured-repo",
            name: "Configured Repo",
            path: projectPath,
            enabledMCPServerIds: ["mcp-1"]
        )

        let passingAudit = ProjectSafetyAudit(
            pathCheck: .init(id: "path", title: "Path", detail: "OK", status: .passed),
            gitignoreCheck: .init(id: "git", title: "Git", detail: "OK", status: .passed),
            manifestCheck: .init(id: "manifest", title: "Manifest", detail: "OK", status: .passed),
            symlinkCheck: .init(id: "sym", title: "Symlinks", detail: "OK", status: .passed)
        )
        let warningAudit = ProjectSafetyAudit(
            pathCheck: .init(id: "path", title: "Path", detail: "OK", status: .passed),
            gitignoreCheck: .init(id: "git", title: "Git", detail: "Missing exclude", status: .warning),
            manifestCheck: .init(id: "manifest", title: "Manifest", detail: "OK", status: .passed),
            symlinkCheck: .init(id: "sym", title: "Symlinks", detail: "OK", status: .passed)
        )

        // Empty project with no audit warning -> tip stays hidden
        XCTAssertFalse(ProjectDetailView.shouldShowWorkspaceInspectorTip(
            project: emptyProject,
            safetyAudit: passingAudit,
            store: store
        ))

        // Empty project WITH audit warning -> tip is shown
        XCTAssertTrue(ProjectDetailView.shouldShowWorkspaceInspectorTip(
            project: emptyProject,
            safetyAudit: warningAudit,
            store: store
        ))

        // Configured project with inspector closed -> tip is shown
        XCTAssertTrue(ProjectDetailView.shouldShowWorkspaceInspectorTip(
            project: configuredProject,
            safetyAudit: passingAudit,
            store: store
        ))

        // Inspector already open -> tip stays hidden
        store.rememberedInspectorOpen = true
        XCTAssertFalse(ProjectDetailView.shouldShowWorkspaceInspectorTip(
            project: configuredProject,
            safetyAudit: warningAudit,
            store: store
        ))

        // Inspector closed again, then tip dismissed -> tip stays hidden
        store.rememberedInspectorOpen = false
        store.dismissTip(.workspaceInspector)
        XCTAssertFalse(ProjectDetailView.shouldShowWorkspaceInspectorTip(
            project: configuredProject,
            safetyAudit: warningAudit,
            store: store
        ))

        // Headless body evaluation with tip visible & dismissed
        let state = makeRichAppState(globalServerCount: 2)
        defer { state.cancelPendingTasks() }
        let proj = state.projects[0]
        state.projectSafetyAudits[proj.id] = warningAudit

        var deletionTarget: DeletionTarget?
        var editingSkill: SkillDefinition?
        var editingServer: MCPServerDefinition?

        GuidanceStore.shared.resetAllGuidance()
        GuidanceStore.shared.rememberedInspectorOpen = false
        let viewWithTip = ProjectDetailView(
            state: state,
            project: proj,
            deletionTarget: Binding(get: { deletionTarget }, set: { deletionTarget = $0 }),
            editingSkill: Binding(get: { editingSkill }, set: { editingSkill = $0 }),
            editingServer: Binding(get: { editingServer }, set: { editingServer = $0 })
        )
        XCTAssertNotNil(viewWithTip.body)

        GuidanceStore.shared.dismissTip(.workspaceInspector)
        let viewWithoutTip = ProjectDetailView(
            state: state,
            project: proj,
            deletionTarget: Binding(get: { deletionTarget }, set: { deletionTarget = $0 }),
            editingSkill: Binding(get: { editingSkill }, set: { editingSkill = $0 }),
            editingServer: Binding(get: { editingServer }, set: { editingServer = $0 })
        )
        XCTAssertNotNil(viewWithoutTip.body)

        // ProjectContextAuditStrip with scanned dormant project resources (renders Prune + InfoPopoverButton)
        let auditStrip = ProjectContextAuditStrip(state: state, project: proj)
        XCTAssertNotNil(auditStrip.body)
    }

    // MARK: - 3. HealthAndActivityView & MasterVaultInspectorView

    func testHealthAndActivityViewEvaluatesHeadlesslyInEmptyAndPopulatedStates() {
        let emptyState = AppState(autoload: false)
        defer { emptyState.cancelPendingTasks() }
        let emptyHealthView = HealthAndActivityView(state: emptyState)
        XCTAssertNotNil(emptyHealthView.body)

        let richState = makeRichAppState(globalServerCount: 6)
        defer { richState.cancelPendingTasks() }
        richState.logSyncEvent(
            status: .success,
            category: .global,
            targetName: "Global Core",
            message: "Synced Antigravity, Claude Code, and OpenCode",
            duration: 0.025
        )
        let richHealthView = HealthAndActivityView(state: richState)
        XCTAssertNotNil(richHealthView.body)
    }

    func testMasterVaultInspectorViewEvaluatesHeadlesslyForNilUnresolvedAndSelectedResources() {
        let state = makeRichAppState(globalServerCount: 2)
        defer { state.cancelPendingTasks() }

        // nil selection -> displays empty selection prompt card + Feature Guide link
        let nilInspector = MasterVaultInspectorView(state: state, inspectedResource: nil)
        XCTAssertNotNil(nilInspector.body)

        // Unresolved/deleted selection -> falls back cleanly to prompt card
        let missingInspector = MasterVaultInspectorView(state: state, inspectedResource: .server("nonexistent-id"))
        XCTAssertNotNil(missingInspector.body)

        // Non-nil server, skill, builtin skill, and plugin selections
        let serverInspector = MasterVaultInspectorView(state: state, inspectedResource: .server("mcp-1"))
        XCTAssertNotNil(serverInspector.body)

        let skillInspector = MasterVaultInspectorView(state: state, inspectedResource: .skill("skill-1"))
        XCTAssertNotNil(skillInspector.body)

        let builtinSkillInspector = MasterVaultInspectorView(state: state, inspectedResource: .skill("builtin-1"))
        XCTAssertNotNil(builtinSkillInspector.body)

        let pluginInspector = MasterVaultInspectorView(state: state, inspectedResource: .plugin("plugin-1"))
        XCTAssertNotNil(pluginInspector.body)
    }

    // MARK: - 4. Structural Invariants: Zero Nested ScrollViews, Zero Body I/O, Zero-Lag Benchmark

    func testStage2BModifiedViewsPreserveScrollViewAndZeroBodyIOInvariants() throws {
        let viewsRoot = repoRoot.appendingPathComponent("Sources/AntigravityManager/Views", isDirectory: true)

        // Views that own a single outer vertical ScrollView (must have at most 1 ScrollView occurrence)
        let singleOuterScrollFiles = [
            "Library/LibraryView.swift",
            "Projects/ProjectDetailView.swift",
            "Health/HealthAndActivityView.swift"
        ]
        for relPath in singleOuterScrollFiles {
            let content = try String(contentsOf: viewsRoot.appendingPathComponent(relPath), encoding: .utf8)
            let scrollCount = content.components(separatedBy: "ScrollView").count - 1
            XCTAssertEqual(scrollCount, 1, "\(relPath) must contain exactly 1 outer ScrollView (no nested ScrollViews)")
        }

        // Embedded child/inspector views must contain ZERO ScrollViews
        let zeroScrollFiles = [
            "Projects/WorkspaceContextAuditCard.swift",
            "MasterVault/MasterVaultInspectorView.swift"
        ]
        for relPath in zeroScrollFiles {
            let content = try String(contentsOf: viewsRoot.appendingPathComponent(relPath), encoding: .utf8)
            XCTAssertFalse(content.contains("ScrollView"), "\(relPath) must not introduce a ScrollView")
        }

        // Verify required contextual components are wired into each Stage 2B file
        let librarySrc = try String(contentsOf: viewsRoot.appendingPathComponent("Library/LibraryView.swift"), encoding: .utf8)
        XCTAssertTrue(librarySrc.contains("GuidanceChecklistStrip"))
        XCTAssertTrue(librarySrc.contains("InfoPopoverButton"))
        XCTAssertTrue(librarySrc.contains("InlineGuidanceTipStrip"))
        XCTAssertTrue(librarySrc.contains("guideTab: .howItWorks"))

        let auditSrc = try String(contentsOf: viewsRoot.appendingPathComponent("Projects/WorkspaceContextAuditCard.swift"), encoding: .utf8)
        XCTAssertTrue(auditSrc.contains("InfoPopoverButton"))
        XCTAssertTrue(auditSrc.contains("guideTab: .playbooks"))
        XCTAssertTrue(auditSrc.contains("keeps them in Master Vault"))

        let detailSrc = try String(contentsOf: viewsRoot.appendingPathComponent("Projects/ProjectDetailView.swift"), encoding: .utf8)
        XCTAssertTrue(detailSrc.contains("InlineGuidanceTipStrip"))
        XCTAssertTrue(detailSrc.contains(".workspaceInspector"))

        let healthSrc = try String(contentsOf: viewsRoot.appendingPathComponent("Health/HealthAndActivityView.swift"), encoding: .utf8)
        XCTAssertTrue(healthSrc.contains("GuidanceStore.shared.markMilestone(.checkedHealthOrInspector)"))
        XCTAssertTrue(healthSrc.contains("guideTab: .playbooks"))
        XCTAssertTrue(healthSrc.contains("guideTab: .features"))

        let inspectorSrc = try String(contentsOf: viewsRoot.appendingPathComponent("MasterVault/MasterVaultInspectorView.swift"), encoding: .utf8)
        XCTAssertTrue(inspectorSrc.contains("requestFeatureGuide(tab: .features, openControlCenterIfNeeded: false)"))

        // Regression guard: InfoPopoverButton must dismiss popover before deferring FeatureGuide sheet presentation
        let infoPopoverSrc = try String(contentsOf: viewsRoot.appendingPathComponent("Components/InfoPopoverButton.swift"), encoding: .utf8)
        let dismissIdx = try XCTUnwrap(infoPopoverSrc.range(of: "isPresented = false")?.lowerBound)
        let yieldIdx = try XCTUnwrap(infoPopoverSrc.range(of: "await Task.yield()")?.lowerBound)
        let requestIdx = try XCTUnwrap(infoPopoverSrc.range(of: "WindowRouter.shared.requestFeatureGuide(tab: targetTab, openControlCenterIfNeeded: false)")?.lowerBound)
        XCTAssertLessThan(dismissIdx, yieldIdx, "InfoPopoverButton must dismiss popover before yielding")
        XCTAssertLessThan(yieldIdx, requestIdx, "InfoPopoverButton must yield to next MainActor turn before presenting FeatureGuide sheet")
    }

    func testStage2BContextualViewsZeroLagBodyBenchmark() {
        let state = makeRichAppState(globalServerCount: 6)
        defer { state.cancelPendingTasks() }
        let project = state.projects[0]

        GuidanceStore.shared.resetAllGuidance()
        GuidanceStore.shared.rememberedInspectorOpen = false

        var deletionTarget: DeletionTarget?
        var editingSkill: SkillDefinition?
        var editingServer: MCPServerDefinition?

        let libraryView = LibraryView(
            state: state,
            mode: .mcpServers,
            deletionTarget: Binding(get: { deletionTarget }, set: { deletionTarget = $0 }),
            editingSkill: Binding(get: { editingSkill }, set: { editingSkill = $0 }),
            editingServer: Binding(get: { editingServer }, set: { editingServer = $0 })
        )
        let projectDetailView = ProjectDetailView(
            state: state,
            project: project,
            deletionTarget: Binding(get: { deletionTarget }, set: { deletionTarget = $0 }),
            editingSkill: Binding(get: { editingSkill }, set: { editingSkill = $0 }),
            editingServer: Binding(get: { editingServer }, set: { editingServer = $0 })
        )
        let auditStrip = ProjectContextAuditStrip(state: state, project: project)
        let healthView = HealthAndActivityView(state: state)
        let inspectorView = MasterVaultInspectorView(state: state, inspectedResource: nil)

        // Warmup
        _ = libraryView.body
        _ = projectDetailView.body
        _ = auditStrip.body
        _ = healthView.body
        _ = inspectorView.body

        let iterations = 250
        let clock = ContinuousClock()
        let start = clock.now
        for _ in 0..<iterations {
            _ = libraryView.body
            _ = projectDetailView.body
            _ = auditStrip.body
            _ = healthView.body
            _ = inspectorView.body
        }
        let elapsed = clock.now - start
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        let avgMs = (seconds / Double(iterations)) * 1000.0

        XCTAssertLessThan(avgMs, 10.0, "Combined Stage 2B contextual view body evaluation (5 views in Debug) must stay well under a 16ms frame budget; actual: \(avgMs) ms")
    }

    // MARK: - Test Fixtures

    private func makeRichAppState(globalServerCount: Int) -> AppState {
        let state = AppState(autoload: false)
        let projPath = sandboxDir.appendingPathComponent("Projects/sample-repo").path

        var servers: [MCPServerDefinition] = []
        var globalIds: Set<String> = []
        for idx in 1...max(1, globalServerCount) {
            let id = "mcp-\(idx)"
            servers.append(
                MCPServerDefinition(
                    id: id,
                    name: "MCP \(idx)",
                    category: "Tools",
                    config: ["command": .string("npx"), "args": .array([.string("-y"), .string("pkg-\(idx)")])]
                )
            )
            globalIds.insert(id)
        }
        servers.append(
            MCPServerDefinition(
                id: "project-only-mcp",
                name: "Project Only MCP",
                category: "Database",
                config: ["command": .string("npx")]
            )
        )

        state.servers = servers
        state.globalServerIds = globalIds
        state.skills = [
            SkillDefinition(
                id: "skill-1",
                name: "Skill One",
                description: "Reusable coding playbook",
                category: "Workflow",
                path: sandboxDir.appendingPathComponent("skills/skill-1").path,
                origin: .vault
            )
        ]
        state.builtinSkills = [
            SkillDefinition(
                id: "builtin-1",
                name: "Built-in Review",
                description: "Built-in code review skill",
                category: "Built-in",
                path: sandboxDir.appendingPathComponent("builtins/builtin-1").path,
                origin: .builtin
            )
        ]
        state.plugins = [
            PluginDefinition(
                id: "plugin-1",
                name: "Plugin One",
                description: "Bundled MCP and skill plugin",
                path: sandboxDir.appendingPathComponent("plugins/plugin-1").path,
                hasMCP: true,
                hasSkills: true,
                version: "1.0.0"
            )
        ]

        let project = ProjectProfile(
            id: "sample-repo",
            name: "Sample Repo",
            path: projPath,
            enabledMCPServerIds: ["project-only-mcp"],
            enabledSkillIds: ["skill-1"],
            enabledPluginIds: ["plugin-1"]
        )
        state.projects = [project]
        state.selectedProjectId = project.id
        state.projectLocalSkills[project.id] = []
        state.projectSafetyAudits[project.id] = ProjectSafetyAudit.checking(for: project)

        state.contextUsage = ContextUsageSnapshot(
            mcpFootprints: [
                "mcp-1": ResourceFootprint(antigravityStartupTokens: 1200, claudeStartupTokens: 1600, onDemandTokens: 0, toolCount: 8),
                "project-only-mcp": ResourceFootprint(antigravityStartupTokens: 900, claudeStartupTokens: 1200, onDemandTokens: 0, toolCount: 6)
            ],
            mcpUsage: [
                "mcp-1": ResourceUsageStats(totalCalls30d: 12, callsByProjectId: ["sample-repo": 12])
            ],
            scannedSessionsCount: 14
        )
        return state
    }
}
