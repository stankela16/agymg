import XCTest
import AppKit
import Darwin
@testable import AntigravityManager

@MainActor
final class V2AppStateAndLifecycleTests: XCTestCase {
    private let fm = FileManager.default
    private var sandbox: URL!
    private var geminiDir: URL!
    private var projectsRoot: URL!

    override func setUp() async throws {
        try await super.setUp()
        sandbox = fm.temporaryDirectory.appendingPathComponent("V2AppStateLifecycle_\(UUID().uuidString)", isDirectory: true)
        geminiDir = sandbox.appendingPathComponent(".gemini", isDirectory: true)
        projectsRoot = sandbox.appendingPathComponent("Developer", isDirectory: true)
        try fm.createDirectory(at: geminiDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: projectsRoot, withIntermediateDirectories: true)

        PathConstants.customGeminiDirectory = geminiDir
        PathConstants.customProjectsDirectory = projectsRoot
        ProjectFolderAccessManager.shared.resetAuthorization()
    }

    override func tearDown() async throws {
        ProjectFolderAccessManager.shared.resetAuthorization()
        if let sandbox {
            try? fm.removeItem(at: sandbox)
        }
        PathConstants.customGeminiDirectory = nil
        PathConstants.customProjectsDirectory = nil
        try await super.tearDown()
    }

    private func makeIsolatedDefaults() -> (suite: UserDefaults, name: String) {
        let name = "agymg.v2.state.test.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        return (suite, name)
    }

    private func createVaultPlugin(id: String, mcpServers: [String: [String: Any]]) throws -> PluginDefinition {
        let dir = PathConstants.vaultPluginsDirectory.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["name": id], options: [.prettyPrinted])
            .write(to: dir.appendingPathComponent("plugin.json"))
        try JSONSerialization.data(withJSONObject: ["mcpServers": mcpServers], options: [.prettyPrinted])
            .write(to: dir.appendingPathComponent("mcp_config.json"))
        return PluginDefinition(
            id: id,
            name: PluginDefinition.formatName(id),
            description: "Test plugin \(id)",
            path: dir.path,
            hasMCP: true,
            hasSkills: false
        )
    }

    // MARK: - 1. Zero-I/O localSkills(for:) & Async Population

    func testLocalSkillsNeverReadsDiskSynchronouslyAndPopulatesAsync() async throws {
        let projDir = projectsRoot.appendingPathComponent("ZeroIOApp", isDirectory: true)
        let skillDir = projDir.appendingPathComponent(".agents/skills/repo-skill", isDirectory: true)
        try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)
        try "---\nname: Repo Skill\ndescription: Local skill\n---\nBody".write(
            to: skillDir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )

        let project = ProjectProfile(id: "zero-io", name: "ZeroIOApp", path: projDir.path)
        let state = AppState(autoload: false)
        state.projects = [project]

        // Cold cache must return [] immediately without reading disk
        XCTAssertTrue(state.localSkills(for: project).isEmpty)
        XCTAssertNil(state.projectLocalSkills[project.id])

        // Async refresh populates the cache off MainActor
        await state.refreshProjectLocalSkills(for: project)
        XCTAssertEqual(state.localSkills(for: project).map(\.id), ["repo-skill"])

        // Deleting the directory afterwards proves reads come strictly from memory
        try fm.removeItem(at: projDir)
        XCTAssertEqual(state.localSkills(for: project).map(\.id), ["repo-skill"])
        state.cancelPendingTasks()
    }

    // MARK: - 2. Cached bundledMCPIndex Avoids MainActor Disk Reads

    func testBundledMCPIndexCachesInMemoryWithZeroDiskReadsOnToggles() async throws {
        let projDir = projectsRoot.appendingPathComponent("CacheApp", isDirectory: true)
        try fm.createDirectory(at: projDir, withIntermediateDirectories: true)

        let mobbinPlugin = try createVaultPlugin(
            id: "mobbin",
            mcpServers: ["mobbin": ["serverUrl": "https://api.mobbin.com/mcp"]]
        )
        let mobbinServer = MCPServerDefinition(
            id: "mobbin",
            config: ["serverUrl": .string("https://api.mobbin.com/mcp")]
        )

        let state = AppState(autoload: false)
        state.servers = [mobbinServer]
        state.plugins = [mobbinPlugin]
        state.projects = [
            ProjectProfile(id: "cache-app", name: "CacheApp", path: projDir.path, enabledMCPServerIds: ["mobbin"])
        ]

        // Populate cache off MainActor via rebuildBundledMCPIndex
        await state.rebuildBundledMCPIndex()
        let scanCountAfterWarm = state.bundledMCPDiskScanCount

        // Delete the plugin's mcp_config.json on disk to PROVE toggles use only the in-memory cache!
        try fm.removeItem(at: URL(fileURLWithPath: mobbinPlugin.path).appendingPathComponent("mcp_config.json"))

        // Enabling plugin must still detect and remove conflicting standalone MCP purely from memory
        state.toggleProjectPlugin(projectId: "cache-app", pluginId: "mobbin")
        XCTAssertTrue(state.projects[0].enabledPluginIds.contains("mobbin"))
        XCTAssertFalse(state.projects[0].enabledMCPServerIds.contains("mobbin"))

        // Attempting to re-enable standalone MCP must still be blocked purely from memory
        state.toggleProjectServer(projectId: "cache-app", serverId: "mobbin")
        XCTAssertFalse(state.projects[0].enabledMCPServerIds.contains("mobbin"))
        XCTAssertEqual(state.bundledMCPDiskScanCount, scanCountAfterWarm, "Toggles must perform 0 disk scans when bundledMCPIndex cache is warm")

        // Global toggle check too
        state.globalPluginIds = ["mobbin"]
        state.toggleGlobalServer(id: "mobbin")
        XCTAssertFalse(state.globalServerIds.contains("mobbin"))
        XCTAssertEqual(state.bundledMCPDiskScanCount, scanCountAfterWarm)

        state.cancelPendingTasks()
    }

    // MARK: - 3. syncAll() Cancels Pending Debounce Tasks

    func testSyncAllCancelsPendingGlobalAndProjectDebounceTasks() async throws {
        let projDir = projectsRoot.appendingPathComponent("DebounceApp", isDirectory: true)
        try fm.createDirectory(at: projDir, withIntermediateDirectories: true)

        let state = AppState(autoload: false)
        state.servers = [MCPServerDefinition(id: "srv-a", config: ["command": .string("/bin/sh")])]
        state.projects = [ProjectProfile(id: "deb-proj", name: "DebounceApp", path: projDir.path)]

        // Trigger long-debounced global and project sync tasks
        state.triggerSync(debounceNanoseconds: 5_000_000_000)
        state.triggerProjectSync(project: state.projects[0], debounceNanoseconds: 5_000_000_000)

        let pendingGlobal = try XCTUnwrap(state.syncDebounceTask)
        let pendingProject = try XCTUnwrap(state.projectSyncDebounceTasks["deb-proj"])
        XCTAssertFalse(pendingGlobal.isCancelled)
        XCTAssertFalse(pendingProject.isCancelled)

        // Calling syncAll() must immediately cancel and clear all debounced tasks
        state.syncAll()
        XCTAssertTrue(pendingGlobal.isCancelled, "syncAll() must cancel pending global syncDebounceTask")
        XCTAssertTrue(pendingProject.isCancelled, "syncAll() must cancel pending projectSyncDebounceTasks")
        XCTAssertNil(state.syncDebounceTask)
        XCTAssertTrue(state.projectSyncDebounceTasks.isEmpty)

        await state.syncAllTask?.value
        state.cancelPendingTasks()
    }

    // MARK: - 4. Plugin-MCP Deduplication in Recommendations, Demote & CopySetup

    func testPluginMCPDeduplicationAcrossRecommendationsDemoteAndCopySetup() async throws {
        let projADir = projectsRoot.appendingPathComponent("DedupA", isDirectory: true)
        let projBDir = projectsRoot.appendingPathComponent("DedupB", isDirectory: true)
        try fm.createDirectory(at: projADir, withIntermediateDirectories: true)
        try fm.createDirectory(at: projBDir, withIntermediateDirectories: true)

        let figmaPlugin = try createVaultPlugin(
            id: "figma",
            mcpServers: ["figma": ["serverUrl": "https://mcp.figma.com/mcp"]]
        )
        let figmaServer = MCPServerDefinition(
            id: "figma",
            config: ["serverUrl": .string("https://mcp.figma.com/mcp")]
        )
        let figmaAlias = MCPServerDefinition(
            id: "figma-alias",
            config: ["serverUrl": .string("https://mcp.figma.com/mcp/")]
        )
        let xcodeServer = MCPServerDefinition(
            id: "xcode",
            config: ["command": .string("/usr/bin/xcrun")]
        )

        let state = AppState(autoload: false)
        state.servers = [figmaServer, figmaAlias, xcodeServer]
        state.plugins = [figmaPlugin]
        await state.rebuildBundledMCPIndex()

        state.projects = [
            ProjectProfile(id: "proj-a", name: "DedupA", path: projADir.path, enabledMCPServerIds: ["figma-alias"]),
            ProjectProfile(id: "proj-b", name: "DedupB", path: projBDir.path, enabledMCPServerIds: ["figma"], enabledPluginIds: [])
        ]

        // 1. enableRecommendations: enabling both figma plugin + figma MCP + xcode MCP must keep plugin + xcode and strip/skip figma & figma-alias
        let recs = [
            ResourceRecommendation(id: "figma", name: "Figma", kind: .mcp, reason: "Design", priority: .medium),
            ResourceRecommendation(id: "figma", name: "Figma Plugin", kind: .plugin, reason: "Design", priority: .high),
            ResourceRecommendation(id: "xcode", name: "Xcode", kind: .mcp, reason: "Swift", priority: .high)
        ]
        state.enableRecommendations(recs, for: "proj-a")
        XCTAssertEqual(state.projects[0].enabledPluginIds, ["figma"])
        XCTAssertEqual(state.projects[0].enabledMCPServerIds, ["xcode"], "enableRecommendations must deduplicate conflicting standalone MCPs by ID and URL")

        // 2. demoteGlobalResourceToProjects (plugin): demoting global figma plugin onto proj-b removes proj-b's standalone figma MCP
        state.globalPluginIds = ["figma"]
        state.demoteGlobalResourceToProjects(kind: .plugin, id: "figma", projectIds: ["proj-b"])
        XCTAssertFalse(state.globalPluginIds.contains("figma"))
        XCTAssertTrue(state.projects[1].enabledPluginIds.contains("figma"))
        XCTAssertFalse(state.projects[1].enabledMCPServerIds.contains("figma"), "Demoting plugin must remove conflicting standalone MCP from target project")

        // 3. demoteGlobalResourceToProjects (mcp): demoting global figma-alias MCP onto proj-b (which already has figma plugin) skips inserting duplicate
        state.globalServerIds = ["figma-alias"]
        state.demoteGlobalResourceToProjects(kind: .mcp, id: "figma-alias", projectIds: ["proj-b"])
        XCTAssertFalse(state.globalServerIds.contains("figma-alias"))
        XCTAssertFalse(state.projects[1].enabledMCPServerIds.contains("figma-alias"), "Demoting MCP covered by an enabled project plugin must not add duplicate")

        // 4. copySetup: target has standalone figma MCP; copying proj-a (which has figma plugin + xcode) removes duplicate figma MCP on target
        state.projects[1].enabledPluginIds = []
        state.projects[1].enabledMCPServerIds = ["figma"]
        state.copySetup(from: "proj-a", to: "proj-b", mode: .merge)
        XCTAssertEqual(state.projects[1].enabledPluginIds, ["figma"])
        XCTAssertEqual(state.projects[1].enabledMCPServerIds, ["xcode"], "copySetup must deduplicate conflicting standalone MCPs")

        state.cancelPendingTasks()
    }

    // MARK: - 5. Stack Presets (Apply + Save/Delete Custom Presets)

    func testApplyStackPresetAndCustomPresetCRUD() async throws {
        let projDir = projectsRoot.appendingPathComponent("SwiftMacApp", isDirectory: true)
        try fm.createDirectory(at: projDir, withIntermediateDirectories: true)

        let state = AppState(autoload: false)
        state.servers = [
            MCPServerDefinition(id: "xcode", name: "Xcode", category: "Tools", config: ["command": .string("/usr/bin/xcrun")]),
            MCPServerDefinition(id: "supabase", name: "Supabase", category: "Database", config: ["command": .string("npx")])
        ]
        state.skills = [
            SkillDefinition(id: "swiftui-pro", name: "SwiftUI Pro", description: "SwiftUI macOS HIG", path: "/tmp/swiftui-pro")
        ]
        state.plugins = [
            PluginDefinition(id: "build-macos-apps", name: "Build macOS Apps", description: "Swift macOS plugin", path: "/tmp/build-macos")
        ]
        state.projects = [
            ProjectProfile(id: "mac-app", name: "SwiftMacApp", path: projDir.path, enabledMCPServerIds: ["supabase"])
        ]

        let swiftPreset = try XCTUnwrap(state.stackPresets.first { $0.id == "swift-macos" })
        state.applyStackPreset(swiftPreset, to: state.projects[0])
        XCTAssertEqual(state.projects[0].enabledMCPServerIds, ["supabase", "xcode"])
        XCTAssertEqual(state.projects[0].enabledSkillIds, ["swiftui-pro"])
        XCTAssertEqual(state.projects[0].enabledPluginIds, ["build-macos-apps"])

        let minimalPreset = try XCTUnwrap(state.stackPresets.first { $0.id == "minimal-clean" })
        state.applyStackPreset(minimalPreset, to: state.projects[0])
        XCTAssertTrue(state.projects[0].enabledMCPServerIds.isEmpty)
        XCTAssertTrue(state.projects[0].enabledSkillIds.isEmpty)
        XCTAssertTrue(state.projects[0].enabledPluginIds.isEmpty)

        // Custom preset save, reload, and delete
        let created = try await state.saveCustomStackPreset(
            name: "My Team Stack",
            description: "Custom team defaults",
            mcpIds: ["supabase"],
            skillIds: ["swiftui-pro"],
            pluginIds: []
        )
        XCTAssertEqual(created.id, "my-team-stack")
        XCTAssertTrue(state.stackPresets.contains { $0.id == "my-team-stack" })

        state.applyStackPreset(created, to: state.projects[0])
        XCTAssertEqual(state.projects[0].enabledMCPServerIds, ["supabase"])
        XCTAssertEqual(state.projects[0].enabledSkillIds, ["swiftui-pro"])

        try await state.deleteCustomStackPreset(id: "my-team-stack")
        XCTAssertFalse(state.stackPresets.contains { $0.id == "my-team-stack" })

        state.cancelPendingTasks()
    }

    // MARK: - 6. MenuBarStatusState Transitions & MenuBarIconProvider Caching

    func testMenuBarStatusStateTransitionsAndIconCaching() throws {
        let state = AppState(autoload: false)
        XCTAssertEqual(state.menuBarStatusState, .healthy)
        XCTAssertTrue(state.menuBarTooltip.contains("Healthy"))

        // Running agent -> .running
        let runningPulse = AgentSessionPulse(
            id: "claude:run-1",
            harness: .claudeCode,
            projectName: "Demo",
            projectPath: "/tmp/demo",
            status: .running,
            lastActivity: Date(),
            lastActionSummary: "Running tests"
        )
        state.activePulses = [runningPulse]
        XCTAssertEqual(state.menuBarStatusState, .running)
        XCTAssertTrue(state.menuBarTooltip.contains("running"))

        // Waiting for approval -> .attention
        let approvalPulse = AgentSessionPulse(
            id: "antigravity:wait-1",
            harness: .antigravity,
            projectName: "Demo",
            projectPath: "/tmp/demo",
            status: .waitingForApproval,
            lastActivity: Date(),
            lastActionSummary: "Waiting for ask_question"
        )
        state.activePulses = [approvalPulse, runningPulse]
        XCTAssertEqual(state.menuBarStatusState, .attention)
        XCTAssertTrue(state.hasActiveAgentAttention)
        XCTAssertTrue(state.menuBarTooltip.contains("waiting for approval"))

        // Clear pulses, test P0 critical guardrail -> .attention
        state.activePulses = []
        state.guardrailIssues = [
            GuardrailIssue(id: "g1", severity: .critical, category: .secretPermissions, title: "0644 secret", detail: "Too broad", affectedPath: "/tmp/x")
        ]
        XCTAssertEqual(state.menuBarStatusState, .attention)

        // Clear guardrails, test drift -> .attention
        state.guardrailIssues = []
        state.driftIssues = [
            DriftIssue(id: "d1", scope: "global", target: "claude", detail: "Missing", severity: .warning)
        ]
        XCTAssertEqual(state.menuBarStatusState, .attention)

        // Clear drift, test bloated context -> .attention
        state.driftIssues = []
        state.globalServerIds = ["huge"]
        state.contextUsage = ContextUsageSnapshot(
            mcpFootprints: ["huge": ResourceFootprint(antigravityStartupTokens: 5_000, claudeStartupTokens: 30_000, onDemandTokens: 30_000, toolCount: 105)]
        )
        XCTAssertEqual(state.menuBarStatusState, .attention)

        // Syncing takes precedence -> .syncing
        state.isSyncing = true
        XCTAssertEqual(state.menuBarStatusState, .syncing)
        XCTAssertTrue(state.menuBarTooltip.contains("Synchronizing"))

        // Verify MenuBarIconProvider returns clean template for .healthy and cached colored images for non-healthy states
        let healthyIcon = try XCTUnwrap(MenuBarIconProvider.icon(for: .healthy))
        XCTAssertTrue(healthyIcon.isTemplate)
        XCTAssertTrue(healthyIcon === MenuBarIconProvider.icon)

        for status in [MenuBarStatusState.running, .attention, .syncing] {
            let first = try XCTUnwrap(MenuBarIconProvider.icon(for: status))
            let second = try XCTUnwrap(MenuBarIconProvider.icon(for: status))
            XCTAssertFalse(first.isTemplate, "\(status) icon must render colored status badge")
            XCTAssertTrue(first === second, "\(status) icon must be cached with zero per-frame allocations")
            XCTAssertEqual(first.size.width, 18, accuracy: 0.1)
            XCTAssertEqual(first.size.height, 18, accuracy: 0.1)
        }

        state.cancelPendingTasks()
    }

    // MARK: - 7. PreferredTerminal Persistence & Resolution

    func testPreferredTerminalPersistenceAndResolution() throws {
        let (suite, suiteName) = makeIsolatedDefaults()
        defer { suite.removePersistentDomain(forName: suiteName) }

        let state = AppState(autoload: false, userDefaults: suite)
        XCTAssertEqual(state.preferredTerminal, .auto)

        state.preferredTerminal = .ghostty
        XCTAssertEqual(suite.string(forKey: AppState.preferredTerminalUserDefaultsKey), "ghostty")

        // Reload in a new AppState using the same UserDefaults suite
        let reloaded = AppState(autoload: false, userDefaults: suite)
        XCTAssertEqual(reloaded.preferredTerminal, .ghostty)

        // Resolution picks preferred bundle when installed, otherwise falls back to Terminal.app
        let fakeGhostty = URL(fileURLWithPath: "/Applications/Ghostty.app")
        let fakeITerm = URL(fileURLWithPath: "/Applications/iTerm.app")
        let fakeTerminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")

        let resolvedAuto = PreferredTerminal.auto.resolveApplicationURL { bundleId in
            if bundleId == "com.googlecode.iterm2" { return fakeITerm }
            if bundleId == "com.apple.Terminal" { return fakeTerminal }
            return nil
        }
        XCTAssertEqual(resolvedAuto, fakeITerm)

        let resolvedGhostty = PreferredTerminal.ghostty.resolveApplicationURL { bundleId in
            bundleId == "com.mitchellh.ghostty" ? fakeGhostty : fakeTerminal
        }
        XCTAssertEqual(resolvedGhostty, fakeGhostty)

        let fallbackGhostty = PreferredTerminal.ghostty.resolveApplicationURL { bundleId in
            bundleId == "com.apple.Terminal" ? fakeTerminal : nil
        }
        XCTAssertEqual(fallbackGhostty, fakeTerminal)

        // openProjectInTerminal delegates safely under XCTest
        let projDir = projectsRoot.appendingPathComponent("TermProj", isDirectory: true)
        try fm.createDirectory(at: projDir, withIntermediateDirectories: true)
        let project = ProjectProfile(id: "term-proj", name: "TermProj", path: projDir.path)
        reloaded.openProjectInTerminal(project)
        XCTAssertEqual(reloaded.statusMessage, "Terminal ready for: TermProj")

        state.cancelPendingTasks()
        reloaded.cancelPendingTasks()
    }

    // MARK: - 8. Menu Bar First WindowRouter Lifecycle & SingleInstanceGuard

    func testWindowRouterMenuBarFirstLifecycleAndHooks() {
        let (suite, suiteName) = makeIsolatedDefaults()
        defer { suite.removePersistentDomain(forName: suiteName) }

        let router = WindowRouter(userDefaults: suite, observeWindowLifecycle: false)
        var recordedPolicies: [NSApplication.ActivationPolicy] = []
        router.activationPolicyHandler = { recordedPolicies.append($0) }

        // Default Menu Bar First -> .accessory on initial launch
        XCTAssertFalse(router.showDockIconWhenClosed)
        router.applyInitialActivationPolicy()
        XCTAssertEqual(recordedPolicies.last, .accessory)

        // Opening Control Center elevates to .regular
        var openedWindow = false
        router.openControlCenter = { openedWindow = true }
        router.triggerOpen()
        XCTAssertTrue(openedWindow)
        XCTAssertEqual(recordedPolicies.last, .regular)

        // Closing Control Center drops back to .accessory when showDockIconWhenClosed == false
        let ccWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        ccWindow.identifier = NSUserInterfaceItemIdentifier("control-center")
        router.handleWindowWillClose(ccWindow)
        XCTAssertEqual(recordedPolicies.last, .accessory)

        // Enabling showDockIconWhenClosed elevates to .regular and stays .regular after close
        router.showDockIconWhenClosed = true
        XCTAssertEqual(recordedPolicies.last, .regular)
        let countBeforeClose = recordedPolicies.count
        router.handleWindowWillClose(ccWindow)
        XCTAssertEqual(recordedPolicies.count, countBeforeClose, "Closing Control Center must NOT drop to .accessory when showDockIconWhenClosed == true")

        // Reload persistence check
        let reloadedRouter = WindowRouter(userDefaults: suite, observeWindowLifecycle: false)
        XCTAssertTrue(reloadedRouter.showDockIconWhenClosed)

        // Quick-Switcher, Search Focus, Omni-Import, Inspector hooks
        var toggledQuickSwitcher = false
        router.onToggleQuickSwitcher = { toggledQuickSwitcher = true }
        router.toggleQuickSwitcher()
        XCTAssertTrue(toggledQuickSwitcher)

        let tokenBefore = router.focusSearchToken
        router.requestSearchFocus()
        XCTAssertNotEqual(router.focusSearchToken, tokenBefore)

        let inspectorBefore = router.toggleInspectorToken
        router.requestToggleInspector()
        XCTAssertNotEqual(router.toggleInspectorToken, inspectorBefore)

        router.requestOmniImport(openControlCenterIfNeeded: false)
        XCTAssertTrue(router.isOmniImportPresented)

        // SingleInstanceGuard PID logic
        XCTAssertFalse(SingleInstanceGuard.shouldTerminateDuplicate(matchingPIDs: [100], currentPID: 100))
        XCTAssertTrue(SingleInstanceGuard.shouldTerminateDuplicate(matchingPIDs: [99, 100], currentPID: 100))
        XCTAssertNil(SingleInstanceGuard.existingRunningInstance(bundleIdentifier: "com.nikolastanojevic.agymg"))
    }

    // MARK: - 9. applyAuthorizedDirectory Preserves Existing Selections, Vault Warning & Omni-Import

    func testApplyAuthorizedDirectoryMergesSelectionsAndSurfacesVaultWarning() async throws {
        let projDir = projectsRoot.appendingPathComponent("PreservedApp", isDirectory: true)
        try fm.createDirectory(at: projDir.appendingPathComponent(".git"), withIntermediateDirectories: true)

        let vault = VaultService()
        await vault.initializeVaultIfNeeded()
        let saved = ProjectProfile(
            id: "preserved-app",
            name: "PreservedApp",
            path: projDir.path,
            enabledMCPServerIds: ["supabase"],
            enabledSkillIds: ["ask"],
            enabledPluginIds: ["figma"],
            dismissedRecommendationKeys: ["mcp:linear"]
        )
        await vault.saveProjects([saved])

        let state = AppState(autoload: false)
        await state.applyAuthorizedDirectory(url: projectsRoot)

        let merged = try XCTUnwrap(state.projects.first {
            URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path == projDir.resolvingSymlinksInPath().path
        })
        XCTAssertTrue(merged.enabledMCPServerIds.contains("supabase"))
        XCTAssertTrue(merged.enabledSkillIds.contains("ask"))
        XCTAssertTrue(merged.enabledPluginIds.contains("figma"))
        XCTAssertTrue(merged.dismissedRecommendationKeys.contains("mcp:linear"))

        // Corrupt master_mcp.json -> loadData surfaces vaultLoadWarning instead of hiding it
        try "{ broken json !!!".write(to: PathConstants.vaultMCPFile, atomically: true, encoding: .utf8)
        await state.loadData()
        XCTAssertNotNil(state.vaultLoadWarning)
        XCTAssertEqual(state.menuBarStatusState, .attention)

        await state.dismissVaultLoadWarning()
        XCTAssertNil(state.vaultLoadWarning)

        state.cancelPendingTasks()
    }

    func testOmniImportMCPAndGuardrailsFixAndPulseRefresh() async throws {
        let projDir = projectsRoot.appendingPathComponent("OmniApp", isDirectory: true)
        try fm.createDirectory(at: projDir, withIntermediateDirectories: true)

        let state = AppState(autoload: false)
        await state.vaultService.initializeVaultIfNeeded()
        state.projects = [ProjectProfile(id: "omni-app", name: "OmniApp", path: projDir.path)]

        // Omni-Import JSON MCP targeting project
        let candidate = try SkillImportService.parseOmniImport("""
        {
          "mcpServers": {
            "linear": { "url": "https://mcp.linear.app/mcp" }
          }
        }
        """)
        let importResult = try await state.importOmniCandidate(candidate, targetProject: state.projects[0])
        XCTAssertEqual(importResult.importedServerIds, ["linear"])
        XCTAssertTrue(state.servers.contains { $0.id == "linear" })
        XCTAssertTrue(state.projects[0].enabledMCPServerIds.contains("linear"))

        // Guardrail detection & safe 1-click fix via AppState
        let leakyBackup = PathConstants.globalConfigDirectory.appendingPathComponent("mcp_config.json.bak")
        try fm.createDirectory(at: leakyBackup.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #"{"mcpServers":{}}"#.write(to: leakyBackup, atomically: true, encoding: .utf8)
        _ = Darwin.chmod(leakyBackup.path, 0o644)

        await state.refreshGuardrails()
        XCTAssertTrue(state.guardrailIssues.contains { $0.category == .secretPermissions })
        let fixResults = await state.applyAllSafeGuardrailFixes()
        XCTAssertFalse(fixResults.isEmpty)
        XCTAssertTrue(fixResults.allSatisfy(\.succeeded))
        XCTAssertFalse(state.guardrailIssues.contains { $0.category == .secretPermissions })

        // Adaptive pulse cadence: 30s idle -> 5s when UI active
        XCTAssertEqual(state.nextPulseRefreshIntervalNanoseconds(), 30_000_000_000)
        state.setPulseUIActive(true)
        XCTAssertEqual(state.nextPulseRefreshIntervalNanoseconds(), 5_000_000_000)
        state.setPulseUIActive(false)
        XCTAssertEqual(state.nextPulseRefreshIntervalNanoseconds(), 30_000_000_000)

        state.cancelPendingTasks()
    }

    func testWave2QuickSwitcherAndOmniImportSeamWiring() async throws {
        let state = AppState(autoload: false)
        await state.vaultService.initializeVaultIfNeeded()

        let previousToggleHandler = WindowRouter.shared.onToggleQuickSwitcher
        let previousOmniPresented = WindowRouter.shared.isOmniImportPresented
        defer {
            QuickSwitcherController.shared.hide()
            WindowRouter.shared.onToggleQuickSwitcher = previousToggleHandler
            WindowRouter.shared.isOmniImportPresented = previousOmniPresented
            state.cancelPendingTasks()
        }

        // 1. QuickSwitcher toggle seam bound via WindowRouter
        QuickSwitcherController.shared.hide()
        WindowRouter.shared.onToggleQuickSwitcher = { [weak state] in
            guard let state else { return }
            QuickSwitcherController.shared.toggle(state: state)
        }
        XCTAssertFalse(QuickSwitcherController.shared.isVisible)
        WindowRouter.shared.toggleQuickSwitcher()
        XCTAssertTrue(QuickSwitcherController.shared.isVisible)
        WindowRouter.shared.toggleQuickSwitcher()
        XCTAssertFalse(QuickSwitcherController.shared.isVisible)

        // 2. OmniImport presentation seam via WindowRouter + ControlCenterView
        WindowRouter.shared.isOmniImportPresented = false
        WindowRouter.shared.requestOmniImport(openControlCenterIfNeeded: false)
        XCTAssertTrue(WindowRouter.shared.isOmniImportPresented)
        let controlCenter = ControlCenterView(state: state)
        let omniSheet = OmniImportSheet(state: state)
        XCTAssertNotNil(controlCenter.body)
        XCTAssertNotNil(omniSheet.body)

        // 3. Vault-only import via importOmniCandidate saves to catalog without enabling globally
        let candidate = try SkillImportService.parseOmniImport("""
        {
          "mcpServers": {
            "vault-only-mcp": { "url": "https://mcp.example.com/mcp" }
          }
        }
        """)
        let result = try await state.importOmniCandidate(
            candidate,
            targetProject: nil,
            enableGlobally: false
        )
        XCTAssertEqual(result.importedServerIds, ["vault-only-mcp"])
        XCTAssertTrue(state.servers.contains { $0.id == "vault-only-mcp" })
        XCTAssertFalse(state.globalServerIds.contains("vault-only-mcp"))
    }
}
