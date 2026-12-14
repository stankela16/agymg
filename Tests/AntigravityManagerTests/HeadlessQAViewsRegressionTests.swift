import XCTest
import SwiftUI
import AppKit
@testable import AntigravityManager

@MainActor
final class HeadlessQAViewsRegressionTests: XCTestCase {
    private var sandboxDir: URL!
    private let fm = FileManager.default

    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    override func setUp() async throws {
        try await super.setUp()
        let dir = fm.temporaryDirectory.appendingPathComponent("QAViewsReg_\(UUID().uuidString)", isDirectory: true)
        let geminiDir = dir.appendingPathComponent(".gemini", isDirectory: true)
        let projectsDir = dir.appendingPathComponent("Projects", isDirectory: true)
        try fm.createDirectory(at: geminiDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: projectsDir, withIntermediateDirectories: true)
        sandboxDir = dir

        PathConstants.customGeminiDirectory = geminiDir
        PathConstants.customProjectsDirectory = projectsDir
    }

    override func tearDown() async throws {
        QuickSwitcherController.shared.hide()
        _ = PendingViewRequests.shared.consumeServerToEdit()
        if let sandboxDir {
            try? fm.removeItem(at: sandboxDir)
        }
        PathConstants.customGeminiDirectory = nil
        PathConstants.customProjectsDirectory = nil
        try await super.tearDown()
    }

    // MARK: - Bug #1: SkillEditorState.forkToVault rebuilds files, maps active tab, and reloads content

    func testSkillEditorForkToVaultRebuildsFilesMapsRelativePathAndProtectsBuiltin() async throws {
        let builtinDir = sandboxDir.appendingPathComponent("builtin-skills/review-skill", isDirectory: true)
        let refsDir = builtinDir.appendingPathComponent("references", isDirectory: true)
        try fm.createDirectory(at: refsDir, withIntermediateDirectories: true)

        let builtinSkillMD = builtinDir.appendingPathComponent("SKILL.md")
        let builtinGuideMD = refsDir.appendingPathComponent("guide.md")
        try "---\nname: review-skill\n---\nOriginal Builtin SKILL".write(to: builtinSkillMD, atomically: true, encoding: .utf8)
        try "# Reference Guide\nOriginal Guide".write(to: builtinGuideMD, atomically: true, encoding: .utf8)

        let skill = SkillDefinition(
            id: "review-skill",
            name: "Review Skill",
            description: "Builtin review skill",
            path: builtinDir.path,
            origin: .builtin
        )
        let editor = SkillEditorState(skill: skill)
        await editor.discoverAndLoadFilesAsync()

        XCTAssertTrue(editor.isReadOnly)
        XCTAssertEqual(editor.availableFiles.count, 2)
        XCTAssertEqual(editor.content, "---\nname: review-skill\n---\nOriginal Builtin SKILL")

        // Switch to secondary file before forking
        await editor.switchToFileAsync(builtinGuideMD)
        XCTAssertEqual(editor.content, "# Reference Guide\nOriginal Guide")
        XCTAssertEqual(editor.targetFileURL?.lastPathComponent, "guide.md")

        // Fork to Vault while viewing references/guide.md
        let forked = editor.forkToVault()
        XCTAssertNotNil(forked)
        XCTAssertFalse(editor.isReadOnly)
        XCTAssertEqual(editor.availableFiles.count, 2)

        let vaultSkillDir = PathConstants.vaultSkillsDirectory.appendingPathComponent("review-skill").resolvingSymlinksInPath().path
        for fileURL in editor.availableFiles {
            XCTAssertTrue(
                fileURL.resolvingSymlinksInPath().path.hasPrefix(vaultSkillDir + "/"),
                "All availableFiles after fork must point inside Master Vault, found: \(fileURL.path)"
            )
        }

        // Active target must remain mapped to references/guide.md inside Vault, not SKILL.md
        XCTAssertEqual(editor.targetFileURL?.lastPathComponent, "guide.md")
        XCTAssertTrue(editor.targetFileURL?.resolvingSymlinksInPath().path.hasPrefix(vaultSkillDir + "/") == true)
        XCTAssertEqual(editor.content, "# Reference Guide\nOriginal Guide")

        // Editing and saving must update Vault guide.md without touching SKILL.md or built-in originals
        editor.content = "# Reference Guide\nUpdated In Vault"
        editor.saveChanges()

        let vaultSkillMDText = try String(contentsOf: PathConstants.vaultSkillsDirectory.appendingPathComponent("review-skill/SKILL.md"), encoding: .utf8)
        let vaultGuideMDText = try String(contentsOf: PathConstants.vaultSkillsDirectory.appendingPathComponent("review-skill/references/guide.md"), encoding: .utf8)
        let originalGuideText = try String(contentsOf: builtinGuideMD, encoding: .utf8)

        XCTAssertEqual(vaultSkillMDText, "---\nname: review-skill\n---\nOriginal Builtin SKILL")
        XCTAssertEqual(vaultGuideMDText, "# Reference Guide\nUpdated In Vault")
        XCTAssertEqual(originalGuideText, "# Reference Guide\nOriginal Guide")

        // Fallback test: if targetFileURL cannot be mapped, fork reloads SKILL.md content so SKILL.md is never corrupted
        let editor2 = SkillEditorState(skill: skill)
        await editor2.discoverAndLoadFilesAsync()
        editor2.targetFileURL = sandboxDir.appendingPathComponent("unrelated.md")
        editor2.content = "STALE UNRELATED CONTENT"
        XCTAssertNotNil(editor2.forkToVault())
        XCTAssertEqual(editor2.targetFileURL?.lastPathComponent, "SKILL.md")
        XCTAssertEqual(editor2.content, "---\nname: review-skill\n---\nOriginal Builtin SKILL")
    }

    // MARK: - Bug #2: Global Dormant respects all workspaces & scannedSessionsCount > 0 guard

    func testHealthGlobalDormantIgnoresSingleProjectScopeAndGuardsZeroScannedSessions() {
        let state = AppState(autoload: false)
        defer { state.cancelPendingTasks() }

        let projA = ProjectProfile(id: "proj-a", name: "Project A", path: sandboxDir.appendingPathComponent("Projects/a").path)
        let projB = ProjectProfile(id: "proj-b", name: "Project B", path: sandboxDir.appendingPathComponent("Projects/b").path)
        state.projects = [projA, projB]
        state.selectedProjectId = projA.id
        state.servers = [
            MCPServerDefinition(id: "supabase", name: "Supabase", config: ["command": .string("npx")]),
            MCPServerDefinition(id: "unused-mcp", name: "Unused", config: ["command": .string("npx")])
        ]
        state.globalServerIds = ["supabase", "unused-mcp"]

        // Before any sessions are scanned (scannedSessionsCount == 0), nothing should be marked dormant
        state.contextUsage = ContextUsageSnapshot(
            mcpUsage: [:],
            scannedSessionsCount: 0
        )
        let beforeScan = HealthAndActivityView.globallyDormantResourceIds(for: state)
        XCTAssertTrue(beforeScan.mcpIds.isEmpty)
        XCTAssertTrue(beforeScan.skillIds.isEmpty)
        XCTAssertTrue(beforeScan.pluginIds.isEmpty)
        XCTAssertTrue(ProjectContextAuditStrip.buildDormantItems(state: state, project: projA).isEmpty)

        // After scan: supabase has 5 calls in Project B (0 in Project A); unused-mcp has 0 calls everywhere
        state.contextUsage = ContextUsageSnapshot(
            mcpUsage: [
                "supabase": ResourceUsageStats(totalCalls30d: 5, callsByProjectId: ["proj-b": 5])
            ],
            scannedSessionsCount: 10
        )

        let globalDormant = HealthAndActivityView.globallyDormantResourceIds(for: state)
        XCTAssertEqual(globalDormant.mcpIds, ["unused-mcp"])
        XCTAssertFalse(globalDormant.mcpIds.contains("supabase"), "Global MCP active in Project B must never be classified as globally dormant")

        // Rendering HealthAndActivityView should succeed cleanly
        let healthView = HealthAndActivityView(state: state)
        XCTAssertNotNil(healthView.body)
    }

    // MARK: - Bug #3 & #4: MacCodeEditorView cleanup, detached LineNumberRulerView, zero-alloc line count

    func testMacCodeEditorObserverCleanupDetachedRulerAndLineCount() {
        // Detached NSTextView (enclosingScrollView == nil) must not crash LineNumberRulerView.init
        let detachedTextView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        XCTAssertNil(detachedTextView.enclosingScrollView)
        let ruler = LineNumberRulerView(textView: detachedTextView)
        XCTAssertEqual(ruler.ruleThickness, 42)

        // Observer lifecycle: install and dismantle via Coordinator
        let scrollView = NSTextView.scrollableTextView()
        let textView = scrollView.documentView as! NSTextView
        let attachedRuler = LineNumberRulerView(textView: textView)
        var text = "line1\nline2"
        let binding = Binding(get: { text }, set: { text = $0 })
        let editor = MacCodeEditorView(text: binding, isReadOnly: false)
        let coordinator = editor.makeCoordinator()

        XCTAssertFalse(coordinator.hasActiveBoundsObserver)
        coordinator.installBoundsObserver(for: scrollView.contentView, ruler: attachedRuler)
        XCTAssertTrue(coordinator.hasActiveBoundsObserver)
        MacCodeEditorView.dismantleNSView(scrollView, coordinator: coordinator)
        XCTAssertFalse(coordinator.hasActiveBoundsObserver)

        // Zero-allocation line counter parity
        XCTAssertEqual(SkillEditorState.countLines(in: ""), 1)
        XCTAssertEqual(SkillEditorState.countLines(in: "single"), 1)
        XCTAssertEqual(SkillEditorState.countLines(in: "a\nb\nc"), 3)
        XCTAssertEqual(SkillEditorState.countLines(in: "a\r\nb\r\n"), 3)
        XCTAssertEqual(SkillEditorState.countLines(in: "a\rb\rc"), 3)
    }

    // MARK: - Bug #5: EditMCPServerSheet validation & transport config switching

    func testEditMCPServerSheetValidationAndTransportSwitchStripsStaleType() {
        // Validation rejects empty ID, unsafe IDs, duplicates on create, empty command, empty URL
        XCTAssertNotNil(EditMCPServerSheet.validate(
            serverId: "  ", isEditing: false, existingServerIds: [],
            transportMode: .stdio, command: "npx", serverUrl: ""
        ))
        XCTAssertNotNil(EditMCPServerSheet.validate(
            serverId: "../escape", isEditing: false, existingServerIds: [],
            transportMode: .stdio, command: "npx", serverUrl: ""
        ))
        XCTAssertNotNil(EditMCPServerSheet.validate(
            serverId: "foo/bar", isEditing: false, existingServerIds: [],
            transportMode: .stdio, command: "npx", serverUrl: ""
        ))
        XCTAssertNotNil(EditMCPServerSheet.validate(
            serverId: "supabase", isEditing: false, existingServerIds: ["supabase"],
            transportMode: .stdio, command: "npx", serverUrl: ""
        ))
        // Editing existing ID (including mixed case) is valid
        XCTAssertNil(EditMCPServerSheet.validate(
            serverId: "GitHub", isEditing: true, existingServerIds: ["GitHub"],
            transportMode: .stdio, command: "npx", serverUrl: ""
        ))
        // Empty command in stdio or empty URL in remote is rejected
        XCTAssertNotNil(EditMCPServerSheet.validate(
            serverId: "tool", isEditing: false, existingServerIds: [],
            transportMode: .stdio, command: "   ", serverUrl: ""
        ))
        XCTAssertNotNil(EditMCPServerSheet.validate(
            serverId: "tool", isEditing: false, existingServerIds: [],
            transportMode: .remote, command: "", serverUrl: "   "
        ))

        // Switching remote SSE -> stdio must strip stale "type": "sse"
        let sseConfig: [String: JSONValue] = [
            "type": .string("sse"),
            "serverUrl": .string("https://api.example.com/sse"),
            "headers": .object(["Authorization": .string("Bearer tok")])
        ]
        let convertedStdio = EditMCPServerSheet.buildConfig(
            existingConfig: sseConfig,
            transportMode: .stdio,
            command: "npx",
            argsText: "-y\n@modelcontextprotocol/server-filesystem",
            envPairs: [],
            serverUrl: "",
            headerPairs: []
        )
        XCTAssertNil(convertedStdio["type"])
        XCTAssertNil(convertedStdio["serverUrl"])
        XCTAssertNil(convertedStdio["headers"])
        let stdioDef = MCPServerDefinition(id: "converted", name: "Converted", config: convertedStdio)
        XCTAssertEqual(stdioDef.transportLabel, "Local stdio")

        // Switching stdio ("type": "stdio") -> remote must strip stale "type": "stdio"
        let stdioWithType: [String: JSONValue] = [
            "type": .string("stdio"),
            "command": .string("npx")
        ]
        let convertedRemote = EditMCPServerSheet.buildConfig(
            existingConfig: stdioWithType,
            transportMode: .remote,
            command: "",
            argsText: "",
            envPairs: [],
            serverUrl: "https://mcp.example.com/mcp",
            headerPairs: []
        )
        XCTAssertNil(convertedRemote["type"])
        XCTAssertNil(convertedRemote["command"])
        XCTAssertEqual(convertedRemote["serverUrl"]?.stringValue, "https://mcp.example.com/mcp")
    }

    // MARK: - Bug #6: NewSkillSheet auto-slug generation

    func testNewSkillSheetAutoSlugTracksTypingAndRespectsManualOverride() {
        var slug = ""
        slug = NewSkillSheet.updatedAutoSlug(currentSkillId: slug, oldDisplayName: "", newDisplayName: "C")
        XCTAssertEqual(slug, "c")
        slug = NewSkillSheet.updatedAutoSlug(currentSkillId: slug, oldDisplayName: "C", newDisplayName: "Co")
        XCTAssertEqual(slug, "co")
        slug = NewSkillSheet.updatedAutoSlug(currentSkillId: slug, oldDisplayName: "Co", newDisplayName: "Code Review")
        XCTAssertEqual(slug, "code-review")

        // Manual override should not be overwritten by subsequent name typing
        slug = "my-custom-id"
        slug = NewSkillSheet.updatedAutoSlug(currentSkillId: slug, oldDisplayName: "Code Review", newDisplayName: "Code Review Pro")
        XCTAssertEqual(slug, "my-custom-id")
    }

    // MARK: - Bug #8: Plugin bundled MCP call aggregation & ProjectContextAuditStrip

    func testPluginBundledMCPAggregationAndAuditStripIncludesDormantPlugins() {
        let state = AppState(autoload: false)
        defer { state.cancelPendingTasks() }

        let proj = ProjectProfile(
            id: "proj-1",
            name: "Proj 1",
            path: sandboxDir.appendingPathComponent("Projects/proj-1").path,
            enabledPluginIds: ["active-plugin", "dormant-plugin"]
        )
        state.projects = [proj]
        state.plugins = [
            PluginDefinition(id: "active-plugin", name: "Active Plugin", path: "/tmp/p1", hasMCP: true, hasSkills: false),
            PluginDefinition(id: "dormant-plugin", name: "Dormant Plugin", path: "/tmp/p2", hasMCP: true, hasSkills: false),
            PluginDefinition(id: "global-deleted-proj-plugin", name: "Global Deleted Proj Plugin", path: "/tmp/p3", hasMCP: true, hasSkills: false)
        ]
        state.globalPluginIds = ["global-deleted-proj-plugin"]

        state.contextUsage = ContextUsageSnapshot(
            mcpUsage: [
                "bundled-mcp": ResourceUsageStats(totalCalls30d: 9, callsByProjectId: ["proj-1": 6, "deleted-proj": 3]),
                "orphan-mcp": ResourceUsageStats(totalCalls30d: 4, callsByProjectId: ["deleted-proj": 4])
            ],
            scannedSessionsCount: 8,
            pluginUsage: [:],
            pluginBundledMCPIds: [
                "active-plugin": ["bundled-mcp"],
                "dormant-plugin": ["dormant-mcp"],
                "global-deleted-proj-plugin": ["orphan-mcp"]
            ]
        )

        XCTAssertEqual(PluginUsageHelper.calls30d(for: "active-plugin", projectId: nil, in: state.contextUsage), 9)
        XCTAssertEqual(PluginUsageHelper.calls30d(for: "active-plugin", projectId: "proj-1", in: state.contextUsage), 6)
        XCTAssertEqual(
            PluginUsageHelper.usedProjectIds(for: "active-plugin", in: state.contextUsage, validProjectIds: ["proj-1"]),
            ["proj-1"]
        )

        let dormantItems = ProjectContextAuditStrip.buildDormantItems(state: state, project: proj)
        XCTAssertTrue(dormantItems.contains(where: { $0.kind == .plugin && $0.resourceId == "dormant-plugin" }))
        XCTAssertFalse(dormantItems.contains(where: { $0.resourceId == "active-plugin" }))

        // Global plugin used only in a deleted project must report usedProjectCount == 0 (never offer "Used Projects Only" into 0 projects)
        let globalOrphanItem = dormantItems.first(where: { $0.resourceId == "global-deleted-proj-plugin" })
        XCTAssertNotNil(globalOrphanItem)
        XCTAssertEqual(globalOrphanItem?.usedProjectCount, 0)
    }

    // MARK: - Bug #9: QuickSwitcher stable post-toggle order & Space guard

    func testQuickSwitcherKeepsSelectionStableAcrossDoubleToggleAndDoesNotSwallowSpace() {
        let state = AppState(autoload: false)
        defer { state.cancelPendingTasks() }

        state.servers = [
            MCPServerDefinition(id: "alpha", name: "Alpha", config: ["command": .string("npx")]),
            MCPServerDefinition(id: "beta", name: "Beta", config: ["command": .string("npx")]),
            MCPServerDefinition(id: "gamma", name: "Gamma", config: ["command": .string("npx")])
        ]
        state.globalServerIds = ["alpha"]

        let session = QuickSwitcherSession()
        session.reset(for: state)
        XCTAssertEqual(session.scope, .global)

        let initialItems = session.filteredItems(for: state)
        XCTAssertEqual(initialItems.map(\.id), ["mcp:alpha", "mcp:beta", "mcp:gamma"])

        // Navigate to Gamma (index 2) and toggle twice: must toggle Gamma ON then back OFF without jumping to Beta
        session.selectedIndex = 2
        session.activateSelected(state: state, items: initialItems)
        XCTAssertTrue(state.globalServerIds.contains("gamma"))
        XCTAssertEqual(session.selectedIndex, 2)

        let afterFirstToggle = session.filteredItems(for: state)
        XCTAssertEqual(afterFirstToggle.map(\.id), ["mcp:alpha", "mcp:beta", "mcp:gamma"])

        session.activateSelected(state: state, items: afterFirstToggle)
        XCTAssertFalse(state.globalServerIds.contains("gamma"))
        XCTAssertFalse(state.globalServerIds.contains("beta"))
        XCTAssertEqual(session.selectedIndex, 2)

        // Space guard: Space toggles ONLY when query is empty, never after typing + arrow nav
        XCTAssertTrue(session.shouldSpaceToggle)
        session.query = "gam"
        session.moveSelection(delta: 1, itemCount: 1)
        XCTAssertTrue(session.hasNavigatedList)
        XCTAssertFalse(session.shouldSpaceToggle)
    }

    // MARK: - Bugs #10, #11, #12, #13, #15: Routing, OmniImport, PendingEdit & HIG Source Guards

    func testRoutingNormalizationOmniImportScopeAndPendingEditHandoff() {
        let state = AppState(autoload: false)
        defer { state.cancelPendingTasks() }

        let proj = ProjectProfile(id: "repo-1", name: "Repo 1", path: sandboxDir.path)
        state.projects = [proj]
        state.selectedProjectId = proj.id

        // Bug #10: Legacy sections normalize cleanly to v2 sidebar tags
        XCTAssertEqual(ControlCenterView.normalizedSelection(for: .globalCore, state: state), .libraryMCPs)
        XCTAssertEqual(ControlCenterView.normalizedSelection(for: .systemBuiltins, state: state), .librarySkills)
        XCTAssertEqual(ControlCenterView.normalizedSelection(for: .plugins, state: state), .libraryPlugins)
        XCTAssertEqual(ControlCenterView.normalizedSelection(for: .syncLogs, state: state), .health)

        // Bug #11: OmniImport defaults to .globalCore when launched from Library (initialTargetProjectId == nil)
        XCTAssertEqual(
            OmniImportSheet.resolveInitialScope(initialTargetProjectId: nil, projects: state.projects),
            .globalCore
        )
        XCTAssertEqual(
            OmniImportSheet.resolveInitialScope(initialTargetProjectId: proj.id, projects: state.projects),
            .project(proj.id)
        )

        // Bug #12: PendingViewRequests delivers server edit handoff cleanly once
        let server = MCPServerDefinition(id: "linear", name: "Linear", config: ["serverUrl": .string("https://mcp.linear.app")])
        PendingViewRequests.shared.requestEditServer(server)
        XCTAssertEqual(PendingViewRequests.shared.consumeServerToEdit()?.id, "linear")
        XCTAssertNil(PendingViewRequests.shared.consumeServerToEdit())
    }

    func testViewsHIGAndWiringSourceGuards() throws {
        let viewsDir = repoRoot.appendingPathComponent("Sources/AntigravityManager/Views")
        let enumerator = fm.enumerator(at: viewsDir, includingPropertiesForKeys: nil)
        let sub11Regex = try NSRegularExpression(pattern: #"\.font\(\.system\(size:\s*([0-9]+(?:\.[0-9]+)?)"#)

        var sub11Violations: [String] = []
        while let fileURL = enumerator?.nextObject() as? URL {
            guard fileURL.pathExtension == "swift" else { continue }
            let source = try String(contentsOf: fileURL, encoding: .utf8)
            let nsSource = source as NSString
            let matches = sub11Regex.matches(in: source, range: NSRange(location: 0, length: nsSource.length))
            for match in matches where match.numberOfRanges > 1 {
                let rawSize = nsSource.substring(with: match.range(at: 1))
                if let val = Double(rawSize), val < 11.0 {
                    sub11Violations.append("\(fileURL.lastPathComponent): size \(rawSize)")
                }
            }
        }
        XCTAssertTrue(sub11Violations.isEmpty, "All View fonts must be >= 11pt per macOS HIG; found: \(sub11Violations)")

        // Bug #7: SettingsVaultTab uses activateFileViewerSelecting and calls markLocalWrite()
        let settingsVaultSource = try String(contentsOf: viewsDir.appendingPathComponent("SettingsVaultTab.swift"), encoding: .utf8)
        XCTAssertTrue(settingsVaultSource.contains("activateFileViewerSelecting([harness.revealURL])"))
        XCTAssertTrue(settingsVaultSource.contains("state.markLocalWrite()"))
        XCTAssertFalse(settingsVaultSource.contains(".accessibilityElement(children: .combine)"))

        // Bug #13: SettingsGeneralTab no longer has inverted subtitle for "Show Dock Icon When Closed"
        let settingsGeneralSource = try String(contentsOf: viewsDir.appendingPathComponent("SettingsGeneralTab.swift"), encoding: .utf8)
        XCTAssertFalse(settingsGeneralSource.contains("Keep agymg quietly in the menu bar when Control Center is closed."))

        // Bug #12: MenuBarPopoverView uses dynamic GlobalHotkeyManager displayString
        let menuBarSource = try String(contentsOf: viewsDir.appendingPathComponent("MenuBarPopoverView.swift"), encoding: .utf8)
        XCTAssertTrue(menuBarSource.contains("GlobalHotkeyManager.shared.shortcut.displayString"))
        XCTAssertFalse(menuBarSource.contains("Text(\"⌃⌥A\")"))

        // Bug #4 & verifier #2: SkillEditorSheet uses async load/switch and gates Save & Close dismiss on !isModified
        let skillEditorSheetSource = try String(contentsOf: viewsDir.appendingPathComponent("SkillEditorSheet.swift"), encoding: .utf8)
        XCTAssertTrue(skillEditorSheetSource.contains("discoverAndLoadFilesAsync()"))
        XCTAssertTrue(skillEditorSheetSource.contains("switchToFileAsync("))
        XCTAssertTrue(skillEditorSheetSource.contains("if !editorState.isModified"))

        // Bug #6 & verifier #1: NewSkillSheet invokes onCreated synchronously before dismiss; hosts present via sheet onDismiss
        let newSkillSheetSource = try String(contentsOf: viewsDir.appendingPathComponent("Sheets/NewSkillSheet.swift"), encoding: .utf8)
        let onCreatedRange = newSkillSheetSource.range(of: "onCreated?(skill)")
        let dismissRange = newSkillSheetSource.range(of: "dismiss()", range: (onCreatedRange?.upperBound ?? newSkillSheetSource.startIndex)..<newSkillSheetSource.endIndex)
        XCTAssertNotNil(onCreatedRange, "NewSkillSheet must call onCreated?(skill) synchronously")
        XCTAssertNotNil(dismissRange, "NewSkillSheet must call dismiss() after onCreated?(skill)")
        XCTAssertFalse(newSkillSheetSource.contains("Task.yield()"), "NewSkillSheet must not defer onCreated after dismiss()")

        let controlCenterSource = try String(contentsOf: viewsDir.appendingPathComponent("ControlCenterView.swift"), encoding: .utf8)
        XCTAssertTrue(controlCenterSource.contains(".sheet(isPresented: $isNewSkillPresented, onDismiss:"))

        let masterVaultSource = try String(contentsOf: viewsDir.appendingPathComponent("MasterVault/MasterVaultView.swift"), encoding: .utf8)
        XCTAssertTrue(masterVaultSource.contains(".sheet(isPresented: $showingNewSkill, onDismiss:"))
    }

    func testSkillEditorSaveFailureKeepsIsModifiedTrueToBlockDismissal() async throws {
        let skillDir = PathConstants.vaultSkillsDirectory.appendingPathComponent("writable-skill", isDirectory: true)
        try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)
        let skillMD = skillDir.appendingPathComponent("SKILL.md")
        try "# Original".write(to: skillMD, atomically: true, encoding: .utf8)

        let skill = SkillDefinition(
            id: "writable-skill",
            name: "Writable Skill",
            description: "Editable vault skill",
            path: skillDir.path,
            origin: .vault
        )
        let editor = SkillEditorState(skill: skill)
        await editor.discoverAndLoadFilesAsync()
        XCTAssertFalse(editor.isReadOnly)
        XCTAssertFalse(editor.isModified)

        // Point targetFileURL at a directory path so String.write(to:) fails deterministically
        let blockingDir = skillDir.appendingPathComponent("blocked-target", isDirectory: true)
        try fm.createDirectory(at: blockingDir, withIntermediateDirectories: true)
        editor.targetFileURL = blockingDir
        editor.content = "# Unsaved important edits"
        XCTAssertTrue(editor.isModified)

        var onSaveCalled = false
        editor.saveChanges { _ in onSaveCalled = true }

        XCTAssertFalse(onSaveCalled, "Failed save must not invoke onSave callback")
        XCTAssertTrue(editor.isModified, "Failed save must keep isModified == true so Save & Close does not dismiss")
        XCTAssertTrue(editor.statusFeedback?.hasPrefix("Error:") == true)

        // Restoring valid file path allows save to succeed and clears isModified
        editor.targetFileURL = skillMD
        editor.saveChanges { _ in onSaveCalled = true }
        XCTAssertTrue(onSaveCalled)
        XCTAssertFalse(editor.isModified)
    }
}
