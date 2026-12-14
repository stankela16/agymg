import XCTest
import Carbon.HIToolbox
import AppKit
import ServiceManagement
@testable import AntigravityManager

@MainActor
final class V2CLIAndLaunchTests: XCTestCase {
    private var sandboxDir: URL!
    private let fm = FileManager.default

    override func setUp() async throws {
        try await super.setUp()
        let dir = fm.temporaryDirectory.appendingPathComponent("V2CLIAndLaunchTests_\(UUID().uuidString)", isDirectory: true)
        let geminiDir = dir.appendingPathComponent(".gemini", isDirectory: true)
        let projectsDir = dir.appendingPathComponent("Projects", isDirectory: true)
        try fm.createDirectory(at: geminiDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: projectsDir, withIntermediateDirectories: true)
        sandboxDir = dir

        PathConstants.customGeminiDirectory = geminiDir
        PathConstants.customProjectsDirectory = projectsDir
        ProjectFolderAccessManager.shared.saveAuthorization(url: projectsDir)

        let vault = VaultService()
        await vault.initializeVaultIfNeeded()
    }

    override func tearDown() async throws {
        ActiveWorkspaceMonitor.clearDerivedDataCache()
        ProjectFolderAccessManager.shared.resetAuthorization()
        if let sandboxDir {
            try? fm.removeItem(at: sandboxDir)
        }
        PathConstants.customGeminiDirectory = nil
        PathConstants.customProjectsDirectory = nil
        try await super.tearDown()
    }

    private func seedSampleVault() async throws -> URL {
        let vault = VaultService()
        let servers: [MCPServerDefinition] = [
            MCPServerDefinition(
                id: "healthy-sh",
                name: "Healthy Shell",
                category: "Tools",
                config: [
                    "command": .string("/bin/sh"),
                    "env": .object(["API_KEY": .string("sk_TOP_SECRET_SH_111")])
                ]
            ),
            MCPServerDefinition(
                id: "supabase",
                name: "Supabase",
                category: "Database",
                config: [
                    "command": .string("/bin/sh"),
                    "env": .object(["SUPABASE_ACCESS_TOKEN": .string("sbp_TOP_SECRET_222")])
                ]
            ),
            MCPServerDefinition(
                id: "inactive-secret-remote",
                name: "Inactive Secret Remote",
                category: "Cloud",
                config: [
                    "serverUrl": .string("https://api.example.com/mcp?token=tok_TOP_SECRET_333"),
                    "headers": .object(["Authorization": .string("Bearer tok_TOP_SECRET_333")])
                ]
            )
        ]
        await vault.saveServers(servers)

        let skillSpecs: [(id: String, name: String, desc: String)] = [
            ("ask", "Ask", "Concise direct answers"),
            ("ui-architect", "UI Architect", "Frontend architecture"),
            ("dormant-unused-skill", "Dormant Unused Skill", "Never active skill for catalog test")
        ]
        for spec in skillSpecs {
            let dir = PathConstants.vaultSkillsDirectory.appendingPathComponent(spec.id, isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let md = """
            ---
            name: \(spec.name)
            description: \(spec.desc)
            ---
            # \(spec.name)
            """
            try md.write(to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        }

        let pluginDir = PathConstants.vaultPluginsDirectory.appendingPathComponent("modern-web-guidance-plugin", isDirectory: true)
        try fm.createDirectory(at: pluginDir, withIntermediateDirectories: true)
        let pluginJSON = try JSONSerialization.data(withJSONObject: [
            "name": "Modern Web Guidance",
            "description": "Web development bundle"
        ])
        try pluginJSON.write(to: pluginDir.appendingPathComponent("plugin.json"))

        let inactivePluginDir = PathConstants.vaultPluginsDirectory.appendingPathComponent("unlisted-inactive-plugin", isDirectory: true)
        try fm.createDirectory(at: inactivePluginDir, withIntermediateDirectories: true)
        let inactivePluginJSON = try JSONSerialization.data(withJSONObject: [
            "name": "Unlisted Inactive Plugin",
            "description": "Unused plugin"
        ])
        try inactivePluginJSON.write(to: inactivePluginDir.appendingPathComponent("plugin.json"))

        await vault.saveGlobalSelection(GlobalSelection(
            enabledMCPServerIds: ["healthy-sh"],
            enabledSkillIds: ["ask"],
            enabledPluginIds: []
        ))

        let projDir = PathConstants.defaultProjectsDirectory.appendingPathComponent("web-demo", isDirectory: true)
        try fm.createDirectory(at: projDir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let pkg = #"{"name":"web-demo","dependencies":{"react":"19.0.0","@supabase/supabase-js":"2.0.0"}}"#
        try pkg.write(to: projDir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)

        let profile = ProjectProfile(
            id: "web-demo",
            name: "web-demo",
            path: projDir.path,
            enabledMCPServerIds: ["supabase"],
            enabledSkillIds: ["ui-architect"],
            enabledPluginIds: ["modern-web-guidance-plugin"]
        )
        await vault.saveProjects([profile])
        return projDir
    }

    // MARK: - 1. CLIRunner.shouldHandle Routing & LaunchServices Guard

    func testShouldHandleRoutesUnknownSubcommandsAndIgnoresLaunchServicesFlags() {
        XCTAssertFalse(CLIRunner.shouldHandle(arguments: ["agymg"]))
        XCTAssertFalse(CLIRunner.shouldHandle(arguments: ["agymg", "-psn_0_123456"]))
        XCTAssertFalse(CLIRunner.shouldHandle(arguments: ["agymg", "-NSDocumentRevisionsDebugMode", "YES"]))
        XCTAssertFalse(CLIRunner.shouldHandle(arguments: ["agymg", "-AppleLanguages", "(en)"]))
        XCTAssertFalse(CLIRunner.shouldHandle(arguments: ["agymg", "-NSConstraintBasedLayoutVisualizeMutuallyExclusiveConstraints", "YES", "-psn_0_42"]))

        XCTAssertTrue(CLIRunner.shouldHandle(arguments: ["agymg", "status"]))
        XCTAssertTrue(CLIRunner.shouldHandle(arguments: ["agymg", "list"]))
        XCTAssertTrue(CLIRunner.shouldHandle(arguments: ["agymg", "sync"]))
        XCTAssertTrue(CLIRunner.shouldHandle(arguments: ["agymg", "health"]))
        XCTAssertTrue(CLIRunner.shouldHandle(arguments: ["agymg", "totally-unknown-subcommand"]))
        XCTAssertTrue(CLIRunner.shouldHandle(arguments: ["agymg", "--unknown-top-flag"]))
    }

    // MARK: - 2. Unknown Subcommand & Flag Validation (Exit Code 2)

    func testUnknownSubcommandsAndFlagsExitWithCode2() async throws {
        let unknownSub = await CLIRunner.execute(arguments: ["agymg", "does-not-exist"])
        XCTAssertEqual(unknownSub.exitCode, 2)
        XCTAssertTrue(unknownSub.stderr.contains("Unknown subcommand"))
        XCTAssertTrue(unknownSub.stderr.contains("USAGE:"))

        let flagInvocations: [[String]] = [
            ["agymg", "status", "--bogus-flag"],
            ["agymg", "status", "--project"],
            ["agymg", "list", "--bogus"],
            ["agymg", "list", "invalid-category"],
            ["agymg", "sync", "--unknown"],
            ["agymg", "health", "--nope"],
            ["agymg", "brief", "--bad-flag"],
            ["agymg", "doctor", "--unknown-flag"],
            ["agymg", "set", "--enable-mcp", "foo", "--bogus-flag"],
            ["agymg", "set", "--enable-mcp"],
            ["agymg", "import-skill", "/tmp/x", "--bogus"],
            ["agymg", "hook-session-start", "--bogus"],
            ["agymg", "hook-session-start", "--format", "invalid-fmt"],
            ["agymg", "install-app", "--bogus"],
            ["agymg", "uninstall", "--bogus"],
            ["agymg", "--version", "--extra"]
        ]

        for argv in flagInvocations {
            let res = await CLIRunner.execute(arguments: argv)
            XCTAssertEqual(res.exitCode, 2, "Expected exit code 2 for \(argv.joined(separator: " ")), got \(res.exitCode)")
            XCTAssertFalse(res.stderr.isEmpty, "Expected stderr message for \(argv.joined(separator: " "))")
        }
    }

    // MARK: - 3. Correct Exit Codes for doctor & set

    func testDoctorExits1OnErrorAnd0OnHealthy() async throws {
        let vault = VaultService()
        await vault.saveServers([
            MCPServerDefinition(id: "broken-bin", config: ["command": .string("/nonexistent/binary/xyz")])
        ])
        await vault.saveGlobalSelection(GlobalSelection(enabledMCPServerIds: ["broken-bin"]))

        let errJsonRes = await CLIRunner.execute(arguments: ["agymg", "doctor", "--json"])
        XCTAssertEqual(errJsonRes.exitCode, 1)
        let decoded = try JSONDecoder.v2ISO8601.decode(CLIDoctorResponse.self, from: Data(errJsonRes.stdout.utf8))
        XCTAssertEqual(decoded.status, "error")

        let errTextRes = await CLIRunner.execute(arguments: ["agymg", "doctor"])
        XCTAssertEqual(errTextRes.exitCode, 1)

        // Replace with healthy server and sync so there are no errors
        let healthy = MCPServerDefinition(id: "ok-sh", config: ["command": .string("/bin/sh")])
        await vault.saveServers([healthy])
        await vault.saveGlobalSelection(GlobalSelection(enabledMCPServerIds: ["ok-sh"]))
        try await SyncEngine().syncGlobalConfig(servers: [healthy], enabledIds: ["ok-sh"])

        let okRes = await CLIRunner.execute(arguments: ["agymg", "doctor", "--json"])
        XCTAssertEqual(okRes.exitCode, 0)
    }

    func testSetExits1OnUnknownResourceIDs() async throws {
        let projDir = try await seedSampleVault()

        // All unknown IDs -> exit 1, stderr explains unknown IDs
        let allUnknown = await CLIRunner.execute(
            arguments: ["agymg", "set", "--project", projDir.path, "--enable-mcp", "does-not-exist", "--json"]
        )
        XCTAssertEqual(allUnknown.exitCode, 1)
        XCTAssertFalse(allUnknown.stderr.isEmpty)
        let decodedAllUnknown = try JSONDecoder().decode(CLISetResponse.self, from: Data(allUnknown.stdout.utf8))
        XCTAssertEqual(decodedAllUnknown.unknownIds, ["mcp:does-not-exist"])

        // Mix of valid + unknown IDs -> applies valid change, populates unknownIds, exits 1
        let mixed = await CLIRunner.execute(
            arguments: ["agymg", "set", "--project", projDir.path, "--enable-skill", "ask,no-such-skill", "--json"]
        )
        XCTAssertEqual(mixed.exitCode, 1)
        XCTAssertTrue(mixed.stderr.contains("skill:no-such-skill"))
        let decodedMixed = try JSONDecoder().decode(CLISetResponse.self, from: Data(mixed.stdout.utf8))
        XCTAssertEqual(decodedMixed.enabledSkills, ["ask"])
        XCTAssertEqual(decodedMixed.unknownIds, ["skill:no-such-skill"])

        // Valid only -> exit 0
        let valid = await CLIRunner.execute(
            arguments: ["agymg", "set", "--project", projDir.path, "--disable-skill", "ask", "--json"]
        )
        XCTAssertEqual(valid.exitCode, 0)
        XCTAssertTrue(valid.stderr.isEmpty)
    }

    // MARK: - 4. New Everyday CLI Subcommands: status, list, sync, health

    func testStatusListSyncAndHealthJSONAndTextOutputs() async throws {
        let projDir = try await seedSampleVault()
        let forbiddenSecrets = ["sk_TOP_SECRET_SH_111", "sbp_TOP_SECRET_222", "tok_TOP_SECRET_333"]

        // 1. agymg sync (global + all projects)
        let syncAllRes = await CLIRunner.execute(arguments: ["agymg", "sync", "--json"])
        XCTAssertEqual(syncAllRes.exitCode, 0, syncAllRes.stderr)
        let decodedSyncAll = try JSONDecoder().decode(CLISyncResponse.self, from: Data(syncAllRes.stdout.utf8))
        XCTAssertEqual(decodedSyncAll.scope, "all")
        XCTAssertTrue(decodedSyncAll.syncedGlobal)
        XCTAssertTrue(decodedSyncAll.syncedProjects.contains("web-demo"))
        XCTAssertTrue(decodedSyncAll.errors.isEmpty)
        XCTAssertTrue(fm.fileExists(atPath: PathConstants.globalMCPConfigFile.path))
        XCTAssertTrue(fm.fileExists(atPath: projDir.appendingPathComponent(".agents/plugins/agy-manager/mcp_config.json").path))

        // Single-project sync
        let syncProjRes = await CLIRunner.execute(arguments: ["agymg", "sync", "--project", projDir.path, "--json"])
        XCTAssertEqual(syncProjRes.exitCode, 0, syncProjRes.stderr)
        let decodedSyncProj = try JSONDecoder().decode(CLISyncResponse.self, from: Data(syncProjRes.stdout.utf8))
        XCTAssertEqual(decodedSyncProj.scope, "project")
        XCTAssertFalse(decodedSyncProj.syncedGlobal)
        XCTAssertEqual(decodedSyncProj.syncedProjects, ["web-demo"])

        // 2. agymg status
        let statusJSON = await CLIRunner.execute(arguments: ["agymg", "status", "--project", projDir.path, "--json"])
        XCTAssertEqual(statusJSON.exitCode, 0)
        let decodedStatus = try JSONDecoder().decode(CLIStatusResponse.self, from: Data(statusJSON.stdout.utf8))
        XCTAssertEqual(decodedStatus.vaultCounts.mcps, 3)
        XCTAssertEqual(decodedStatus.vaultCounts.skills, 3)
        XCTAssertEqual(decodedStatus.vaultCounts.plugins, 2)
        XCTAssertEqual(decodedStatus.vaultCounts.projects, 1)
        XCTAssertEqual(decodedStatus.globalActive.mcps, 1)
        XCTAssertEqual(decodedStatus.globalActive.skills, 1)
        XCTAssertEqual(decodedStatus.project?.id, "web-demo")
        XCTAssertEqual(decodedStatus.project?.activeMCPs, 1)
        XCTAssertEqual(decodedStatus.project?.activeSkills, 1)
        XCTAssertEqual(decodedStatus.project?.activePlugins, 1)

        let statusText = await CLIRunner.execute(arguments: ["agymg", "status", "--project", projDir.path])
        XCTAssertEqual(statusText.exitCode, 0)
        XCTAssertTrue(statusText.stdout.contains("web-demo"))
        for secret in forbiddenSecrets {
            XCTAssertFalse(statusJSON.stdout.contains(secret))
            XCTAssertFalse(statusText.stdout.contains(secret))
        }

        // 3. agymg list (all & filtered)
        let listAllJSON = await CLIRunner.execute(arguments: ["agymg", "list", "--project", projDir.path, "--json"])
        XCTAssertEqual(listAllJSON.exitCode, 0)
        let decodedList = try JSONDecoder().decode(CLIListResponse.self, from: Data(listAllJSON.stdout.utf8))
        XCTAssertEqual(decodedList.filter, "all")
        XCTAssertEqual(decodedList.mcps.count, 3)
        XCTAssertEqual(decodedList.mcps.first(where: { $0.id == "healthy-sh" })?.scope, "global")
        XCTAssertEqual(decodedList.mcps.first(where: { $0.id == "supabase" })?.scope, "project")
        XCTAssertEqual(decodedList.mcps.first(where: { $0.id == "inactive-secret-remote" })?.scope, "inactive")
        XCTAssertEqual(decodedList.projects.count, 1)

        let listMCPsOnly = await CLIRunner.execute(arguments: ["agymg", "list", "mcps", "--json"])
        XCTAssertEqual(listMCPsOnly.exitCode, 0)
        let decodedMCPList = try JSONDecoder().decode(CLIListResponse.self, from: Data(listMCPsOnly.stdout.utf8))
        XCTAssertEqual(decodedMCPList.filter, "mcps")
        XCTAssertEqual(decodedMCPList.mcps.count, 3)
        XCTAssertTrue(decodedMCPList.skills.isEmpty)
        XCTAssertTrue(decodedMCPList.plugins.isEmpty)
        XCTAssertTrue(decodedMCPList.projects.isEmpty)

        let listText = await CLIRunner.execute(arguments: ["agymg", "list", "projects"])
        XCTAssertEqual(listText.exitCode, 0)
        XCTAssertTrue(listText.stdout.contains("PROJECTS (1)"))
        XCTAssertTrue(listText.stdout.contains("web-demo"))
        for secret in forbiddenSecrets {
            XCTAssertFalse(listAllJSON.stdout.contains(secret))
            XCTAssertFalse(listMCPsOnly.stdout.contains(secret))
        }

        // 4. agymg health (healthy after sync -> exit 0; broken MCP -> exit 1)
        let healthyRes = await CLIRunner.execute(arguments: ["agymg", "health", "--project", projDir.path, "--json"])
        XCTAssertEqual(healthyRes.exitCode, 0)
        let decodedHealthy = try JSONDecoder.v2ISO8601.decode(CLIHealthResponse.self, from: Data(healthyRes.stdout.utf8))
        XCTAssertTrue(decodedHealthy.p0Errors.isEmpty)

        let vault = VaultService()
        var servers = await vault.loadServersReadOnly()
        servers.append(MCPServerDefinition(id: "missing-cli-bin", config: ["command": .string("/does/not/exist/bin")]))
        await vault.saveServers(servers)

        let brokenHealthJSON = await CLIRunner.execute(arguments: ["agymg", "health", "--json"])
        XCTAssertEqual(brokenHealthJSON.exitCode, 1)
        let decodedBroken = try JSONDecoder.v2ISO8601.decode(CLIHealthResponse.self, from: Data(brokenHealthJSON.stdout.utf8))
        XCTAssertEqual(decodedBroken.status, "error")
        XCTAssertFalse(decodedBroken.p0Errors.isEmpty)

        let brokenHealthText = await CLIRunner.execute(arguments: ["agymg", "health"])
        XCTAssertEqual(brokenHealthText.exitCode, 1)
        XCTAssertTrue(brokenHealthText.stdout.contains("P0 ERRORS"))
    }

    func testHealthScansGuardrailsAndAppliesSafeAutoFixes() async throws {
        let projDir = try await seedSampleVault()
        let syncRes = await CLIRunner.execute(arguments: ["agymg", "sync", "--json"])
        XCTAssertEqual(syncRes.exitCode, 0, syncRes.stderr)

        // 1. World-readable 0644 MCP backup (critical + auto-fixable)
        let leakyBackup = PathConstants.globalConfigDirectory.appendingPathComponent("mcp_config.json.bak")
        try #"{"mcpServers":{}}"#.write(to: leakyBackup, atomically: true, encoding: .utf8)
        _ = Darwin.chmod(leakyBackup.path, 0o644)

        // 2. Broken skill symlink (warning + auto-fixable)
        try fm.createDirectory(at: PathConstants.globalSkillsDirectory, withIntermediateDirectories: true)
        let brokenLink = PathConstants.globalSkillsDirectory.appendingPathComponent("stale-dangling-skill")
        try fm.createSymbolicLink(atPath: brokenLink.path, withDestinationPath: "/nonexistent/vault/skills/stale-dangling-skill")

        // 3. Stale deleted project in ~/.claude.json (warning + auto-fixable)
        let deletedProjPath = PathConstants.defaultProjectsDirectory.appendingPathComponent("deleted-ghost-proj").path
        let claudeConfigURL = PathConstants.claudeConfigFile
        let claudeData = try Data(contentsOf: claudeConfigURL)
        var claudeRoot = try XCTUnwrap(JSONSerialization.jsonObject(with: claudeData) as? [String: Any])
        var claudeProjects = (claudeRoot["projects"] as? [String: Any]) ?? [:]
        claudeProjects[deletedProjPath] = ["mcpServers": [:]]
        claudeRoot["projects"] = claudeProjects
        try PathConstants.writeSecureData(
            try JSONSerialization.data(withJSONObject: claudeRoot, options: [.prettyPrinted, .sortedKeys]),
            to: claudeConfigURL,
            permissions: 0o600
        )

        // 4. Broken Claude Code hook (warning + manual remediation only)
        let claudeSettings = PathConstants.claudeSettingsFile
        try fm.createDirectory(at: claudeSettings.deletingLastPathComponent(), withIntermediateDirectories: true)
        let hookPayload: [String: Any] = [
            "hooks": [
                "SessionStart": [[
                    "hooks": [["type": "command", "command": "/nonexistent/broken_hook_script.sh"]]
                ]]
            ]
        ]
        try JSONSerialization.data(withJSONObject: hookPayload).write(to: claudeSettings)

        // Pre-fix: `agymg health --json` exits 1 (0644 backup is critical) and reports all 4 guardrails
        let preFixRes = await CLIRunner.execute(arguments: ["agymg", "health", "--project", projDir.path, "--json"])
        XCTAssertEqual(preFixRes.exitCode, 1)
        let preFix = try JSONDecoder.v2ISO8601.decode(CLIHealthResponse.self, from: Data(preFixRes.stdout.utf8))
        let preCategories = Set(preFix.guardrails.map(\.category))
        XCTAssertTrue(preCategories.contains(.secretPermissions))
        XCTAssertTrue(preCategories.contains(.brokenSymlink))
        XCTAssertTrue(preCategories.contains(.staleProject))
        XCTAssertTrue(preCategories.contains(.brokenHook))
        XCTAssertTrue(preFix.fixResults.isEmpty)

        // Apply `--fix`: fixes 0644 backup, broken symlink, and stale project; keeps live project + reports broken hook
        let fixRes = await CLIRunner.execute(arguments: ["agymg", "health", "--project", projDir.path, "--fix", "--json"])
        XCTAssertEqual(fixRes.exitCode, 0, "After fixing critical 0644 backup, only warning-level broken hook remains -> exit 0")
        let postFix = try JSONDecoder.v2ISO8601.decode(CLIHealthResponse.self, from: Data(fixRes.stdout.utf8))
        XCTAssertEqual(postFix.fixResults.count, 3)
        XCTAssertTrue(postFix.fixResults.allSatisfy(\.succeeded))
        XCTAssertTrue(postFix.guardrails.filter { $0.category == .secretPermissions }.isEmpty)
        XCTAssertTrue(postFix.guardrails.filter { $0.category == .brokenSymlink }.isEmpty)
        XCTAssertTrue(postFix.guardrails.filter { $0.category == .staleProject }.isEmpty)
        XCTAssertEqual(postFix.guardrails.filter { $0.category == .brokenHook }.count, 1)

        // Confirm disk permissions & cleanups
        let bakAttrs = try fm.attributesOfItem(atPath: leakyBackup.path)
        let bakMode = ((bakAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o777
        XCTAssertEqual(bakMode, 0o600)
        XCTAssertNil(try? fm.destinationOfSymbolicLink(atPath: brokenLink.path))

        let postClaudeData = try Data(contentsOf: claudeConfigURL)
        let postClaudeRoot = try XCTUnwrap(JSONSerialization.jsonObject(with: postClaudeData) as? [String: Any])
        let postClaudeProjects = try XCTUnwrap(postClaudeRoot["projects"] as? [String: Any])
        XCTAssertNil(postClaudeProjects[deletedProjPath])
        XCTAssertNotNil(postClaudeProjects[projDir.path])

        // Version SSoT agreement check
        XCTAssertEqual(PathConstants.appVersion, "2.0.0")
        let verRes = await CLIRunner.execute(arguments: ["agymg", "--version"])
        XCTAssertEqual(verRes.exitCode, 0)
        XCTAssertEqual(verRes.stdout, "agymg 2.0.0")
    }

    // MARK: - 5. Slim hook-session-start & Strict Read-Only Non-Mutation

    func testHookSessionStartIsReadOnlyAndSlimWithoutCatalogDumpOrMandatoryBanner() async throws {
        let projDir = try await seedSampleVault()

        // Ensure active_context.json does not exist before hook runs
        try? fm.removeItem(at: PathConstants.activeContextFile)
        XCTAssertFalse(fm.fileExists(atPath: PathConstants.activeContextFile.path))

        let stdinData = try JSONSerialization.data(withJSONObject: ["workspacePaths": [projDir.path]])
        let agyRes = await CLIRunner.execute(
            arguments: ["agymg", "hook-session-start", "--format", "antigravity"],
            stdinData: stdinData
        )
        XCTAssertEqual(agyRes.exitCode, 0)

        // Must NOT write active_context.json when readOnly: true
        XCTAssertFalse(
            fm.fileExists(atPath: PathConstants.activeContextFile.path),
            "hook-session-start must honor readOnly: true and never create active_context.json"
        )

        let jsonObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(agyRes.stdout.utf8)) as? [String: Any])
        let injectSteps = try XCTUnwrap(jsonObj["injectSteps"] as? [[String: Any]])
        XCTAssertEqual(injectSteps.count, 1)
        let sysMsgObj = try XCTUnwrap(injectSteps.first?["systemMessage"] as? [String: Any])
        XCTAssertNil(sysMsgObj["metadata"], "Must omit HookSystemMessage.metadata for Antigravity 2.0 safety")
        let modelMsg = try XCTUnwrap(sysMsgObj["systemMessage"] as? String)

        // Slimness & no mandatory banner / no inactive catalog dump
        let lineCount = modelMsg.components(separatedBy: .newlines).count
        XCTAssertLessThan(lineCount, 15, "hook-session-start output must stay under 15 lines (was \(lineCount))")
        XCTAssertFalse(modelMsg.contains("MANDATORY FIRST-TURN UI BANNER"))
        XCTAssertFalse(modelMsg.contains("Inactive Vault Catalog"))
        XCTAssertFalse(modelMsg.contains("inactive-secret-remote"), "Inactive MCP catalog must not be dumped into prompt")
        XCTAssertFalse(modelMsg.contains("dormant-unused-skill"), "Inactive skill catalog must not be dumped into prompt")
        XCTAssertFalse(modelMsg.contains("unlisted-inactive-plugin"), "Inactive plugin catalog must not be dumped into prompt")
        XCTAssertTrue(modelMsg.contains("web-demo"))
        XCTAssertTrue(modelMsg.contains("supabase"))

        // Also test claude-text format preserves existing active_context.json untouched
        let existingCtx = ActiveWorkspaceContext(
            projectPath: "/tmp/unrelated-previous",
            projectId: "unrelated-previous",
            projectName: "unrelated-previous",
            source: "cli-brief",
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        await VaultService().saveActiveContext(existingCtx)

        let claudeRes = await CLIRunner.execute(
            arguments: ["agymg", "hook-session-start", "--format", "claude-text", "--project", projDir.path]
        )
        XCTAssertEqual(claudeRes.exitCode, 0)
        XCTAssertLessThan(claudeRes.stdout.components(separatedBy: .newlines).count, 15)
        XCTAssertFalse(claudeRes.stdout.contains("MANDATORY FIRST-TURN UI BANNER"))
        XCTAssertFalse(claudeRes.stdout.contains("inactive-secret-remote"))

        let afterCtx = await VaultService().loadActiveContext()
        XCTAssertEqual(afterCtx?.projectId, "unrelated-previous", "Read-only session hook must never overwrite existing active_context.json")
    }

    // MARK: - 6. install-app CLI Symlink Safety

    func testEnsureCLISymlinkUpdatesStaleLinkAndRespectsBrewCellar() throws {
        let binA = sandboxDir.appendingPathComponent("bin-a", isDirectory: true)
        let binB = sandboxDir.appendingPathComponent("bin-b", isDirectory: true)
        try fm.createDirectory(at: binA, withIntermediateDirectories: true)
        try fm.createDirectory(at: binB, withIntermediateDirectories: true)

        let targetBin = sandboxDir.appendingPathComponent("agymg.app/Contents/MacOS/agymg")
        try fm.createDirectory(at: targetBin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\necho v2\n".write(to: targetBin, atomically: true, encoding: .utf8)

        // 1. Creates fresh symlink in first writable bin dir
        let created = CLIRunner.ensureCLISymlink(to: targetBin, candidateBinDirs: [binA, binB])
        XCTAssertEqual(created?.path, binA.appendingPathComponent("agymg").path)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: binA.appendingPathComponent("agymg").path), targetBin.path)

        // 2. Updates existing non-Cellar symlink to new binary location
        let newTargetBin = sandboxDir.appendingPathComponent("updated/agymg.app/Contents/MacOS/agymg")
        try fm.createDirectory(at: newTargetBin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\necho v2.1\n".write(to: newTargetBin, atomically: true, encoding: .utf8)

        let updated = CLIRunner.ensureCLISymlink(to: newTargetBin, candidateBinDirs: [binA, binB])
        XCTAssertEqual(updated?.path, binA.appendingPathComponent("agymg").path)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: binA.appendingPathComponent("agymg").path), newTargetBin.path)

        // 3. Does not clobber a Homebrew Cellar link; falls back to next writable bin dir
        try fm.removeItem(at: binA.appendingPathComponent("agymg"))
        try fm.createSymbolicLink(
            atPath: binA.appendingPathComponent("agymg").path,
            withDestinationPath: "../Cellar/agymg/2.0.0/bin/agymg"
        )
        let fallback = CLIRunner.ensureCLISymlink(to: newTargetBin, candidateBinDirs: [binA, binB])
        XCTAssertEqual(fallback?.path, binB.appendingPathComponent("agymg").path)
        XCTAssertEqual(
            try fm.destinationOfSymbolicLink(atPath: binA.appendingPathComponent("agymg").path),
            "../Cellar/agymg/2.0.0/bin/agymg"
        )
    }

    // MARK: - 7. LaunchAtLoginManager Applications Detection & Pre-Refresh

    func testLaunchAtLoginAcceptsSystemAndUserApplicationsDirectories() {
        let fakeHome = URL(fileURLWithPath: "/Users/example", isDirectory: true)

        XCTAssertTrue(LaunchAtLoginManager.isInstalledInApplications(
            bundleURL: URL(fileURLWithPath: "/Applications/agymg.app"),
            homeDirectory: fakeHome
        ))
        XCTAssertTrue(LaunchAtLoginManager.isInstalledInApplications(
            bundleURL: URL(fileURLWithPath: "/Users/example/Applications/agymg.app"),
            homeDirectory: fakeHome
        ))
        XCTAssertTrue(LaunchAtLoginManager.isInstalledInApplications(
            bundleURL: URL(fileURLWithPath: "/Applications/Utilities/agymg.app"),
            homeDirectory: fakeHome
        ))

        XCTAssertFalse(LaunchAtLoginManager.isInstalledInApplications(
            bundleURL: URL(fileURLWithPath: "/ApplicationsBackup/agymg.app"),
            homeDirectory: fakeHome
        ))
        XCTAssertFalse(LaunchAtLoginManager.isInstalledInApplications(
            bundleURL: URL(fileURLWithPath: "/Users/example/Developer/agymg/agymg.app"),
            homeDirectory: fakeHome
        ))
        XCTAssertFalse(LaunchAtLoginManager.isInstalledInApplications(
            bundleURL: URL(fileURLWithPath: "/tmp/agymg.app"),
            homeDirectory: fakeHome
        ))
    }

    func testLaunchAtLoginRefreshesBeforeEvaluatingToggleAndEnable() {
        var liveStatus: SMAppService.Status = .notRegistered
        var registerCalls = 0
        var unregisterCalls = 0

        let manager = LaunchAtLoginManager(
            statusProvider: { liveStatus },
            registerAction: {
                registerCalls += 1
                liveStatus = .enabled
            },
            unregisterAction: {
                unregisterCalls += 1
                liveStatus = .notRegistered
            },
            bundleURLProvider: { URL(fileURLWithPath: "/Applications/agymg.app") }
        )

        XCTAssertEqual(manager.status, .notRegistered)

        // Simulate user enabling externally in macOS System Settings -> cached manager.status is stale (.notRegistered)
        liveStatus = .enabled

        // Calling setEnabled(true) must refresh first, see .enabled, and avoid redundant register()
        manager.setEnabled(true)
        XCTAssertEqual(registerCalls, 0, "setEnabled(true) must refresh status before calling register()")
        XCTAssertEqual(manager.status, .enabled)

        // Simulate external disable -> toggle() must refresh first and call register() (not unregister)
        liveStatus = .notRegistered
        manager.toggle()
        XCTAssertEqual(registerCalls, 1)
        XCTAssertEqual(unregisterCalls, 0)
        XCTAssertEqual(manager.status, .enabled)

        // Toggle again -> unregisters
        manager.toggle()
        XCTAssertEqual(unregisterCalls, 1)
        XCTAssertEqual(manager.status, .notRegistered)
    }

    // MARK: - 8. ActiveWorkspaceMonitor Terminals, DerivedData Cache & Debounce

    func testActiveWorkspaceMonitorRecognizesDeveloperTerminals() async throws {
        XCTAssertTrue(ActiveWorkspaceMonitor.isRelevantIDE(bundleId: "com.mitchellh.ghostty", appName: "Ghostty"))
        XCTAssertTrue(ActiveWorkspaceMonitor.isRelevantIDE(bundleId: "com.googlecode.iterm2", appName: "iTerm2"))
        XCTAssertTrue(ActiveWorkspaceMonitor.isRelevantIDE(bundleId: "dev.warp.Warp-Stable", appName: "Warp"))
        XCTAssertTrue(ActiveWorkspaceMonitor.isRelevantIDE(bundleId: "com.apple.Terminal", appName: "Terminal"))

        XCTAssertTrue(ActiveWorkspaceMonitor.isDeveloperTerminal(bundleId: "com.mitchellh.ghostty", appName: "Ghostty"))
        XCTAssertFalse(ActiveWorkspaceMonitor.isDeveloperTerminal(bundleId: "com.apple.dt.Xcode", appName: "Xcode"))

        let projDir = PathConstants.defaultProjectsDirectory.appendingPathComponent("cli-terminal-repo", isDirectory: true)
        try fm.createDirectory(at: projDir, withIntermediateDirectories: true)

        await VaultService().saveActiveContext(ActiveWorkspaceContext(
            projectPath: projDir.path,
            projectId: "cli-terminal-repo",
            projectName: "cli-terminal-repo",
            source: "cli-brief",
            updatedAt: Date()
        ))

        let detected = ActiveWorkspaceMonitor.detectWorkspaceForApp(
            bundleId: "com.mitchellh.ghostty",
            appName: "Ghostty",
            home: PathConstants.effectiveHomeDirectory
        )
        XCTAssertEqual(detected?.path, projDir.path)
        XCTAssertEqual(detected?.source, "terminal")
    }

    func testActiveWorkspaceMonitorCachesXcodeDerivedDataPlistByMtime() throws {
        ActiveWorkspaceMonitor.clearDerivedDataCache()
        let home = PathConstants.effectiveHomeDirectory
        let projA = PathConstants.defaultProjectsDirectory.appendingPathComponent("XcodeA", isDirectory: true)
        let projB = PathConstants.defaultProjectsDirectory.appendingPathComponent("XcodeB", isDirectory: true)
        let xcA = projA.appendingPathComponent("A.xcodeproj", isDirectory: true)
        let xcB = projB.appendingPathComponent("B.xcodeproj", isDirectory: true)
        try fm.createDirectory(at: xcA, withIntermediateDirectories: true)
        try fm.createDirectory(at: xcB, withIntermediateDirectories: true)

        let plistURL = home.appendingPathComponent("Library/Developer/Xcode/DerivedData/Sample-xyz/info.plist")
        try fm.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let dataA = try PropertyListSerialization.data(fromPropertyList: ["WorkspacePath": xcA.path], format: .xml, options: 0)
        try dataA.write(to: plistURL)
        let t1 = Date(timeIntervalSince1970: 1_750_000_000)
        try fm.setAttributes([.modificationDate: t1], ofItemAtPath: plistURL.path)

        let first = ActiveWorkspaceMonitor.detectLatestXcodeDerivedDataWorkspaceEntry(home: home)
        XCTAssertEqual(first?.path, projA.path)
        let countAfterFirst = ActiveWorkspaceMonitor.derivedDataPlistParseCount
        XCTAssertEqual(countAfterFirst, 1)

        // Second call with unchanged mtime hits cache -> 0 new parses
        let second = ActiveWorkspaceMonitor.detectLatestXcodeDerivedDataWorkspaceEntry(home: home)
        XCTAssertEqual(second?.path, projA.path)
        XCTAssertEqual(ActiveWorkspaceMonitor.derivedDataPlistParseCount, countAfterFirst)

        // Update plist and advance mtime -> cache invalidates and parses new path
        let dataB = try PropertyListSerialization.data(fromPropertyList: ["WorkspacePath": xcB.path], format: .xml, options: 0)
        try dataB.write(to: plistURL)
        let t2 = Date(timeIntervalSince1970: 1_750_000_060)
        try fm.setAttributes([.modificationDate: t2], ofItemAtPath: plistURL.path)

        let third = ActiveWorkspaceMonitor.detectLatestXcodeDerivedDataWorkspaceEntry(home: home)
        XCTAssertEqual(third?.path, projB.path)
        XCTAssertEqual(ActiveWorkspaceMonitor.derivedDataPlistParseCount, countAfterFirst + 1)
    }

    func testActiveWorkspaceMonitorDebouncesRapidFocusEvents() async throws {
        let projCursor = PathConstants.defaultProjectsDirectory.appendingPathComponent("debounce-cursor", isDirectory: true)
        let projVSCode = PathConstants.defaultProjectsDirectory.appendingPathComponent("debounce-vscode", isDirectory: true)
        try fm.createDirectory(at: projCursor, withIntermediateDirectories: true)
        try fm.createDirectory(at: projVSCode, withIntermediateDirectories: true)

        let home = PathConstants.effectiveHomeDirectory
        let cursorStorage = home.appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/storage.json")
        let vscodeStorage = home.appendingPathComponent("Library/Application Support/Code/User/globalStorage/storage.json")
        try fm.createDirectory(at: cursorStorage.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: vscodeStorage.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #"{"windowsState":{"lastActiveWindow":{"folder":"file://\#(projCursor.path)"}}}"#.write(to: cursorStorage, atomically: true, encoding: .utf8)
        try #"{"windowsState":{"lastActiveWindow":{"folder":"file://\#(projVSCode.path)"}}}"#.write(to: vscodeStorage, atomically: true, encoding: .utf8)

        let state = AppState(autoload: false)
        state.projects = [
            ProjectProfile(id: "debounce-cursor", name: "debounce-cursor", path: projCursor.path),
            ProjectProfile(id: "debounce-vscode", name: "debounce-vscode", path: projVSCode.path)
        ]
        state.selectedProjectId = "debounce-cursor"
        state.autoFollowWorkspace = true

        let monitor = ActiveWorkspaceMonitor(appState: state)
        monitor.focusDebounceNanoseconds = 60_000_000 // 60ms for deterministic fast test

        // Rapidly switch Cursor -> VS Code -> Cursor -> VS Code
        monitor.scheduleFocusCheck(bundleId: "com.todesktop.cursor", appName: "Cursor")
        monitor.scheduleFocusCheck(bundleId: "com.microsoft.VSCode", appName: "Visual Studio Code")

        // Immediately after scheduling (before debounce window elapses), selection has not switched yet
        XCTAssertEqual(state.selectedProjectId, "debounce-cursor")

        // Wait for debounce to fire -> resolves final app (VS Code)
        try await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertEqual(state.selectedProjectId, "debounce-vscode")

        monitor.stop()
        state.cancelPendingTasks()
    }

    // MARK: - 9. GlobalHotkeyShortcut Formatting & GlobalHotkeyManager Persistence

    func testGlobalHotkeyShortcutFormattingAndPersistence() {
        let def = GlobalHotkeyShortcut.defaultShortcut
        XCTAssertEqual(def.keyCode, UInt32(kVK_ANSI_A))
        XCTAssertEqual(def.carbonModifiers, UInt32(controlKey | optionKey))
        XCTAssertEqual(def.displayString, "⌃⌥A")
        XCTAssertTrue(def.isValid)

        let custom = GlobalHotkeyShortcut(
            keyCode: UInt32(kVK_ANSI_K),
            carbonModifiers: UInt32(cmdKey | shiftKey | optionKey)
        )
        XCTAssertEqual(custom.displayString, "⌥⇧⌘K")
        XCTAssertTrue(custom.isValid)

        let spaceCombo = GlobalHotkeyShortcut(
            keyCode: UInt32(kVK_Space),
            carbonModifiers: UInt32(controlKey | cmdKey)
        )
        XCTAssertEqual(spaceCombo.displayString, "⌃⌘Space")

        let invalidNoMod = GlobalHotkeyShortcut(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: 0)
        XCTAssertFalse(invalidNoMod.isValid)

        let flags: NSEvent.ModifierFlags = [.control, .option, .shift]
        let carbonMods = GlobalHotkeyShortcut.carbonModifiers(from: flags)
        XCTAssertEqual(carbonMods, UInt32(controlKey | optionKey | shiftKey))
        let roundTrip = GlobalHotkeyShortcut(keyCode: UInt32(kVK_ANSI_G), carbonModifiers: carbonMods)
        XCTAssertEqual(roundTrip.eventModifierFlags, flags)

        // Isolated UserDefaults suite persistence & pause/resume lifecycle
        let suiteName = "agymg.v2.hotkey.test.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to allocate isolated UserDefaults suite")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        let manager = GlobalHotkeyManager(userDefaults: suite)
        XCTAssertEqual(manager.shortcut, .defaultShortcut)
        XCTAssertTrue(manager.isEnabled)

        manager.start(onTrigger: {})
        // Under XCTest airlock, Carbon registration is an automatic no-op
        XCTAssertFalse(manager.isRegistered)
        XCTAssertEqual(manager.lastRegistrationStatus, noErr)

        manager.updateShortcut(custom)
        XCTAssertEqual(manager.shortcut, custom)

        // Invalid modifier-less shortcut is rejected
        manager.updateShortcut(invalidNoMod)
        XCTAssertEqual(manager.shortcut, custom)

        manager.pauseForRecording()
        XCTAssertTrue(manager.isPaused)
        manager.resumeAfterRecording()
        XCTAssertFalse(manager.isPaused)

        manager.setEnabled(false)
        XCTAssertFalse(manager.isEnabled)

        // Reload in a fresh instance from the same UserDefaults suite
        let reloaded = GlobalHotkeyManager(userDefaults: suite)
        XCTAssertEqual(reloaded.shortcut, custom)
        XCTAssertFalse(reloaded.isEnabled)

        reloaded.resetToDefault()
        XCTAssertEqual(reloaded.shortcut, .defaultShortcut)
        reloaded.unregister()
    }

    // MARK: - 10. Packaging & Version Single Source of Truth Guard

    func testPackagingScriptsAndVersionSingleSourceOfTruth() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let versionEnv = try String(contentsOf: repoRoot.appendingPathComponent("version.env"), encoding: .utf8)
        XCTAssertTrue(versionEnv.contains("APP_VERSION=\"2.0.0\""))
        XCTAssertTrue(versionEnv.contains("BUILD_NUMBER=\"10\""))
        XCTAssertTrue(versionEnv.contains("MENU_BAR_APP=1"))

        let packageScript = try String(contentsOf: repoRoot.appendingPathComponent("Scripts/package_app.sh"), encoding: .utf8)
        XCTAssertTrue(packageScript.contains("NSDesktopFolderUsageDescription"))
        XCTAssertTrue(packageScript.contains("NSDocumentsFolderUsageDescription"))
        XCTAssertTrue(packageScript.contains("NSDownloadsFolderUsageDescription"))
        XCTAssertTrue(packageScript.contains("APP_IDENTITY"))
        XCTAssertTrue(packageScript.contains("-i \"$BUNDLE_ID\""))
        XCTAssertFalse(packageScript.contains("codesign --verify --deep --strict \"$APP\" 2>/dev/null ||"), "Strict codesign verification must never be masked")

        // Ensure xattr -cr appears strictly BEFORE codesign in package_app.sh
        let xattrRange = try XCTUnwrap(packageScript.range(of: "xattr -cr"))
        let codesignRange = try XCTUnwrap(packageScript.range(of: "codesign --force"))
        XCTAssertLessThan(xattrRange.lowerBound, codesignRange.lowerBound, "xattr -cr must run before codesign")
        XCTAssertNil(packageScript[codesignRange.upperBound...].range(of: "xattr -cr"), "xattr -cr must never run after codesign")

        let compileScript = try String(contentsOf: repoRoot.appendingPathComponent("Scripts/compile_and_run.sh"), encoding: .utf8)
        XCTAssertFalse(compileScript.contains("pkill -x"), "compile_and_run.sh must not use pkill -x which kills CLI/hook processes")

        let installScript = try String(contentsOf: repoRoot.appendingPathComponent("Scripts/install.sh"), encoding: .utf8)
        XCTAssertTrue(installScript.contains("v2.0.0"))

        let readme = try String(contentsOf: repoRoot.appendingPathComponent("README.md"), encoding: .utf8)
        XCTAssertTrue(readme.contains("v2.0.0/Scripts/install.sh"))
        XCTAssertFalse(readme.contains("v1.0.1/Scripts/install.sh"))

        let formula = try String(contentsOf: repoRoot.appendingPathComponent("Formula/agymg.rb"), encoding: .utf8)
        XCTAssertTrue(formula.contains("v2.0.0.tar.gz"))
        XCTAssertTrue(formula.contains("agymg 2.0.0"))
    }
}

private extension JSONDecoder {
    static var v2ISO8601: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
