import XCTest
import AppKit
import Darwin
@testable import AntigravityManager

private final class HeadlessMockWindow: NSWindow {
    var mockVisible: Bool = false
    var mockMiniaturized: Bool = false

    override var isVisible: Bool { mockVisible }
    override var isMiniaturized: Bool { mockMiniaturized }

    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func orderFrontRegardless() {}
    override func deminiaturize(_ sender: Any?) { mockMiniaturized = false }
    override func orderOut(_ sender: Any?) { mockVisible = false }
}

@MainActor
final class HeadlessQAServicesRegressionTests: XCTestCase {
    private let fm = FileManager.default
    private var sandbox: URL!
    private var geminiDir: URL!
    private var projectsRoot: URL!

    override func setUp() async throws {
        try await super.setUp()
        let root = fm.temporaryDirectory.appendingPathComponent("HeadlessQAServices_\(UUID().uuidString)", isDirectory: true)
        geminiDir = root.appendingPathComponent(".gemini", isDirectory: true)
        projectsRoot = root.appendingPathComponent("Developer", isDirectory: true)
        try fm.createDirectory(at: geminiDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: projectsRoot, withIntermediateDirectories: true)
        sandbox = root

        PathConstants.customGeminiDirectory = geminiDir
        PathConstants.customProjectsDirectory = projectsRoot
        ProjectFolderAccessManager.shared.resetAuthorization()
        UserDefaults.standard.removeObject(forKey: ProjectFolderAccessManager.userDefaultsKey)
        WindowRouter.openControlCenter = nil
    }

    override func tearDown() async throws {
        WindowRouter.openControlCenter = nil
        ProjectFolderAccessManager.shared.resetAuthorization()
        UserDefaults.standard.removeObject(forKey: ProjectFolderAccessManager.userDefaultsKey)
        PathConstants.customGeminiDirectory = nil
        PathConstants.customProjectsDirectory = nil
        if let sandbox {
            try? fm.removeItem(at: sandbox)
        }
        try await super.tearDown()
    }

    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "com.agymg.tests.qa-services.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: suiteName)!
        suite.removePersistentDomain(forName: suiteName)
        return (suite, suiteName)
    }

    // MARK: - #2 (P0): Deletion / Sync Resurrection Race Prevention

    func testDeletionCancelsInFlightSyncAndPreventsResurrection() async throws {
        let projDir = projectsRoot.appendingPathComponent("RaceRepo", isDirectory: true)
        try fm.createDirectory(at: projDir.appendingPathComponent(".git"), withIntermediateDirectories: true)

        let state = AppState(autoload: false)
        await state.vaultService.initializeVaultIfNeeded()

        let serverA = MCPServerDefinition(id: "ephemeral-mcp", name: "Ephemeral", config: ["command": .string("node")])
        let serverB = MCPServerDefinition(id: "keeper-mcp", name: "Keeper", config: ["command": .string("node")])
        let proj = ProjectProfile(id: "race-repo", name: "RaceRepo", path: projDir.path, enabledMCPServerIds: ["ephemeral-mcp", "keeper-mcp"])

        state.servers = [serverA, serverB]
        state.globalServerIds = ["ephemeral-mcp", "keeper-mcp"]
        state.projects = [proj]
        await state.vaultService.saveServers(state.servers)
        await state.vaultService.saveProjects(state.projects)

        // Start full sync AND debounced sync, then immediately delete ephemeral-mcp
        state.syncAll()
        let beforeGen = state.deletionGeneration
        await state.deleteServer(id: "ephemeral-mcp")
        // Give any cancelled sync task a moment to unwind
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertGreaterThan(state.deletionGeneration, beforeGen)
        XCTAssertFalse(state.servers.contains { $0.id == "ephemeral-mcp" })
        XCTAssertFalse(state.globalServerIds.contains("ephemeral-mcp"))
        XCTAssertFalse(state.projects[0].enabledMCPServerIds.contains("ephemeral-mcp"))

        let persistedGlobal = await state.vaultService.loadGlobalSelection()
        XCTAssertFalse(persistedGlobal.enabledMCPServerIds.contains("ephemeral-mcp"), "In-flight syncAll must not resurrect deleted server in global_selection.json")
        XCTAssertTrue(persistedGlobal.enabledMCPServerIds.contains("keeper-mcp"))

        let persistedProjects = AppState.loadPersistedProjectsOnly()
        XCTAssertFalse(persistedProjects.first?.enabledMCPServerIds.contains("ephemeral-mcp") ?? true, "In-flight syncAll must not resurrect deleted server in projects.json")

        // Also verify removeProject cancels pending project sync and stays removed
        state.toggleProjectServer(projectId: "race-repo", serverId: "keeper-mcp")
        XCTAssertNotNil(state.projectSyncDebounceTasks["race-repo"])
        await state.removeProject(id: "race-repo")
        XCTAssertNil(state.projectSyncDebounceTasks["race-repo"])
        XCTAssertTrue(state.projects.isEmpty)
        XCTAssertTrue(AppState.loadPersistedProjectsOnly().isEmpty)

        state.cancelPendingTasks()
    }

    // MARK: - #3 (P1): refreshProjects & applyAuthorizedDirectory Preserve IDs, Unmounted Projects, and Concurrent Toggles

    func testRefreshProjectsAndApplyAuthorizedDirectoryPreserveIDsAndMissingProjects() async throws {
        let liveDir = projectsRoot.appendingPathComponent("AlphaApp", isDirectory: true)
        try fm.createDirectory(at: liveDir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let unmountedPath = sandbox.appendingPathComponent("ExternalDrive/OfflineRepo").path

        let state = AppState(autoload: false)
        await state.vaultService.initializeVaultIfNeeded()

        let customIdLive = ProjectProfile(
            id: "alpha-custom-id",
            name: "AlphaApp",
            path: liveDir.path,
            enabledMCPServerIds: ["db-mcp"]
        )
        let unmounted = ProjectProfile(
            id: "offline-repo",
            name: "OfflineRepo",
            path: unmountedPath,
            enabledMCPServerIds: ["cloud-mcp"],
            isMissingOnDisk: true
        )
        await state.vaultService.saveProjects([customIdLive, unmounted])
        ProjectFolderAccessManager.shared.saveAuthorization(url: projectsRoot)
        state.isProjectsFolderAuthorized = true

        // 1. applyAuthorizedDirectory must preserve unmounted project with isMissingOnDisk = true and live project's custom ID
        await state.applyAuthorizedDirectory(url: projectsRoot)

        let liveAfterAuth = try XCTUnwrap(state.projects.first { $0.id == "alpha-custom-id" })
        XCTAssertFalse(liveAfterAuth.isMissingOnDisk)
        XCTAssertTrue(liveAfterAuth.enabledMCPServerIds.contains("db-mcp"))

        let missingAfterAuth = try XCTUnwrap(state.projects.first { $0.id == "offline-repo" })
        XCTAssertTrue(missingAfterAuth.isMissingOnDisk, "Unmounted project must be preserved with isMissingOnDisk = true")
        XCTAssertTrue(missingAfterAuth.enabledMCPServerIds.contains("cloud-mcp"))

        // 2. refreshProjects must preserve custom ID and unmounted project (not overwrite ID or drop missing project)
        await state.refreshProjects()
        XCTAssertNotNil(state.projects.first { $0.id == "alpha-custom-id" }, "refreshProjects must preserve existing ProjectProfile.id")
        let missingAfterRefresh = try XCTUnwrap(state.projects.first { $0.id == "offline-repo" })
        XCTAssertTrue(missingAfterRefresh.isMissingOnDisk)
        XCTAssertTrue(missingAfterRefresh.enabledMCPServerIds.contains("cloud-mcp"))

        state.cancelPendingTasks()
    }

    // MARK: - #4 (P1): Manually Registered Projects Persist Across Relaunch Without Root Folder Auth

    func testManuallyRegisteredProjectPersistsAcrossRelaunchWhenRootUnauthorized() async throws {
        let manualDir = sandbox.appendingPathComponent("Standalone/ManualRepo", isDirectory: true)
        try fm.createDirectory(at: manualDir.appendingPathComponent(".git"), withIntermediateDirectories: true)

        // Create an unrelated folder inside default projectsRoot that should NOT be scanned when unauthorized
        let unscannedDir = projectsRoot.appendingPathComponent("UnscannedRootRepo", isDirectory: true)
        try fm.createDirectory(at: unscannedDir.appendingPathComponent(".git"), withIntermediateDirectories: true)

        ProjectFolderAccessManager.shared.resetAuthorization()
        XCTAssertFalse(ProjectFolderAccessManager.shared.isAuthorized)

        let state1 = AppState(autoload: false)
        await state1.vaultService.initializeVaultIfNeeded()
        await state1.registerProjectFolder(at: manualDir)
        XCTAssertEqual(state1.projects.count, 1)
        state1.cancelPendingTasks()

        // Simulate app relaunch with root projects folder still unauthorized
        XCTAssertFalse(ProjectFolderAccessManager.shared.isAuthorized)
        let relaunched = AppState(autoload: false)
        XCTAssertFalse(relaunched.isProjectsFolderAuthorized)
        await relaunched.loadData()

        XCTAssertEqual(relaunched.projects.count, 1, "Manually registered projects from projects.json must survive relaunch")
        XCTAssertEqual(
            relaunched.projects.first.map { URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path },
            manualDir.resolvingSymlinksInPath().path
        )
        XCTAssertFalse(
            relaunched.projects.contains { $0.name == "UnscannedRootRepo" },
            "Unauthorized root directory must NOT be scanned on relaunch"
        )
        relaunched.cancelPendingTasks()
    }

    // MARK: - #5 (P1): Tool Ceiling Guardrail Runs Disk Fallback Before First Usage Scan & Refreshes After Usage Scan

    func testToolCeilingGuardrailWorksBeforeInitialContextUsageScan() async throws {
        let serverDir = PathConstants.engineMCPDirectory.appendingPathComponent("mega-mcp", isDirectory: true)
        try fm.createDirectory(at: serverDir, withIntermediateDirectories: true)
        for i in 0..<102 {
            try "{}".write(to: serverDir.appendingPathComponent("tool_\(i).json"), atomically: true, encoding: .utf8)
        }

        let state = AppState(autoload: false)
        state.servers = [MCPServerDefinition(id: "mega-mcp", name: "Mega", config: ["command": .string("node")])]
        state.globalServerIds = ["mega-mcp"]
        XCTAssertEqual(state.contextUsage, .empty)

        await state.refreshGuardrails()
        let ceiling = state.guardrailIssues.first { $0.category == .toolCeiling }
        XCTAssertNotNil(ceiling, "Guardrails must fall back to disk schema count when contextUsage is still .empty")
        XCTAssertEqual(ceiling?.severity, .critical)

        // Verify refreshContextUsage also triggers guardrail refresh cleanly
        await state.refreshContextUsage()
        XCTAssertNotEqual(state.contextUsage.lastUpdated, .distantPast)
        state.cancelPendingTasks()
    }

    // MARK: - #6 (P1): resetProjectsFolderAuthorization Keeps Global Plugins, Clears selectedProjectId & Cancels Project Syncs

    func testResetProjectsFolderAuthorizationPreservesGlobalPluginsAndCancelsPendingSyncs() async throws {
        let projDir = projectsRoot.appendingPathComponent("ResetRepo", isDirectory: true)
        try fm.createDirectory(at: projDir, withIntermediateDirectories: true)

        let globalPluginDir = PathConstants.vaultPluginsDirectory.appendingPathComponent("cloudflare", isDirectory: true)
        try fm.createDirectory(at: globalPluginDir, withIntermediateDirectories: true)
        try #"{"mcpServers":{"cf":{"serverUrl":"https://cf.example.com/mcp"}}}"#
            .write(to: globalPluginDir.appendingPathComponent("mcp_config.json"), atomically: true, encoding: .utf8)

        let localPluginDir = projDir.appendingPathComponent(".agents/plugins/local-only", isDirectory: true)
        try fm.createDirectory(at: localPluginDir, withIntermediateDirectories: true)

        let state = AppState(autoload: false)
        let project = ProjectProfile(id: "reset-repo", name: "ResetRepo", path: projDir.path)
        let globalPlugin = PluginDefinition(id: "cloudflare", name: "Cloudflare", path: globalPluginDir.path, hasMCP: true)
        let localPlugin = PluginDefinition(id: "local-only", name: "Local Only", path: localPluginDir.path)

        state.projects = [project]
        state.selectedProjectId = project.id
        state.applyScannedPlugins(
            [globalPlugin, localPlugin],
            bundledEntries: AppState.computeBundledMCPEntries(for: [globalPlugin, localPlugin])
        )
        state.toggleProjectSkill(projectId: project.id, skillId: "ask")
        XCTAssertNotNil(state.projectSyncDebounceTasks[project.id])

        state.resetProjectsFolderAuthorization()

        XCTAssertFalse(state.isProjectsFolderAuthorized)
        XCTAssertTrue(state.projects.isEmpty)
        XCTAssertNil(state.selectedProjectId)
        XCTAssertTrue(state.projectSyncDebounceTasks.isEmpty)
        XCTAssertEqual(state.plugins.map(\.id), ["cloudflare"], "Global Vault/Marketplace plugins must survive project authorization reset")
        XCTAssertNotNil(state.cachedBundledMCPEntries["cloudflare"])
        state.cancelPendingTasks()
    }

    // MARK: - #7 & #21 (P1/P2): StackPreset Built-In ID Collision, Deduplication & Resilient Decodable

    func testStackPresetDisambiguatesBuiltInCollisionAndToleratesPartialAndMalformedEntries() async throws {
        let state = AppState(autoload: false)
        await state.vaultService.initializeVaultIfNeeded()

        // Saving custom preset with name colliding with built-in "swift-macos" ("Swift macOS" -> "swift-macos")
        let created = try await state.saveCustomStackPreset(
            name: "Swift macOS",
            description: "My override",
            mcpIds: ["github"],
            skillIds: ["ask"],
            pluginIds: []
        )
        XCTAssertNotEqual(created.id, "swift-macos", "Custom preset must never reuse built-in ID")
        XCTAssertEqual(created.id, "custom-swift-macos")

        let allIds = state.stackPresets.map(\.id)
        XCTAssertEqual(allIds.count, Set(allIds).count, "allPresets() must never emit duplicate IDs")
        XCTAssertTrue(allIds.contains("swift-macos"))
        XCTAssertTrue(allIds.contains("custom-swift-macos"))

        // Deleting the disambiguated custom preset must succeed
        try await state.deleteCustomStackPreset(id: created.id)
        XCTAssertFalse(state.stackPresets.contains { $0.id == created.id })

        // Resilient decoding: minimal JSON missing optional keyword/icon/summary fields + built-in ID collision + 1 malformed entry
        let presetsFile = PathConstants.vaultPresetsFile
        let mixedJSON = """
        [
          {
            "id": "minimal-custom",
            "name": "Minimal Custom",
            "mcpServerIds": ["supabase"]
          },
          {
            "id": "swift-macos",
            "name": "Hand Edited Collision"
          },
          {
            "broken": 12345
          }
        ]
        """
        try mixedJSON.write(to: presetsFile, atomically: true, encoding: .utf8)

        let service = StackPresetService()
        let loaded = service.loadCustomPresets(from: presetsFile)
        XCTAssertEqual(loaded.count, 2, "Malformed individual preset entries must be skipped without dropping valid entries")
        let minimal = try XCTUnwrap(loaded.first { $0.id == "minimal-custom" })
        XCTAssertEqual(minimal.summary, "")
        XCTAssertEqual(minimal.mcpServerIds, ["supabase"])
        XCTAssertTrue(minimal.mcpKeywords.isEmpty)
        XCTAssertTrue(loaded.contains { $0.id == "custom-swift-macos" }, "Hand-edited built-in ID collision must be disambiguated")

        let combined = service.allPresets(customFileURL: presetsFile)
        XCTAssertEqual(combined.map(\.id).count, Set(combined.map(\.id)).count, "allPresets() must never contain duplicate IDs")

        state.cancelPendingTasks()
    }

    // MARK: - #8 (P1): AntigravityCommands ⌘1–⌘4 Trigger Open Even When Already Selected

    func testCommandSectionBindingTriggersOpenEvenWhenSectionAlreadySelected() {
        let state = AppState(autoload: false)
        state.navigationSelection = .libraryMCPs

        var openCount = 0
        WindowRouter.openControlCenter = { openCount += 1 }

        let binding = AntigravityCommands.sectionBinding(.libraryMCPs, state: state)
        XCTAssertTrue(binding.wrappedValue)

        // Pressing ⌘1 on an already-selected Toggle flips wrappedValue to false
        binding.wrappedValue = false
        XCTAssertEqual(state.navigationSelection, .libraryMCPs)
        XCTAssertEqual(openCount, 1, "⌘1 must still call WindowRouter.triggerOpen() when .libraryMCPs is already selected")

        state.cancelPendingTasks()
    }

    // MARK: - #9 (P1): WindowRouter Activation Policy Lifecycle for Settings & Nil Opener

    func testWindowRouterSettingsWindowLifecycleAndNilOpenerGuard() {
        let (suite, suiteName) = makeIsolatedDefaults()
        defer { suite.removePersistentDomain(forName: suiteName) }

        let router = WindowRouter(userDefaults: suite, observeWindowLifecycle: false)
        var policies: [NSApplication.ActivationPolicy] = []
        router.activationPolicyHandler = { policies.append($0) }

        // 1. triggerOpen with openControlCenter == nil and no existing window must NOT stick in .regular
        router.openControlCenter = nil
        router.triggerOpen()
        XCTAssertTrue(policies.isEmpty, "triggerOpen must not elevate to .regular when no window exists and openControlCenter is nil")

        // 2. Opening Settings from Menu Bar elevates to .regular
        router.handleSettingsWindowDidAppear()
        XCTAssertEqual(policies.last, .regular)

        // 3. Closing Control Center while Settings is still open keeps .regular
        let ccWindow = HeadlessMockWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        ccWindow.identifier = NSUserInterfaceItemIdentifier("control-center")
        ccWindow.mockVisible = true

        let settingsWindow = HeadlessMockWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        settingsWindow.identifier = NSUserInterfaceItemIdentifier("com_apple_SwiftUI_Settings_window")
        settingsWindow.title = "Settings"
        settingsWindow.mockVisible = true

        XCTAssertTrue(router.isSettingsWindow(settingsWindow))
        XCTAssertFalse(router.isControlCenterWindow(settingsWindow))
        XCTAssertFalse(router.isSettingsWindow(ccWindow))

        // Verify policy stays .regular if Control Center closes while Settings is visible
        let countBeforeCCClose = policies.count
        if NSApp.windows.contains(where: { $0 === settingsWindow }) {
            router.handleWindowWillClose(ccWindow)
            XCTAssertEqual(policies.count, countBeforeCCClose, "Closing Control Center while Settings is visible must stay .regular")
        }

        // Closing Settings when Control Center is already hidden drops back to .accessory
        ccWindow.mockVisible = false
        router.handleWindowWillClose(settingsWindow)
        XCTAssertEqual(policies.last, .accessory, "Closing the last visible Settings window must drop back to .accessory")

        // Reopening cached Settings window (macOS 14+ does not re-fire SwiftUI onAppear) elevates back to .regular via didBecomeKey
        settingsWindow.mockVisible = true
        router.handleWindowDidBecomeKey(settingsWindow)
        XCTAssertEqual(policies.last, .regular, "Reopening a cached Settings window must re-elevate to .regular via handleWindowDidBecomeKey")

        // Non-Settings windows becoming key must not falsely trigger Settings elevation
        let countAfterSettingsKey = policies.count
        let floatingPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: [.nonactivatingPanel, .titled],
            backing: .buffered,
            defer: false
        )
        floatingPanel.level = .floating
        floatingPanel.title = "Settings"
        router.handleWindowDidBecomeKey(floatingPanel)
        router.handleWindowDidBecomeKey(ccWindow)
        XCTAssertEqual(policies.count, countAfterSettingsKey, "Non-Settings windows must not trigger Settings activation policy handler")

        floatingPanel.orderOut(nil)
        settingsWindow.orderOut(nil)
        ccWindow.orderOut(nil)
    }

    // MARK: - #10 & #11 (P1): FileLock on pruneStaleClaudeProject & validateHookCommand

    func testPruneStaleClaudeProjectAndValidateHookCommandExpansionAndBuiltins() throws {
        let diag = MCPDiagnosticsService()

        // 1. Stale Claude project prune creates backup and succeeds under FileLock
        let deadRepo = sandbox.appendingPathComponent("DeadRepo").path
        let claudeFile = PathConstants.claudeConfigFile
        try fm.createDirectory(at: claudeFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let payload: [String: Any] = ["projects": [deadRepo: ["mcpServers": [:]]]]
        try JSONSerialization.data(withJSONObject: payload).write(to: claudeFile)

        let pruneRes = diag.applyGuardrailFix(.pruneStaleClaudeProject(claudeConfigPath: claudeFile.path, projectPath: deadRepo))
        XCTAssertTrue(pruneRes.succeeded)
        XCTAssertNotNil(pruneRes.backupPath)

        // 2. validateHookCommand handles $HOME, ${HOME}, $CLAUDE_PROJECT_DIR, ./ relative to project, and shell builtins
        let homeScriptDir = PathConstants.effectiveHomeDirectory.appendingPathComponent("hooks", isDirectory: true)
        try fm.createDirectory(at: homeScriptDir, withIntermediateDirectories: true)
        let validHomeScript = homeScriptDir.appendingPathComponent("ok.sh")
        try "#!/bin/sh\necho ok\n".write(to: validHomeScript, atomically: true, encoding: .utf8)

        let projDir = projectsRoot.appendingPathComponent("HookRepo", isDirectory: true)
        let projHookDir = projDir.appendingPathComponent(".claude/hooks", isDirectory: true)
        try fm.createDirectory(at: projHookDir, withIntermediateDirectories: true)
        try "#!/bin/sh\necho check\n".write(to: projHookDir.appendingPathComponent("check.sh"), atomically: true, encoding: .utf8)

        XCTAssertNil(diag.validateHookCommand("\"$HOME/hooks/ok.sh\""))
        XCTAssertNil(diag.validateHookCommand("\"${HOME}/hooks/ok.sh\""))
        XCTAssertNil(diag.validateHookCommand("\"$CLAUDE_PROJECT_DIR/.claude/hooks/check.sh\"", projectPaths: [projDir.path]))
        XCTAssertNil(diag.validateHookCommand("\"${CLAUDE_PROJECT_DIR}/.claude/hooks/check.sh\"", projectPaths: []))
        XCTAssertNil(diag.validateHookCommand("bash ./.claude/hooks/check.sh", projectPaths: [projDir.path]))
        XCTAssertNil(diag.validateHookCommand("bash ./.claude/hooks/check.sh", projectPaths: []))
        XCTAssertNil(diag.validateHookCommand("if [ -f package.json ]; then echo ok; fi"))
        XCTAssertNil(diag.validateHookCommand("export NODE_ENV=test && echo ready"))
        XCTAssertNil(diag.validateHookCommand("[[ -d .git ]] && echo git"))

        // Genuine missing hooks are still flagged
        XCTAssertNotNil(diag.validateHookCommand("\"$HOME/hooks/missing.sh\""))
        XCTAssertNotNil(diag.validateHookCommand("\"$CLAUDE_PROJECT_DIR/.claude/hooks/missing.sh\"", projectPaths: [projDir.path]))
        XCTAssertNotNil(diag.validateHookCommand("bash ./.claude/hooks/missing.sh", projectPaths: [projDir.path]))
        XCTAssertNotNil(diag.validateHookCommand("definitely_nonexistent_hook_bin_9999 --run"))
    }

    // MARK: - #12 (P1): AppState Passes servers & plugins to ProjectAuditService

    func testAppStateSafetyAuditExcludesURLConflictingPluginBundledMCP() async throws {
        let projDir = projectsRoot.appendingPathComponent("AuditURLRepo", isDirectory: true)
        try fm.createDirectory(at: projDir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try ".agents/plugins/agy-manager/\n".write(to: projDir.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)

        // Marketplace-like plugin outside vault/project/global plugin directories
        let externalPluginDir = sandbox.appendingPathComponent("marketplace/cf-plug", isDirectory: true)
        try fm.createDirectory(at: externalPluginDir, withIntermediateDirectories: true)
        try #"{"mcpServers":{"cf-bundled":{"serverUrl":"https://mcp.cloudflare.com/sse"}}}"#
            .write(to: externalPluginDir.appendingPathComponent("mcp_config.json"), atomically: true, encoding: .utf8)

        let state = AppState(autoload: false)
        let standaloneAlias = MCPServerDefinition(
            id: "my-cf-alias",
            name: "CF Alias",
            config: ["serverUrl": .string("https://mcp.cloudflare.com/sse/")]
        )
        let plugin = PluginDefinition(id: "cf-plug", name: "Cloudflare", path: externalPluginDir.path, hasMCP: true)
        let project = ProjectProfile(
            id: "audit-url-repo",
            name: "AuditURLRepo",
            path: projDir.path,
            enabledMCPServerIds: ["my-cf-alias"],
            enabledPluginIds: ["cf-plug"]
        )

        state.servers = [standaloneAlias]
        state.plugins = [plugin]
        state.projects = [project]

        await state.refreshSafetyAudit(for: project)
        let audit = try XCTUnwrap(state.projectSafetyAudits[project.id])
        XCTAssertEqual(
            audit.manifestCheck.status,
            .passed,
            "Audit must receive servers & plugins so URL-conflicting standalone MCPs skipped by SyncEngine do not warn"
        )
        state.cancelPendingTasks()
    }

    // MARK: - #13 & #16 (P1/P2): Sync Failure Rollback, Popover Error Feedback & Debounce Task Cleanup

    func testGlobalSyncFailureRollsBackAndUpdatesPopoverFeedbackAndClearsDebounceTasks() async throws {
        let state = AppState(autoload: false)
        await state.vaultService.initializeVaultIfNeeded()

        let existing = MCPServerDefinition(id: "existing-mcp", name: "Existing", config: ["command": .string("node")])
        let failing = MCPServerDefinition(id: "new-mcp", name: "New", config: ["command": .string("node")])
        state.servers = [existing, failing]
        state.globalServerIds = ["existing-mcp"]
        await state.vaultService.saveGlobalSelection(GlobalSelection(enabledMCPServerIds: ["existing-mcp"]))

        // Force syncGlobalConfig to fail by placing a directory at mcp_config.json
        let mcpConfigPath = PathConstants.globalMCPConfigFile
        try fm.createDirectory(at: mcpConfigPath, withIntermediateDirectories: true)

        state.toggleGlobalServer(id: "new-mcp")
        XCTAssertTrue(state.globalServerIds.contains("new-mcp"))
        await state.flushPendingSync()

        XCTAssertFalse(state.isSyncing)
        XCTAssertNil(state.syncDebounceTask, "Completed syncDebounceTask must be cleared")
        XCTAssertEqual(state.globalServerIds, ["existing-mcp"], "Failed global sync must roll back in-memory globalServerIds")
        let persisted = await state.vaultService.loadGlobalSelection()
        XCTAssertEqual(persisted.enabledMCPServerIds, ["existing-mcp"], "Failed global sync must not persist un-synced selection to Vault")
        XCTAssertTrue(state.popoverFeedback?.message.localizedCaseInsensitiveContains("failed") == true)

        // Verify normal debounced sync clears its task handle on completion
        try fm.removeItem(at: mcpConfigPath)
        state.triggerSync(debounceNanoseconds: 0)
        for _ in 0..<40 {
            if state.syncDebounceTask == nil { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertNil(state.syncDebounceTask, "syncDebounceTask must self-clear after completing")
        state.cancelPendingTasks()
    }

    // MARK: - #14 & #19 (P1/P2): LiveAgentPulseService >16 KB Tail, OpenCode Log Tail & Nested Project Matching

    func testLiveAgentPulseProgressiveTailExpansionOpenCodeLogAndNestedProjectMatching() async throws {
        let now = Date()

        // 1. >16 KB final JSONL line in Claude transcript requesting approval
        let claudeRoot = sandbox.appendingPathComponent("claude-projects", isDirectory: true)
        let claudeProjDir = claudeRoot.appendingPathComponent("-tmp-nested-parent-child", isDirectory: true)
        try fm.createDirectory(at: claudeProjDir, withIntermediateDirectories: true)

        let parentDir = projectsRoot.appendingPathComponent("parent", isDirectory: true)
        let childDir = parentDir.appendingPathComponent("child", isDirectory: true)
        try fm.createDirectory(at: childDir, withIntermediateDirectories: true)
        let projects = [
            ProjectProfile(id: "parent", name: "ParentRepo", path: parentDir.path),
            ProjectProfile(id: "child", name: "ChildRepo", path: childDir.path)
        ]

        let hugePadding = String(repeating: "x", count: 32_000)
        let bigApprovalLine = """
        {"type":"assistant","cwd":"\(childDir.path)","message":{"model":"claude-sonnet-4","usage":{"input_tokens":50000},"content":[{"type":"text","text":"\(hugePadding)"},{"type":"tool_use","name":"AskUserQuestion","input":{"question":"Proceed?"}}]}}
        """
        let claudeSession = claudeProjDir.appendingPathComponent("big-session.jsonl")
        try (bigApprovalLine + "\n").write(to: claudeSession, atomically: true, encoding: .utf8)

        // 2. OpenCode log where newest line has path= and previous line has permission waiting
        let openCodeRoot = sandbox.appendingPathComponent("opencode-data", isDirectory: true)
        let openCodeLogDir = openCodeRoot.appendingPathComponent("log", isDirectory: true)
        try fm.createDirectory(at: openCodeLogDir, withIntermediateDirectories: true)
        let openCodeLog = openCodeLogDir.appendingPathComponent("opencode.log")
        try """
        INFO permission prompt waiting for user confirmation
        INFO heartbeat path=\(childDir.path)
        """.write(to: openCodeLog, atomically: true, encoding: .utf8)

        let pulseService = LiveAgentPulseService(configuration: .init(
            antigravityBrainRoots: [],
            claudeProjectsRoot: claudeRoot,
            openCodeDataRoot: openCodeRoot,
            tailReadBytes: 16_384
        ))

        let pulses = await pulseService.scanActiveSessions(projects: projects, now: now.addingTimeInterval(30))

        let claudePulse = try XCTUnwrap(pulses.first { $0.harness == .claudeCode })
        XCTAssertEqual(claudePulse.status, .waitingForApproval, "Progressive tail expansion must parse >16 KB JSONL approval line")
        XCTAssertEqual(claudePulse.estimatedContextPercent, 25)
        XCTAssertEqual(claudePulse.projectName, "ChildRepo", "Longest-path-first matching must attribute nested repo to child, not parent")

        let openCodePulse = try XCTUnwrap(pulses.first { $0.harness == .openCode })
        XCTAssertEqual(openCodePulse.status, .waitingForApproval, "OpenCode log scanner must not early-break on path= before seeing permission prompt")
        XCTAssertEqual(openCodePulse.projectName, "ChildRepo")
    }

    // MARK: - #15 (P2): skillPreviews Cache Invalidation

    func testSkillPreviewCacheInvalidatesOnReloadAndDelete() async throws {
        let skillDir = PathConstants.vaultSkillsDirectory.appendingPathComponent("edit-me", isDirectory: true)
        try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)
        try "---\nname: Edit Me\ndescription: v1\n---\nBody v1\n".write(to: skillDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let state = AppState(autoload: false)
        state.skills = [SkillDefinition(id: "edit-me", name: "Edit Me", description: "v1", path: skillDir.path)]
        state.skillPreviews["edit-me"] = "Stale v1 preview"

        state.reloadSkills(syncUpdatedSkillId: "edit-me")
        XCTAssertNil(state.skillPreviews["edit-me"], "reloadSkills must invalidate cached skill preview")

        state.skillPreviews["edit-me"] = "Cached again"
        await state.deleteSkill(id: "edit-me")
        XCTAssertNil(state.skillPreviews["edit-me"], "deleteSkill must clear cached skill preview")
        state.cancelPendingTasks()
    }

    // MARK: - #17, #18 & Cross-Slice #7/#5: runDoctor Failed Audits & Corrupt JSON Drift Detection

    func testDoctorCountsFailedEmptyProjectAuditsFiltersStatusAndDetectsCorruptJSON() throws {
        let diag = MCPDiagnosticsService()

        // 1. Missing project with 0 enabled resources must still make doctor report errorCount >= 1 & status == "error"
        let missingProject = ProjectProfile(id: "gone", name: "GoneRepo", path: sandbox.appendingPathComponent("DoesNotExist").path)
        let skillOnlyDir = projectsRoot.appendingPathComponent("SkillOnlyRepo", isDirectory: true)
        try fm.createDirectory(at: skillOnlyDir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let skillOnlyProject = ProjectProfile(id: "skill-only", name: "SkillOnlyRepo", path: skillOnlyDir.path, enabledSkillIds: ["ask"])

        let doctor = diag.runDoctor(
            servers: [],
            globalServerIds: [],
            skills: [],
            globalSkillIds: [],
            projects: [missingProject, skillOnlyProject]
        )
        let goneAudit = try XCTUnwrap(doctor.projectAudits.first { $0.projectId == "gone" })
        XCTAssertEqual(goneAudit.status, "FAILED")
        XCTAssertGreaterThanOrEqual(doctor.errorCount, 1, "Failed project audit with 0 enabled resources must increment errorCount")
        XCTAssertEqual(doctor.status, "error")

        let skillOnlyAudit = try XCTUnwrap(doctor.projectAudits.first { $0.projectId == "skill-only" })
        XCTAssertTrue(skillOnlyAudit.warnings.isEmpty)
        XCTAssertEqual(skillOnlyAudit.status, "PASSED", "runDoctor must never report WARNING status when filtered warnings array is empty")

        // 2. Corrupt JSON in mcp_config.json and ~/.claude.json must report error drift issues (not 0 drift)
        try fm.createDirectory(at: PathConstants.globalConfigDirectory, withIntermediateDirectories: true)
        try "{ invalid json,".write(to: PathConstants.globalMCPConfigFile, atomically: true, encoding: .utf8)
        try "{ broken claude json".write(to: PathConstants.claudeConfigFile, atomically: true, encoding: .utf8)

        let drift = diag.detectDrift(
            servers: [],
            globalServerIds: [],
            skills: [],
            globalSkillIds: [],
            projects: []
        )
        XCTAssertTrue(drift.issues.contains { $0.id == "drift:agy-mcp-corrupt" && $0.severity == .error })
        XCTAssertTrue(drift.issues.contains { $0.id == "drift:claude-config-corrupt" && $0.severity == .error })
    }

    // MARK: - #20 (P2): ActiveWorkspaceMonitor Post-Await Cancellation Check

    func testActiveWorkspaceMonitorRespectsCancellation() async throws {
        let projA = projectsRoot.appendingPathComponent("WorkspaceA", isDirectory: true)
        try fm.createDirectory(at: projA, withIntermediateDirectories: true)

        let state = AppState(autoload: false)
        state.projects = [ProjectProfile(id: "ws-a", name: "WorkspaceA", path: projA.path)]
        state.selectedProjectId = nil
        state.autoFollowWorkspace = true

        let monitor = ActiveWorkspaceMonitor(appState: state)
        let task = Task { @MainActor in
            await monitor.checkIDefocusWorkspace()
        }
        task.cancel()
        await task.value

        XCTAssertNil(state.selectedProjectId, "Cancelled focus check must not mutate selectedProjectId")
        state.cancelPendingTasks()
    }

    // MARK: - #22 (P2): ContextUsageService Dotted Claude MCP Server IDs

    func testContextUsageServiceParsesDottedClaudeMCPServerIDs() async throws {
        let claudeRoot = sandbox.appendingPathComponent("usage-claude", isDirectory: true)
        let projDir = projectsRoot.appendingPathComponent("DotRepo", isDirectory: true)
        try fm.createDirectory(at: projDir, withIntermediateDirectories: true)

        let encoded = ContextUsageService.encodeClaudeProjectPath(projDir.path)
        let sessionDir = claudeRoot.appendingPathComponent(encoded, isDirectory: true)
        try fm.createDirectory(at: sessionDir, withIntermediateDirectories: true)

        let transcript = """
        {"type":"assistant","cwd":"\(projDir.path)","message":{"content":[{"type":"tool_use","name":"mcp__sudija.rs__list_matches","input":{}}]}}
        """
        try (transcript + "\n").write(to: sessionDir.appendingPathComponent("s1.jsonl"), atomically: true, encoding: .utf8)

        let svc = ContextUsageService(configuration: .init(
            claudeProjectsRoot: claudeRoot,
            antigravityBrainRoots: [],
            antigravityMCPSchemaRoots: []
        ))
        let snapshot = await svc.computeSnapshot(
            servers: [MCPServerDefinition(id: "sudija.rs", name: "Sudija", config: ["command": .string("node")])],
            skills: [],
            projects: [ProjectProfile(id: "dot-repo", name: "DotRepo", path: projDir.path)]
        )
        XCTAssertEqual(snapshot.mcpStats(for: "sudija.rs").totalCalls30d, 1)
        XCTAssertEqual(snapshot.mcpStats(for: "sudija.rs").calls(inProject: "dot-repo"), 1)
    }

    // MARK: - Cross-Slice #8/#6: YAML Frontmatter Escaping in createVaultSkill

    func testCreateVaultSkillEscapesYAMLFrontmatterQuotesColonsAndNewlines() async throws {
        let state = AppState(autoload: false)
        await state.vaultService.initializeVaultIfNeeded()

        let created = try await state.createVaultSkill(
            id: "yaml-safe-skill",
            name: "Swift: \"Pro\" Guidelines",
            description: "Rule 1: quote \"values\"\nRule 2: handle colons:"
        )
        let skillFile = URL(fileURLWithPath: created.path).appendingPathComponent("SKILL.md")
        let content = try String(contentsOf: skillFile, encoding: .utf8)

        XCTAssertTrue(content.contains(#"name: "Swift: \"Pro\" Guidelines""#))
        XCTAssertTrue(content.contains("description: >-\n  Rule 1: quote \"values\"\n  Rule 2: handle colons:"))

        let extracted = SkillScannerService().extractDescription(from: content)
        XCTAssertEqual(extracted, "Rule 1: quote \"values\" Rule 2: handle colons:")
        state.cancelPendingTasks()
    }

    // MARK: - Cross-Slice #8/#8: Dormant Project Plugin Pruning, Zero-Scan Guard & Deleted-Project Guard

    func testDormantProjectPruningGuardsAndMoveGlobalResourceToUsedProjects() {
        let state = AppState(autoload: false)
        let proj = ProjectProfile(
            id: "app",
            name: "App",
            path: projectsRoot.appendingPathComponent("App").path,
            enabledMCPServerIds: ["dormant-mcp", "active-mcp"],
            enabledSkillIds: ["dormant-skill"],
            enabledPluginIds: ["dormant-plugin", "active-plugin"]
        )
        state.projects = [proj]
        state.globalServerIds = ["deleted-proj-only-mcp"]
        state.globalPluginIds = ["bundled-usage-plugin"]

        // 1. Before any sessions are scanned (scannedSessionsCount == 0), disableDormantProjectResources must no-op
        state.contextUsage = .empty
        state.disableDormantProjectResources(projectId: "app")
        XCTAssertEqual(state.projects[0].enabledMCPServerIds, ["dormant-mcp", "active-mcp"])
        XCTAssertEqual(state.projects[0].enabledSkillIds, ["dormant-skill"])
        XCTAssertEqual(state.projects[0].enabledPluginIds, ["dormant-plugin", "active-plugin"])

        // 2. With scannedSessionsCount > 0, dormant MCPs, skills, AND plugins are disabled
        state.contextUsage = ContextUsageSnapshot(
            mcpUsage: [
                "active-mcp": ResourceUsageStats(totalCalls30d: 3, callsByProjectId: ["app": 3]),
                "deleted-proj-only-mcp": ResourceUsageStats(totalCalls30d: 5, callsByProjectId: ["deleted-repo": 5]),
                "bundled-cf": ResourceUsageStats(totalCalls30d: 4, callsByProjectId: ["app": 4])
            ],
            scannedSessionsCount: 10,
            pluginUsage: [
                "active-plugin": ResourceUsageStats(totalCalls30d: 2, callsByProjectId: ["app": 2])
            ],
            pluginBundledMCPIds: [
                "bundled-usage-plugin": ["bundled-cf"]
            ]
        )
        state.disableDormantProjectResources(projectId: "app")
        XCTAssertEqual(state.projects[0].enabledMCPServerIds, ["active-mcp"])
        XCTAssertTrue(state.projects[0].enabledSkillIds.isEmpty)
        XCTAssertEqual(state.projects[0].enabledPluginIds, ["active-plugin"], "Dormant project plugins must also be disabled")

        // 3. moveGlobalResourceToUsedProjects must NOT disable a global resource into 0 projects when only deleted projects used it
        state.moveGlobalResourceToUsedProjects(kind: .mcp, id: "deleted-proj-only-mcp")
        XCTAssertTrue(state.globalServerIds.contains("deleted-proj-only-mcp"), "Must not demote global MCP into 0 registered projects")

        // 4. moveGlobalResourceToUsedProjects for a plugin resolves bundled MCP project usage
        state.moveGlobalResourceToUsedProjects(kind: .plugin, id: "bundled-usage-plugin")
        XCTAssertFalse(state.globalPluginIds.contains("bundled-usage-plugin"))
        XCTAssertTrue(state.projects[0].enabledPluginIds.contains("bundled-usage-plugin"))

        state.cancelPendingTasks()
    }

    // MARK: - ProjectFolderAccessManager Stale Bookmark Cleanup

    func testProjectFolderAccessManagerClearsStaleBookmarkWhenNewBookmarkFails() throws {
        let validDir = projectsRoot.appendingPathComponent("ValidDir", isDirectory: true)
        try fm.createDirectory(at: validDir, withIntermediateDirectories: true)

        let manager = ProjectFolderAccessManager.shared
        manager.saveAuthorization(url: validDir)
        XCTAssertTrue(manager.hasSavedBookmark)

        // Saving a non-existent path cannot produce a bookmark; stale bookmarkKey must be removed
        let nonexistentDir = sandbox.appendingPathComponent("NoSuchDirectory", isDirectory: true)
        manager.saveAuthorization(url: nonexistentDir)
        XCTAssertFalse(manager.hasSavedBookmark, "Stale bookmark must be cleared when new bookmark creation fails")
    }
}
