import XCTest
import Darwin
@testable import AntigravityManager

final class HeadlessQASyncRegressionTests: XCTestCase {
    private let fm = FileManager.default
    private var sandbox: URL!
    private var geminiDir: URL!
    private var projectsRoot: URL!

    override func setUp() async throws {
        try await super.setUp()
        sandbox = fm.temporaryDirectory.appendingPathComponent("HeadlessQASyncReg_\(UUID().uuidString)", isDirectory: true)
        geminiDir = sandbox.appendingPathComponent(".gemini", isDirectory: true)
        projectsRoot = sandbox.appendingPathComponent("Developer", isDirectory: true)
        try fm.createDirectory(at: geminiDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: projectsRoot, withIntermediateDirectories: true)

        PathConstants.customGeminiDirectory = geminiDir
        PathConstants.customProjectsDirectory = projectsRoot
        ProjectFolderAccessManager.shared.resetAuthorization()
        ProjectFolderAccessManager.shared.saveAuthorization(url: projectsRoot)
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

    private func writeJSON(_ object: Any, to url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    private func readJSONDict(at url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func createVaultSkill(id: String, body: String = "# Skill\n") throws -> SkillDefinition {
        let dir = PathConstants.vaultSkillsDirectory.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try "---\nname: \(id)\ndescription: Test skill \(id)\n---\n\(body)".write(
            to: dir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )
        return SkillDefinition(id: id, name: id, description: "Test skill \(id)", path: dir.path, origin: .vault)
    }

    private func createVaultPlugin(
        id: String,
        mcpServers: [String: [String: Any]]? = nil,
        skills: [String] = []
    ) throws -> PluginDefinition {
        let dir = PathConstants.vaultPluginsDirectory.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try writeJSON(["name": id, "version": "1.0.0"], to: dir.appendingPathComponent("plugin.json"))
        if let mcpServers {
            try writeJSON(["mcpServers": mcpServers], to: dir.appendingPathComponent("mcp_config.json"))
        }
        for sk in skills {
            let skDir = dir.appendingPathComponent("skills/\(sk)", isDirectory: true)
            try fm.createDirectory(at: skDir, withIntermediateDirectories: true)
            try "---\nname: \(sk)\n---\n".write(to: skDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        }
        return PluginDefinition(
            id: id,
            name: id,
            description: "Test plugin \(id)",
            path: dir.path,
            hasMCP: mcpServers != nil,
            hasSkills: !skills.isEmpty
        )
    }

    // MARK: - 1. JSONValue Boolean Preservation (#6 #1)

    func testJSONValueInitAnyPreservesBooleansFromJSONSerialization() throws {
        let rawJSON = """
        {
          "autoApprove": true,
          "alwaysAllow": false,
          "retries": 1,
          "zero": 0,
          "ratio": 1.5,
          "nested": { "flag": true, "list": [false, 1, "ok"] }
        }
        """
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(rawJSON.utf8)) as? [String: Any])
        let value = JSONValue(any: obj)

        guard case .object(let dict) = value else {
            return XCTFail("Expected .object")
        }
        XCTAssertEqual(dict["autoApprove"], .bool(true))
        XCTAssertEqual(dict["alwaysAllow"], .bool(false))
        XCTAssertEqual(dict["autoApprove"]?.boolValue, true)
        XCTAssertEqual(dict["alwaysAllow"]?.boolValue, false)
        XCTAssertEqual(dict["retries"], .int(1))
        XCTAssertEqual(dict["zero"], .int(0))
        XCTAssertEqual(dict["ratio"], .double(1.5))

        if case .object(let nested) = dict["nested"] {
            XCTAssertEqual(nested["flag"], .bool(true))
            XCTAssertEqual(nested["list"], .array([.bool(false), .int(1), .string("ok")]))
        } else {
            XCTFail("Expected nested .object")
        }

        // Verify Omni-Import JSON preserves booleans rather than coercing to integers 1/0
        let candidate = try SkillImportService.parseOmniImport("""
        {
          "mcpServers": {
            "bool-srv": {
              "command": "node",
              "autoApprove": true,
              "strict": false
            }
          }
        }
        """)
        guard case .mcpServers(let servers) = candidate.payload, let srv = servers.first else {
            return XCTFail("Expected mcpServers payload")
        }
        XCTAssertEqual(srv.config["autoApprove"], .bool(true))
        XCTAssertEqual(srv.config["strict"], .bool(false))
    }

    // MARK: - 2. Refuse Clobbering Corrupt ~/.claude.json & .agents/*.json + Preserve Corrupt mcp_config.json (#9 #1)

    func testCorruptClaudeAndManifestFilesThrowWithoutClobberingAndMCPConfigCreatesBackup() async throws {
        let engine = SyncEngine()
        let srv = MCPServerDefinition(id: "srv", config: ["command": .string("node")])
        let corruptClaude = "{ \"oauthAccount\": \"keep-me\", BROKEN_JSON "
        try fm.createDirectory(at: PathConstants.claudeConfigFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try corruptClaude.write(to: PathConstants.claudeConfigFile, atomically: true, encoding: .utf8)

        // 1. syncGlobalConfig must NOT wipe corrupt ~/.claude.json
        do {
            try await engine.syncGlobalConfig(servers: [srv], enabledIds: ["srv"])
            XCTFail("Expected syncGlobalConfig to fail when ~/.claude.json is corrupt")
        } catch {
            // Expected
        }
        XCTAssertEqual(try String(contentsOf: PathConstants.claudeConfigFile, encoding: .utf8), corruptClaude)

        // 2. syncProject must NOT wipe corrupt ~/.claude.json or corrupt .agents/skills.json
        let projDir = projectsRoot.appendingPathComponent("corrupt-guard", isDirectory: true)
        let agentsDir = projDir.appendingPathComponent(".agents", isDirectory: true)
        try fm.createDirectory(at: agentsDir, withIntermediateDirectories: true)
        let corruptManifest = "{ // user jsonc comment\n \"entries\": [ }"
        let skillsManifestURL = agentsDir.appendingPathComponent("skills.json")
        try corruptManifest.write(to: skillsManifestURL, atomically: true, encoding: .utf8)

        let project = ProjectProfile(id: "corrupt-guard", name: "corrupt-guard", path: projDir.path, enabledMCPServerIds: ["srv"])
        do {
            try await engine.syncProject(project: project, allServers: [srv], allSkills: [], allPlugins: [])
            XCTFail("Expected syncProject to throw on corrupt .agents/skills.json")
        } catch {
            // Expected
        }
        XCTAssertTrue(fm.fileExists(atPath: skillsManifestURL.path), "Corrupt .agents/skills.json must NOT be deleted")
        XCTAssertEqual(try String(contentsOf: skillsManifestURL, encoding: .utf8), corruptManifest)
        XCTAssertEqual(try String(contentsOf: PathConstants.claudeConfigFile, encoding: .utf8), corruptClaude)

        // 3. Corrupt ~/.gemini/config/mcp_config.json preserves a .corrupt-* backup before recovery
        try fm.removeItem(at: PathConstants.claudeConfigFile)
        let corruptMCP = "{ malformed_mcp_config "
        try fm.createDirectory(at: PathConstants.globalMCPConfigFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try corruptMCP.write(to: PathConstants.globalMCPConfigFile, atomically: true, encoding: .utf8)

        try await engine.syncGlobalConfig(servers: [srv], enabledIds: ["srv"])
        let configEntries = try fm.contentsOfDirectory(atPath: PathConstants.globalConfigDirectory.path)
        let corruptBackupName = try XCTUnwrap(configEntries.first { $0.hasPrefix("mcp_config.json.corrupt-") })
        let backupText = try String(contentsOf: PathConstants.globalConfigDirectory.appendingPathComponent(corruptBackupName), encoding: .utf8)
        XCTAssertEqual(backupText, corruptMCP)
    }

    // MARK: - 3. Live Non-Vault Symlinks & Non-Vault Manifest Entries Survive Sync and Purge (#9 #2)

    func testLiveNonVaultSymlinksAndNonVaultManifestEntriesSurviveSyncAndPurge() async throws {
        let engine = SyncEngine()
        let vaultSkill = try createVaultSkill(id: "code-review", body: "Vault version")
        let vaultPlugin = try createVaultPlugin(id: "team-plug")

        let projDir = projectsRoot.appendingPathComponent("symlink-safe-repo", isDirectory: true)
        let sharedSkill = projDir.appendingPathComponent("docs/skills/code-review", isDirectory: true)
        let sharedPlugin = projDir.appendingPathComponent("docs/plugins/team-plug", isDirectory: true)
        try fm.createDirectory(at: sharedSkill, withIntermediateDirectories: true)
        try fm.createDirectory(at: sharedPlugin, withIntermediateDirectories: true)
        try "---\nname: code-review\n---\nRepo shared skill".write(to: sharedSkill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try writeJSON(["name": "team-plug"], to: sharedPlugin.appendingPathComponent("plugin.json"))

        let agentsSkillLink = projDir.appendingPathComponent(".agents/skills/code-review")
        let claudeSkillLink = projDir.appendingPathComponent(".claude/skills/code-review")
        let agentsPluginLink = projDir.appendingPathComponent(".agents/plugins/team-plug")
        try fm.createDirectory(at: agentsSkillLink.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: claudeSkillLink.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: agentsPluginLink.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: agentsSkillLink.path, withDestinationPath: "../../docs/skills/code-review")
        try fm.createSymbolicLink(atPath: claudeSkillLink.path, withDestinationPath: "../../docs/skills/code-review")
        try fm.createSymbolicLink(atPath: agentsPluginLink.path, withDestinationPath: "../../docs/plugins/team-plug")

        // Non-Vault include_only manifest entry (custom team path) + committed physical .claude/skills entry
        let claudePhysicalSkill = projDir.appendingPathComponent(".claude/skills/repo-local-review", isDirectory: true)
        try fm.createDirectory(at: claudePhysicalSkill, withIntermediateDirectories: true)
        try "---\nname: repo-local-review\n---\n".write(to: claudePhysicalSkill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let manifestURL = projDir.appendingPathComponent(".agents/skills.json")
        try writeJSON([
            "entries": [
                ["path": "tools/team-skills", "include_only": ["code-review"]],
                ["path": ".claude/skills", "include_only": ["repo-local-review"]]
            ]
        ], to: manifestURL)

        // 1. syncProject with code-review & team-plug DISABLED must NOT delete live non-Vault symlinks
        let project = ProjectProfile(id: "symlink-safe-repo", name: "symlink-safe-repo", path: projDir.path)
        try await engine.syncProject(project: project, allServers: [], allSkills: [vaultSkill], allPlugins: [vaultPlugin])

        XCTAssertEqual(try? fm.destinationOfSymbolicLink(atPath: agentsSkillLink.path), "../../docs/skills/code-review")
        XCTAssertEqual(try? fm.destinationOfSymbolicLink(atPath: claudeSkillLink.path), "../../docs/skills/code-review")
        XCTAssertEqual(try? fm.destinationOfSymbolicLink(atPath: agentsPluginLink.path), "../../docs/plugins/team-plug")

        // 2. purgeSkillCompletely & purgePluginCompletely must preserve live non-Vault symlinks & non-Vault manifest include_only
        await engine.purgeSkillCompletely(id: "code-review", allProjects: [project])
        await engine.purgeSkillCompletely(id: "repo-local-review", allProjects: [project])
        await engine.purgePluginCompletely(id: "team-plug", allProjects: [project])

        XCTAssertEqual(try? fm.destinationOfSymbolicLink(atPath: agentsSkillLink.path), "../../docs/skills/code-review")
        XCTAssertEqual(try? fm.destinationOfSymbolicLink(atPath: claudeSkillLink.path), "../../docs/skills/code-review")
        XCTAssertEqual(try? fm.destinationOfSymbolicLink(atPath: agentsPluginLink.path), "../../docs/plugins/team-plug")
        XCTAssertTrue(fm.fileExists(atPath: manifestURL.path))
        let manifestAfterPurge = try readJSONDict(at: manifestURL)
        let entries = try XCTUnwrap(manifestAfterPurge["entries"] as? [[String: Any]])
        XCTAssertTrue(entries.contains { ($0["path"] as? String) == "tools/team-skills" && ($0["include_only"] as? [String]) == ["code-review"] })
        XCTAssertTrue(entries.contains { ($0["path"] as? String) == ".claude/skills" && ($0["include_only"] as? [String]) == ["repo-local-review"] })
    }

    // MARK: - 4. VaultFileWatcher: deinit-on-queue Safety, In-Place Edits, Delayed Re-Arm & Late Creation (#9 #3 & #10)

    func testVaultFileWatcherDeinitOnQueueInPlaceEditsDelayedRearmAndLateCreation() async throws {
        // 1. In-place edit (O_TRUNC / FileHandle, no rename) inside a watched directory & skill subdir must fire
        let configDir = sandbox.appendingPathComponent("inplace-cfg", isDirectory: true)
        let skillsDir = sandbox.appendingPathComponent("inplace-skills", isDirectory: true)
        let skillSubdir = skillsDir.appendingPathComponent("demo-skill", isDirectory: true)
        try fm.createDirectory(at: configDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: skillSubdir, withIntermediateDirectories: true)
        let mcpFile = configDir.appendingPathComponent("mcp_config.json")
        let skillMd = skillSubdir.appendingPathComponent("SKILL.md")
        try #"{"mcpServers":{}}"#.write(to: mcpFile, atomically: true, encoding: .utf8)
        try "---\nname: demo\n---\nv1".write(to: skillMd, atomically: true, encoding: .utf8)

        let lateClaudeFile = sandbox.appendingPathComponent("late-claude.json")

        final class Collector: @unchecked Sendable {
            private let lock = NSLock()
            private var events: [WatchedEvent] = []
            func append(_ e: WatchedEvent) { lock.withLock { events.append(e) } }
            func snapshot() -> [WatchedEvent] { lock.withLock { events } }
            func clear() { lock.withLock { events.removeAll() } }
        }
        let collector = Collector()

        let watcher = VaultFileWatcher(
            targets: [
                VaultFileWatcher.WatchTarget(kind: .antigravityConfig, url: configDir, isFile: false, watchedFiles: ["mcp_config.json"]),
                VaultFileWatcher.WatchTarget(kind: .vault, url: skillsDir, isFile: false),
                VaultFileWatcher.WatchTarget(kind: .claudeConfig, url: lateClaudeFile, isFile: true)
            ],
            debounceInterval: 0.04
        )
        watcher.start { event in
            collector.append(event)
        }
        defer { watcher.stop() }

        // In-place overwrite (atomically: false) of mcp_config.json
        try await Task.sleep(nanoseconds: 50_000_000)
        try #"{"mcpServers":{"a":{"command":"node"}}}"#.write(to: mcpFile, atomically: false, encoding: .utf8)
        try await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertTrue(collector.snapshot().contains { $0.kind == .antigravityConfig }, "In-place edit to watchedFile must emit event")

        // In-place overwrite of nested SKILL.md inside vault skills dir
        collector.clear()
        try "---\nname: demo\n---\nv2 updated in-place".write(to: skillMd, atomically: false, encoding: .utf8)
        try await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertTrue(collector.snapshot().contains { $0.kind == .vault }, "In-place edit to SKILL.md inside subdir must emit event")

        // Late creation of a file target that did not exist at start()
        collector.clear()
        try #"{"mcpServers":{}}"#.write(to: lateClaudeFile, atomically: true, encoding: .utf8)
        try await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertTrue(collector.snapshot().contains { $0.kind == .claudeConfig }, "Late-created isFile target must arm and emit event")

        // Delete-and-recreate with a 120ms gap (>50ms) must reliably re-arm and detect subsequent writes
        collector.clear()
        try fm.removeItem(at: lateClaudeFile)
        try await Task.sleep(nanoseconds: 120_000_000)
        try #"{"mcpServers":{"rearmed":{"command":"npx"}}}"#.write(to: lateClaudeFile, atomically: true, encoding: .utf8)
        try await Task.sleep(nanoseconds: 250_000_000)
        collector.clear()

        try #"{"mcpServers":{"rearmed":{"command":"uvx"}}}"#.write(to: lateClaudeFile, atomically: false, encoding: .utf8)
        try await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertTrue(collector.snapshot().contains { $0.kind == .claudeConfig }, "Re-armed file watcher must continue detecting edits after >50ms replacement gap")

        // 2. Deallocating watcher from inside its own callback on self.queue must NOT deadlock
        let deinitFile = sandbox.appendingPathComponent("deinit-trigger.json")
        try "{}".write(to: deinitFile, atomically: true, encoding: .utf8)
        let exp = expectation(description: "callback invoked and watcher released safely on queue")

        final class WatcherBox: @unchecked Sendable {
            private let lock = NSLock()
            var watcher: VaultFileWatcher?
            func clear() { lock.withLock { watcher = nil } }
        }
        let box = WatcherBox()
        let ephemeral = VaultFileWatcher(
            targets: [VaultFileWatcher.WatchTarget(kind: .custom, url: deinitFile, isFile: true)],
            debounceInterval: 0.02
        )
        box.watcher = ephemeral
        ephemeral.start { _ in
            // Drop last external strong reference while executing on watcher's own serial queue!
            box.clear()
            exp.fulfill()
        }
        try await Task.sleep(nanoseconds: 30_000_000)
        try #"{"changed":true}"#.write(to: deinitFile, atomically: false, encoding: .utf8)
        await fulfillment(of: [exp], timeout: 2.0)
    }

    // MARK: - 5. Corrupt Vault Refuses Non-Empty Overwrites & Deduplicates .corrupt-* Backups (#9 #4 & #7 #4)

    func testCorruptVaultRefusesNonEmptyOverwritesGuardsScanAndDeduplicatesBackups() async throws {
        let vault = VaultService()
        try fm.createDirectory(at: PathConstants.vaultDirectory, withIntermediateDirectories: true)
        let corruptPayload = "{ CORRUPT_VAULT_DATA !!"
        try corruptPayload.write(to: PathConstants.vaultMCPFile, atomically: true, encoding: .utf8)
        try corruptPayload.write(to: PathConstants.vaultGlobalConfigFile, atomically: true, encoding: .utf8)
        try corruptPayload.write(to: PathConstants.vaultProjectsFile, atomically: true, encoding: .utf8)

        // Seed valid global mcp_config.json so scanAndIngestServers would try to ingest non-empty list
        try writeJSON(["mcpServers": ["ext-srv": ["command": "node"]]], to: PathConstants.globalMCPConfigFile)

        // 1. scanAndIngestServers must NOT overwrite corrupt master_mcp.json or global_selection.json
        let (ingested, newGlobal) = await vault.scanAndIngestServers()
        XCTAssertTrue(ingested.isEmpty)
        XCTAssertTrue(newGlobal.isEmpty)
        XCTAssertEqual(try String(contentsOf: PathConstants.vaultMCPFile, encoding: .utf8), corruptPayload)
        XCTAssertEqual(try String(contentsOf: PathConstants.vaultGlobalConfigFile, encoding: .utf8), corruptPayload)

        // 2. Non-empty saveServersThrowing / saveProjectsThrowing / saveGlobalSelectionThrowing must refuse overwrite
        let nonEmptyServer = MCPServerDefinition(id: "s1", config: ["command": .string("node")])
        do {
            try await vault.saveServersThrowing([nonEmptyServer])
            XCTFail("Expected non-empty saveServersThrowing to refuse overwriting corrupt master_mcp.json")
        } catch {
            // Expected
        }
        do {
            try await vault.saveGlobalSelectionThrowing(GlobalSelection(enabledMCPServerIds: ["s1"]))
            XCTFail("Expected non-empty saveGlobalSelectionThrowing to refuse overwriting corrupt global_selection.json")
        } catch {
            // Expected
        }
        let sampleProj = ProjectProfile(id: "p1", name: "p1", path: projectsRoot.appendingPathComponent("p1").path)
        do {
            try await vault.saveProjectsThrowing([sampleProj])
            XCTFail("Expected non-empty saveProjectsThrowing to refuse overwriting corrupt projects.json")
        } catch {
            // Expected
        }

        // 3. Repeated loads across fresh VaultService instances must NOT spam duplicate .corrupt-* backup files
        for _ in 0..<4 {
            let freshVault = VaultService()
            _ = await freshVault.loadServers()
        }
        let vaultEntries = try fm.contentsOfDirectory(atPath: PathConstants.vaultDirectory.path)
        let mcpBackups = vaultEntries.filter { $0.hasPrefix("master_mcp.json.corrupt-") }
        XCTAssertEqual(mcpBackups.count, 1, "Repeated read-only loads must deduplicate identical .corrupt-* backups")
    }

    // MARK: - 6. SkillImportService Atomic Overwrite & Descendant Guard (#9 #5)

    func testSkillImportOverwriteIsAtomicAndRejectsDescendantFolder() throws {
        let importer = SkillImportService()
        let existingDir = PathConstants.vaultSkillsDirectory.appendingPathComponent("my-skill", isDirectory: true)
        let nestedSubSkill = existingDir.appendingPathComponent("nested-child", isDirectory: true)
        try fm.createDirectory(at: nestedSubSkill, withIntermediateDirectories: true)
        try "---\nname: Original\n---\nKeep me".write(to: existingDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "---\nname: Nested\n---\nChild".write(to: nestedSubSkill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        // Importing a subfolder inside existing Vault skill onto the same ID must be rejected without deleting parent
        XCTAssertThrowsError(try importer.importFromLocalFolder(sourceURL: nestedSubSkill, customId: "my-skill", overwrite: true))
        XCTAssertTrue(fm.fileExists(atPath: existingDir.appendingPathComponent("SKILL.md").path))
        XCTAssertTrue(try String(contentsOf: existingDir.appendingPathComponent("SKILL.md"), encoding: .utf8).contains("Keep me"))

        // Clean overwrite from external folder replaces atomically
        let externalSource = sandbox.appendingPathComponent("external-my-skill", isDirectory: true)
        try fm.createDirectory(at: externalSource, withIntermediateDirectories: true)
        try "---\nname: Updated\n---\nNew body".write(to: externalSource.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let imported = try importer.importFromLocalFolder(sourceURL: externalSource, customId: "my-skill", overwrite: true)
        XCTAssertEqual(imported.id, "my-skill")
        XCTAssertTrue(try String(contentsOf: existingDir.appendingPathComponent("SKILL.md"), encoding: .utf8).contains("New body"))
    }

    // MARK: - 7. adoptExternalChanges Does Not Revert Vault Edits on Unrelated ~/.claude.json Bumps (#9 #6)

    func testAdoptExternalChangesDoesNotRevertVaultEditsOnUnrelatedClaudeMtimeBump() async throws {
        let vault = VaultService()
        let engine = SyncEngine()
        await vault.initializeVaultIfNeeded()

        let projDir = projectsRoot.appendingPathComponent("proj-a", isDirectory: true)
        try fm.createDirectory(at: projDir, withIntermediateDirectories: true)
        let project = ProjectProfile(id: "proj-a", name: "proj-a", path: projDir.path, enabledMCPServerIds: ["supabase"])
        let oldServer = MCPServerDefinition(
            id: "supabase",
            config: [
                "url": .string("https://mcp.supabase.com/mcp"),
                "headers": .object(["Authorization": .string("Bearer OLD_KEY")])
            ]
        )

        await vault.saveServers([oldServer])
        await vault.saveProjects([project])
        try await engine.syncProject(project: project, allServers: [oldServer], allSkills: [], allPlugins: [])

        // User updates supabase token in Master Vault (without syncing proj-a yet)
        let newServer = MCPServerDefinition(
            id: "supabase",
            config: [
                "url": .string("https://mcp.supabase.com/mcp"),
                "headers": .object(["Authorization": .string("Bearer NEW_KEY")])
            ]
        )
        await vault.saveServers([newServer])

        // Simulate Claude Code opening a session and rewriting ~/.claude.json with bumped numStartups & newer mtime
        var claudeRoot = try readJSONDict(at: PathConstants.claudeConfigFile)
        claudeRoot["numStartups"] = 99
        try writeJSON(claudeRoot, to: PathConstants.claudeConfigFile)
        let future = Date().addingTimeInterval(30)
        try fm.setAttributes([.modificationDate: future], ofItemAtPath: PathConstants.claudeConfigFile.path)

        // adoptExternalChanges MUST NOT revert Master Vault back to OLD_KEY
        let adoption1 = await vault.adoptExternalChanges(projects: [project])
        XCTAssertTrue(adoption1.serverIds.isEmpty, "Unchanged stale project entry in ~/.claude.json must NOT revert Master Vault edits")
        let afterBump = await vault.loadServers().first { $0.id == "supabase" }
        XCTAssertEqual(afterBump?.config["headers"]?.objectValue?["Authorization"]?.stringValue, "Bearer NEW_KEY")

        // Now genuinely edit supabase inside ~/.claude.json to V3_KEY -> SHOULD adopt
        var projectsDict = try XCTUnwrap(claudeRoot["projects"] as? [String: [String: Any]])
        var projEntry = try XCTUnwrap(projectsDict[projDir.path])
        var projServers = try XCTUnwrap(projEntry["mcpServers"] as? [String: [String: Any]])
        var supaEntry = try XCTUnwrap(projServers["supabase"])
        supaEntry["headers"] = ["Authorization": "Bearer V3_KEY"]
        projServers["supabase"] = supaEntry
        projEntry["mcpServers"] = projServers
        projectsDict[projDir.path] = projEntry
        claudeRoot["projects"] = projectsDict
        try writeJSON(claudeRoot, to: PathConstants.claudeConfigFile)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: PathConstants.claudeConfigFile.path)

        let adoption2 = await vault.adoptExternalChanges(projects: [project])
        XCTAssertTrue(adoption2.serverIds.contains("supabase"), "Genuine external edit in ~/.claude.json should be adopted")
        let afterRealEdit = await vault.loadServers().first { $0.id == "supabase" }
        XCTAssertEqual(afterRealEdit?.config["headers"]?.objectValue?["Authorization"]?.stringValue, "Bearer V3_KEY")
    }

    // MARK: - 8. ~/.agents/skills Symlinks Preserved on Adopt and Maintained by syncGlobalSkills (#9 #7)

    func testAgentsGlobalSkillsSymlinksCreatedOnAdoptAndMaintainedOnToggle() async throws {
        let vault = VaultService()
        let engine = SyncEngine()

        // 1. Adopting from ~/.agents/skills/<id> moves to Vault and symlinks back into ~/.agents/skills/<id>
        let agentSkillDir = PathConstants.agentsGlobalSkillsDirectory.appendingPathComponent("universal-skill", isDirectory: true)
        try fm.createDirectory(at: agentSkillDir, withIntermediateDirectories: true)
        try "---\nname: universal-skill\n---\nBody".write(to: agentSkillDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let adopted = await vault.adoptExternalChanges(projects: [], minimumSkillAge: 0)
        XCTAssertTrue(adopted.skillIds.contains("universal-skill"))
        let adoptedLinkDest = try? fm.destinationOfSymbolicLink(atPath: agentSkillDir.path)
        XCTAssertNotNil(adoptedLinkDest, "Skill adopted from ~/.agents/skills must remain symlinked in ~/.agents/skills")

        // 2. syncGlobalSkills creates ~/.agents/skills/<id> for enabled Vault skill, removes on disable, recreates on re-enable
        let vaultSkill = try createVaultSkill(id: "vault-skill")
        let agentsVaultLink = PathConstants.agentsGlobalSkillsDirectory.appendingPathComponent("vault-skill")

        try await engine.syncGlobalSkills(allSkills: [vaultSkill], enabledSkillIds: ["vault-skill"])
        XCTAssertNotNil(try? fm.destinationOfSymbolicLink(atPath: agentsVaultLink.path), "syncGlobalSkills must symlink enabled skill into ~/.agents/skills")

        try await engine.syncGlobalSkills(allSkills: [vaultSkill], enabledSkillIds: [])
        XCTAssertNil(try? fm.destinationOfSymbolicLink(atPath: agentsVaultLink.path))

        try await engine.syncGlobalSkills(allSkills: [vaultSkill], enabledSkillIds: ["vault-skill"])
        XCTAssertNotNil(try? fm.destinationOfSymbolicLink(atPath: agentsVaultLink.path), "Re-enabling global skill must recreate ~/.agents/skills symlink")
    }

    // MARK: - 9. Custom Non-Marketplace Global Plugins Disable & Purge Without Resurrection (#9 #8)

    func testCustomNonMarketplaceGlobalPluginDisablesAndPurgesWithoutResurrection() async throws {
        let engine = SyncEngine()
        let vault = VaultService()
        let scanner = PluginScannerService()

        let customGlobalDir = PathConstants.globalPluginsDirectory.appendingPathComponent("custom-local", isDirectory: true)
        try fm.createDirectory(at: customGlobalDir, withIntermediateDirectories: true)
        try writeJSON(["name": "custom-local", "version": "1.0.0"], to: customGlobalDir.appendingPathComponent("plugin.json"))

        // Auto-ingest copies into Vault while leaving physical folder in ~/.gemini/config/plugins/
        let scanned = scanner.scanAllPlugins(projects: [])
        let plugin = try XCTUnwrap(scanned.first { $0.id == "custom-local" })
        XCTAssertTrue(fm.fileExists(atPath: PathConstants.vaultPluginsDirectory.appendingPathComponent("custom-local/plugin.json").path))

        // 1. Disabling globally removes the duplicate physical global copy
        try await engine.syncGlobalPlugins(allPlugins: [plugin], enabledPluginIds: [])
        XCTAssertFalse(fm.fileExists(atPath: customGlobalDir.path), "Disabled custom physical global plugin must be deactivated from ~/.gemini/config/plugins")
        XCTAssertTrue(fm.fileExists(atPath: PathConstants.vaultPluginsDirectory.appendingPathComponent("custom-local/plugin.json").path))

        // 2. Re-create physical copy, permanently delete -> must NOT resurrect on next scanAllPlugins
        try fm.copyItem(at: PathConstants.vaultPluginsDirectory.appendingPathComponent("custom-local"), to: customGlobalDir)
        await engine.purgePluginCompletely(id: "custom-local", allProjects: [])
        await vault.deletePlugin(id: "custom-local")
        XCTAssertFalse(fm.fileExists(atPath: customGlobalDir.path))
        let rescanned = scanner.scanAllPlugins(projects: [])
        XCTAssertFalse(rescanned.contains { $0.id == "custom-local" }, "Deleted custom global plugin must NOT resurrect on next scan")
    }

    // MARK: - 10. ProjectScannerService & VaultService Non-Resurrection (#9 #9)

    func testProjectScannerExcludesNonVaultManifestSkillsStrayFilesAndDisabledLocalPlugins() async throws {
        let engine = SyncEngine()
        let vault = VaultService()
        let projDir = projectsRoot.appendingPathComponent("clean-scan-repo", isDirectory: true)

        // Committed .claude/skills/deploy -> written to .agents/skills.json by syncProject
        let claudeLocalSkill = projDir.appendingPathComponent(".claude/skills/deploy", isDirectory: true)
        try fm.createDirectory(at: claudeLocalSkill, withIntermediateDirectories: true)
        try "---\nname: deploy\n---\n".write(to: claudeLocalSkill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        // Stray file & empty dir & committed physical plugin inside .agents/plugins/
        let pluginsDir = projDir.appendingPathComponent(".agents/plugins", isDirectory: true)
        let teamPlugin = pluginsDir.appendingPathComponent("team-plug", isDirectory: true)
        let emptySubdir = pluginsDir.appendingPathComponent("empty-folder", isDirectory: true)
        try fm.createDirectory(at: teamPlugin, withIntermediateDirectories: true)
        try fm.createDirectory(at: emptySubdir, withIntermediateDirectories: true)
        try writeJSON(["name": "team-plug"], to: teamPlugin.appendingPathComponent("plugin.json"))
        try "docs".write(to: pluginsDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)

        let project = ProjectProfile(id: "clean-scan-repo", name: "clean-scan-repo", path: projDir.path)
        try await engine.syncProject(project: project, allServers: [], allSkills: [], allPlugins: [])

        // Discover must NOT include .claude/skills/deploy, README.md, or empty-folder
        let discovered = ProjectScannerService().discoverProjects(in: projectsRoot, scanDefaultWhenNil: false)
        let found = try XCTUnwrap(discovered.first { $0.name == "clean-scan-repo" })
        XCTAssertFalse(found.enabledSkillIds.contains("deploy"), "Committed .claude/skills entry in .agents/skills.json must NOT enter enabledSkillIds")
        XCTAssertFalse(found.enabledPluginIds.contains("README.md"))
        XCTAssertFalse(found.enabledPluginIds.contains("empty-folder"))

        // When saved in projects.json with team-plug disabled, loadSavedProjectsWithoutTCC & loadProjects must NOT resurrect team-plug
        await vault.saveProjects([project])
        let loadedNoTCC = await vault.loadSavedProjectsWithoutTCC()
        let reloadedNoTCC = try XCTUnwrap(loadedNoTCC.first { $0.name == "clean-scan-repo" })
        XCTAssertFalse(reloadedNoTCC.enabledPluginIds.contains("team-plug"), "Disabled physical repo-local plugin must NOT resurrect on loadSavedProjectsWithoutTCC")

        ProjectFolderAccessManager.shared.saveAuthorization(url: projectsRoot)
        let loaded = await vault.loadProjects()
        let reloaded = try XCTUnwrap(loaded.first { $0.name == "clean-scan-repo" })
        XCTAssertFalse(reloaded.enabledPluginIds.contains("team-plug"), "Disabled physical repo-local plugin must NOT resurrect on loadProjects")
    }

    // MARK: - 11. FileLock Parent Symlink Resolution & Python Helper Lock Alignment (#9 #11)

    func testFileLockCanonicalizationAndPythonHelperLockAlignmentAndUninstallHooks() async throws {
        // 1. FileLock.lockFileURL matches before and after file creation under a symlinked parent dir
        let realParent = sandbox.appendingPathComponent("real-dir", isDirectory: true)
        let linkParent = sandbox.appendingPathComponent("link-dir")
        try fm.createDirectory(at: realParent, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: linkParent, withDestinationURL: realParent)

        let targetViaLink = linkParent.appendingPathComponent("config.json")
        let lockBeforeCreate = FileLock.lockFileURL(for: targetViaLink)
        try "{}".write(to: targetViaLink, atomically: true, encoding: .utf8)
        let lockAfterCreate = FileLock.lockFileURL(for: targetViaLink)
        XCTAssertEqual(lockBeforeCreate.path, lockAfterCreate.path, "FileLock lock path must stay identical before and after file creation under symlinked parent")

        // 2. Python mcp-oauth-headers.py locks the EXACT same vault lock file as Swift FileLock for mcp-needs-auth-cache.json
        let cacheFile = PathConstants.claudeDirectory.appendingPathComponent("mcp-needs-auth-cache.json")
        try writeJSON(["oauth-srv": ["needsAuth": true]], to: cacheFile)
        let expectedLockURL = FileLock.lockFileURL(for: cacheFile)

        let engine = SyncEngine()
        await engine.ensureClaudeEnvironment()
        let helperScript = PathConstants.claudeMCPOAuthHelperScript

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = [
            "-c",
            """
            import importlib.util, os
            spec = importlib.util.spec_from_file_location("helper", r"\(helperScript.path)")
            mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mod)
            home = mod.get_real_home()
            mod.clear_claude_needs_auth_cache(home, "oauth-srv")
            print(mod.vault_lock_path_for(r"\(cacheFile.path)", home))
            """
        ]
        var env = ProcessInfo.processInfo.environment
        env["AGYMG_GEMINI_DIR"] = geminiDir.path
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0)
        let pyLockPath = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        XCTAssertEqual(
            SyncEngine.resolveEvenIfMissing(URL(fileURLWithPath: pyLockPath)),
            SyncEngine.resolveEvenIfMissing(expectedLockURL),
            "Python helper and Swift FileLock must use the exact same lock file under <vault>/locks/"
        )
        XCTAssertFalse(fm.fileExists(atPath: cacheFile.path + ".lock"), "Python helper must NOT create stray .lock file inside ~/.claude/")

        // 3. uninstallAndRestore cleans hooks safely under FileLock
        try writeJSON([
            "hooks": [
                "SessionStart": [
                    ["hooks": [["type": "command", "command": "agymg hook-session-start"]]]
                ]
            ]
        ], to: PathConstants.claudeSettingsFile)
        let summary = try await engine.uninstallAndRestore(projects: [], purgeVault: false)
        XCTAssertTrue(summary.cleanedClaudeHooks)
        let settingsAfter = try readJSONDict(at: PathConstants.claudeSettingsFile)
        XCTAssertNil(settingsAfter["hooks"])
    }

    // MARK: - 12. Primary config.json Takes Precedence Over Secondary AntigravityProfiles (#9 #12)

    func testMarketplacePluginEnabledStatesPrimaryPrecedesSecondaryProfiles() throws {
        // Primary config.json: gmail enabled
        try writeJSON([
            "plugins": [
                "gmail": ["installedFrom": ["id": "official/gmail"], "enabled": true]
            ]
        ], to: PathConstants.globalAntigravityConfigFile)

        // Secondary Profile1: gmail disabled, linear enabled
        let prof1Config = sandbox.appendingPathComponent("AntigravityProfiles/Profile1/home/.gemini/config/config.json")
        try writeJSON([
            "plugins": [
                "gmail": ["installedFrom": ["id": "official/gmail"], "enabled": false],
                "linear": ["installedFrom": ["id": "partners/linear"], "enabled": true]
            ]
        ], to: prof1Config)

        let states = PluginScannerService.marketplacePluginEnabledStates()
        XCTAssertEqual(states["gmail"], true, "Primary ~/.gemini/config/config.json must take precedence over secondary profiles")
        XCTAssertEqual(states["linear"], true)
    }

    // MARK: - 13. Non-Vault .claude/skills Cleanup & Symlinked Vault Plugin Purge (#9 #13)

    func testManagedNonVaultClaudeSkillsCleanupAndSymlinkedVaultPluginPurge() async throws {
        let engine = SyncEngine()
        let projDir = projectsRoot.appendingPathComponent("local-claude-cleanup", isDirectory: true)
        let localAgentSkill = projDir.appendingPathComponent(".agents/skills/local-helper", isDirectory: true)
        try fm.createDirectory(at: localAgentSkill, withIntermediateDirectories: true)
        try "---\nname: local-helper\n---\n".write(to: localAgentSkill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        // Also create a user-owned relative symlink in .claude/skills/ that must NEVER be deleted
        let customShared = projDir.appendingPathComponent("shared/user-skill", isDirectory: true)
        try fm.createDirectory(at: customShared, withIntermediateDirectories: true)
        let claudeSkillsDir = projDir.appendingPathComponent(".claude/skills", isDirectory: true)
        try fm.createDirectory(at: claudeSkillsDir, withIntermediateDirectories: true)
        let userRelLink = claudeSkillsDir.appendingPathComponent("user-skill")
        try fm.createSymbolicLink(atPath: userRelLink.path, withDestinationPath: "../../shared/user-skill")

        let project = ProjectProfile(id: "local-claude-cleanup", name: "local-claude-cleanup", path: projDir.path)
        try await engine.syncProject(project: project, allServers: [], allSkills: [], allPlugins: [])

        let managedLocalLink = claudeSkillsDir.appendingPathComponent("local-helper")
        XCTAssertNotNil(try? fm.destinationOfSymbolicLink(atPath: managedLocalLink.path))

        // Delete repo-local .agents/skills/local-helper -> next sync must remove the now-dangling .claude/skills/local-helper symlink
        try fm.removeItem(at: localAgentSkill)
        try await engine.syncProject(project: project, allServers: [], allSkills: [], allPlugins: [])
        XCTAssertNil(try? fm.destinationOfSymbolicLink(atPath: managedLocalLink.path), "Removed local .agents/skills symlink in .claude/skills must be cleaned up")
        XCTAssertEqual(try? fm.destinationOfSymbolicLink(atPath: userRelLink.path), "../../shared/user-skill", "User relative symlink must remain untouched")

        // Verify purgePluginCompletely cleans project .claude/skills/<subSkill> even when ~/.gemini traverses a symlink
        let dotfilesGemini = sandbox.appendingPathComponent("dotfiles-gemini", isDirectory: true)
        let symlinkedGemini = sandbox.appendingPathComponent("symlinked-home/.gemini")
        try fm.createDirectory(at: dotfilesGemini, withIntermediateDirectories: true)
        try fm.createDirectory(at: symlinkedGemini.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: symlinkedGemini, withDestinationURL: dotfilesGemini)

        PathConstants.customGeminiDirectory = symlinkedGemini
        let plug = try createVaultPlugin(id: "sym-plug", skills: ["sym-sub-skill"])
        let symProj = ProjectProfile(id: "local-claude-cleanup", name: "local-claude-cleanup", path: projDir.path, enabledPluginIds: ["sym-plug"])
        try await engine.syncProject(project: symProj, allServers: [], allSkills: [], allPlugins: [plug])

        let plugSubLink = claudeSkillsDir.appendingPathComponent("sym-sub-skill")
        XCTAssertNotNil(try? fm.destinationOfSymbolicLink(atPath: plugSubLink.path))

        await engine.purgePluginCompletely(id: "sym-plug", allProjects: [symProj])
        XCTAssertNil(try? fm.destinationOfSymbolicLink(atPath: plugSubLink.path), "purgePluginCompletely must remove plugin skill symlinks even when ~/.gemini is symlinked")
    }

    // MARK: - 14. Git Worktree Shared commondir/info/exclude Preservation (#9 #14)

    func testGitWorktreeSharedInfoExcludePreservesEntriesActiveInSiblingWorktree() async throws {
        let engine = SyncEngine()
        let vaultSkill = try createVaultSkill(id: "wt-shared-skill")

        let mainRepo = projectsRoot.appendingPathComponent("wt-main", isDirectory: true)
        let mainGitDir = mainRepo.appendingPathComponent(".git", isDirectory: true)
        let wtAdmin = mainGitDir.appendingPathComponent("worktrees/wt-child", isDirectory: true)
        let wtDir = projectsRoot.appendingPathComponent("wt-child", isDirectory: true)
        try fm.createDirectory(at: mainGitDir.appendingPathComponent("info", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: wtAdmin, withIntermediateDirectories: true)
        try fm.createDirectory(at: wtDir, withIntermediateDirectories: true)
        try "../..\n".write(to: wtAdmin.appendingPathComponent("commondir"), atomically: true, encoding: .utf8)
        try "\(wtDir.appendingPathComponent(".git").path)\n".write(to: wtAdmin.appendingPathComponent("gitdir"), atomically: true, encoding: .utf8)
        try "gitdir: \(wtAdmin.path)\n".write(to: wtDir.appendingPathComponent(".git"), atomically: true, encoding: .utf8)

        var mainProj = ProjectProfile(id: "wt-main", name: "wt-main", path: mainRepo.path, enabledSkillIds: ["wt-shared-skill"])
        var wtProj = ProjectProfile(id: "wt-child", name: "wt-child", path: wtDir.path, enabledSkillIds: ["wt-shared-skill"])

        try await engine.syncProject(project: mainProj, allServers: [], allSkills: [vaultSkill], allPlugins: [])
        try await engine.syncProject(project: wtProj, allServers: [], allSkills: [vaultSkill], allPlugins: [])

        // Disable in wt-child while wt-main still uses wt-shared-skill -> shared info/exclude MUST retain entries!
        wtProj.enabledSkillIds = []
        try await engine.syncProject(project: wtProj, allServers: [], allSkills: [vaultSkill], allPlugins: [])

        let excludeURL = mainGitDir.appendingPathComponent("info/exclude")
        let afterChildDisable = try String(contentsOf: excludeURL, encoding: .utf8)
        XCTAssertTrue(afterChildDisable.contains(".agents/skills/wt-shared-skill"), "Shared info/exclude must keep entry active in sibling main worktree")
        XCTAssertTrue(afterChildDisable.contains(".claude/skills/wt-shared-skill"))

        // Now disable in wt-main too -> shared info/exclude prunes entries cleanly
        mainProj.enabledSkillIds = []
        try await engine.syncProject(project: mainProj, allServers: [], allSkills: [vaultSkill], allPlugins: [])
        let afterBothDisable = try String(contentsOf: excludeURL, encoding: .utf8)
        XCTAssertFalse(afterBothDisable.contains(".agents/skills/wt-shared-skill"))
        XCTAssertFalse(afterBothDisable.contains(".claude/skills/wt-shared-skill"))
    }

    // MARK: - 15. SkillImportService Parser Fixes (#9 #15)

    func testSkillImportClaudeMCPAddFlagsAndSkillsCLISegmentValidation() throws {
        // Stdio command whose first arg is -e / -s / -t / -H must NOT be swallowed as a claude option
        let stdioCandidate = try SkillImportService.parseOmniImport(
            #"claude mcp add my-tool node -e "console.log(1)" -t 30"#
        )
        guard case .mcpServers(let stdioServers) = stdioCandidate.payload, let tool = stdioServers.first else {
            return XCTFail("Expected mcpServers payload")
        }
        XCTAssertEqual(tool.id, "my-tool")
        XCTAssertEqual(tool.command, "node")
        XCTAssertEqual(tool.config["args"]?.arrayValue?.compactMap(\.stringValue), ["-e", "console.log(1)", "-t", "30"])

        // Remote URL with trailing -H header flag must still parse header properly
        let remoteCandidate = try SkillImportService.parseOmniImport(
            #"claude mcp add my-api https://mcp.example.com/mcp -H "X-Custom: abc""#
        )
        guard case .mcpServers(let remoteServers) = remoteCandidate.payload, let api = remoteServers.first else {
            return XCTFail("Expected remote mcpServers payload")
        }
        XCTAssertEqual(api.serverUrl, "https://mcp.example.com/mcp")
        XCTAssertEqual(api.config["headers"]?.objectValue?["X-Custom"]?.stringValue, "abc")

        // Traversal segment in `npx skills add https://github.com/owner/repo --skill ../../etc` must be rejected
        XCTAssertThrowsError(
            try SkillImportService.parseOmniImport("npx skills add https://github.com/acme/repo --skill ../../etc")
        )
    }
}
