import XCTest
import Darwin
@testable import AntigravityManager

@MainActor
final class HeadlessQACLIRegressionTests: XCTestCase {
    private var sandboxDir: URL!
    private let fm = FileManager.default

    override func setUp() async throws {
        try await super.setUp()
        let dir = fm.temporaryDirectory.appendingPathComponent("HeadlessQACLIRegression_\(UUID().uuidString)", isDirectory: true)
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
        ProjectFolderAccessManager.shared.resetAuthorization()
        if let sandboxDir {
            try? fm.removeItem(at: sandboxDir)
        }
        PathConstants.customGeminiDirectory = nil
        PathConstants.customProjectsDirectory = nil
        try await super.tearDown()
    }

    private func seedBasicVault() async throws -> URL {
        let vault = VaultService()
        let servers: [MCPServerDefinition] = [
            MCPServerDefinition(id: "healthy-sh", name: "Healthy Shell", category: "Tools", config: ["command": .string("/bin/sh")]),
            MCPServerDefinition(id: "supabase", name: "Supabase", category: "Database", config: ["command": .string("/bin/sh")])
        ]
        await vault.saveServers(servers)
        await vault.saveGlobalSelection(GlobalSelection(enabledMCPServerIds: ["healthy-sh"], enabledSkillIds: ["ask"], enabledPluginIds: []))

        let skillDir = PathConstants.vaultSkillsDirectory.appendingPathComponent("ask", isDirectory: true)
        try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)
        try "---\nname: Ask\ndescription: Concise answers\n---\n# Ask\n"
            .write(to: skillDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let pluginDir = PathConstants.vaultPluginsDirectory.appendingPathComponent("supa-plug", isDirectory: true)
        try fm.createDirectory(at: pluginDir, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["name": "Supa Plug", "description": "Bundled Supabase plugin"])
            .write(to: pluginDir.appendingPathComponent("plugin.json"))
        try JSONSerialization.data(withJSONObject: ["mcpServers": ["supabase": ["command": "/bin/sh"]]])
            .write(to: pluginDir.appendingPathComponent("mcp_config.json"))

        let projDir = PathConstants.defaultProjectsDirectory.appendingPathComponent("demo", isDirectory: true)
        try fm.createDirectory(at: projDir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let profile = ProjectProfile(id: "demo", name: "demo", path: projDir.path, enabledMCPServerIds: ["supabase"])
        await vault.saveProjects([profile])
        return projDir
    }

    // MARK: - Bug #2: `agymg set` missing/non-directory path validation & no Vault write on sync failure

    func testSetRejectsMissingProjectAndRegularFileWithoutPersistingPhantomProject() async throws {
        _ = try await seedBasicVault()
        let missingDir = sandboxDir.appendingPathComponent("nonexistent-typo-project")
        let regularFile = sandboxDir.appendingPathComponent("not-a-directory.txt")
        try "hello".write(to: regularFile, atomically: true, encoding: .utf8)

        let missingRes = await CLIRunner.execute(
            arguments: ["agymg", "set", "--project", missingDir.path, "--enable-mcp", "supabase", "--json"]
        )
        XCTAssertEqual(missingRes.exitCode, 1)
        XCTAssertTrue(missingRes.stderr.contains("does not exist"))

        let fileRes = await CLIRunner.execute(
            arguments: ["agymg", "set", "--project", regularFile.path, "--enable-mcp", "supabase", "--json"]
        )
        XCTAssertEqual(fileRes.exitCode, 1)
        XCTAssertTrue(fileRes.stderr.contains("not a directory"))

        // Confirm neither phantom path was persisted to projects.json or active_context.json
        let savedProjects = await VaultService().loadSavedProjectsWithoutTCC()
        XCTAssertFalse(savedProjects.contains(where: { $0.path == missingDir.path }))
        XCTAssertFalse(savedProjects.contains(where: { $0.path == regularFile.path }))
        let activeCtx = await VaultService().loadActiveContext()
        XCTAssertNil(activeCtx)
    }

    func testSetDoesNotPersistVaultChangesWhenProjectOrGlobalSyncFails() async throws {
        let projDir = try await seedBasicVault()

        // Cause project sync to fail by placing a regular file where `.agents` directory must be created.
        let blockingAgentsFile = projDir.appendingPathComponent(".agents")
        try "blocker".write(to: blockingAgentsFile, atomically: true, encoding: .utf8)

        let projFail = await CLIRunner.execute(
            arguments: ["agymg", "set", "--project", projDir.path, "--enable-skill", "ask"]
        )
        XCTAssertEqual(projFail.exitCode, 1)
        XCTAssertTrue(projFail.stderr.contains("Project sync error"))

        let projectsAfterFail = await VaultService().loadSavedProjectsWithoutTCC()
        let demoAfterFail = try XCTUnwrap(projectsAfterFail.first(where: { $0.id == "demo" }))
        XCTAssertFalse(demoAfterFail.enabledSkillIds.contains("ask"), "Vault projects.json must not persist skill when syncProject throws")

        // Cause global sync to fail by placing a regular file at ~/.gemini/config/skills
        let blockingGlobalSkills = PathConstants.globalSkillsDirectory
        try fm.createDirectory(at: blockingGlobalSkills.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "blocker".write(to: blockingGlobalSkills, atomically: true, encoding: .utf8)

        let globalFail = await CLIRunner.execute(
            arguments: ["agymg", "set", "--global", "--enable-mcp", "supabase"]
        )
        XCTAssertEqual(globalFail.exitCode, 1)
        XCTAssertTrue(globalFail.stderr.contains("Global sync error"))

        let globalAfterFail = await VaultService().loadGlobalSelection()
        XCTAssertFalse(globalAfterFail.enabledMCPServerIds.contains("supabase"), "Vault global_selection.json must not persist when global sync throws")
    }

    // MARK: - Bug #3 & #11: Flag validation (`--project` + `--global`, empty values, conflicting enable/disable)

    func testSetRejectsMutuallyExclusiveGlobalAndProjectWithExit2() async throws {
        let projDir = try await seedBasicVault()

        let conflictNoMut = await CLIRunner.execute(
            arguments: ["agymg", "set", "--project", projDir.path, "--global"]
        )
        XCTAssertEqual(conflictNoMut.exitCode, 2)
        XCTAssertTrue(conflictNoMut.stderr.contains("--global"))
        XCTAssertTrue(conflictNoMut.stderr.contains("--project"))

        let conflictWithMut = await CLIRunner.execute(
            arguments: ["agymg", "set", "--project", projDir.path, "--global", "--enable-mcp", "supabase"]
        )
        XCTAssertEqual(conflictWithMut.exitCode, 2)

        // Confirm Global Core was NOT mutated
        let globalAfter = await VaultService().loadGlobalSelection()
        XCTAssertFalse(globalAfter.enabledMCPServerIds.contains("supabase"))
    }

    func testCLIRejectsEmptyFlagValuesAndConflictingEnableDisableIDsWithExit2() async throws {
        let projDir = try await seedBasicVault()

        let invalidInvocations: [[String]] = [
            ["agymg", "status", "--project", ""],
            ["agymg", "status", "--project", "   "],
            ["agymg", "list", "--project", ""],
            ["agymg", "doctor", "--project", ""],
            ["agymg", "health", "--project", ""],
            ["agymg", "brief", "--project", ""],
            ["agymg", "sync", "--project", ""],
            ["agymg", "hook-session-start", "--project", ""],
            ["agymg", "hook-session-start", "--format", ""],
            ["agymg", "hook-session-start", "--format="],
            ["agymg", "import-skill", "/tmp/x", "--id", ""],
            ["agymg", "install-app", "--dest", ""],
            ["agymg", "install-app", "--source", ""],
            ["agymg", "set", "--project", "", "--enable-mcp", "supabase"],
            ["agymg", "set", "--enable-mcp="],
            ["agymg", "set", "--enable-mcp", ""],
            ["agymg", "set", "--enable-mcp=,,,"],
            ["agymg", "set", "--disable-mcp="],
            ["agymg", "set", "--enable-skill="],
            ["agymg", "set", "--disable-skill="],
            ["agymg", "set", "--enable-plugin="],
            ["agymg", "set", "--disable-plugin="],
            ["agymg", "set", "--global", "--enable-mcp", "supabase", "--disable-mcp", "supabase"],
            ["agymg", "set", "--project", projDir.path, "--enable-skill", "ask", "--disable-skill", "ask"],
            ["agymg", "set", "--project", projDir.path, "--enable-plugin", "supa-plug", "--disable-plugin", "supa-plug"]
        ]

        for argv in invalidInvocations {
            let res = await CLIRunner.execute(arguments: argv)
            XCTAssertEqual(res.exitCode, 2, "Expected exit code 2 for \(argv.joined(separator: " ")), got \(res.exitCode): \(res.stderr)")
            XCTAssertFalse(res.stderr.isEmpty)
        }

        // Deduplicates repeated IDs in enable list
        let dedupRes = await CLIRunner.execute(
            arguments: ["agymg", "set", "--project", projDir.path, "--enable-skill", "ask,ask", "--json"]
        )
        XCTAssertEqual(dedupRes.exitCode, 0, dedupRes.stderr)
        let decoded = try JSONDecoder().decode(CLISetResponse.self, from: Data(dedupRes.stdout.utf8))
        XCTAssertEqual(decoded.enabledSkills, ["ask"])
    }

    // MARK: - Bug #4: Corrupt Vault JSON surfaces in `status`, `doctor`, and `health`

    func testCorruptVaultFilesReportErrorsAndNonZeroExitInStatusDoctorAndHealth() async throws {
        _ = try await seedBasicVault()

        try "{corrupt-master-mcp".write(to: PathConstants.vaultMCPFile, atomically: true, encoding: .utf8)
        try "{corrupt-global-selection".write(to: PathConstants.vaultGlobalConfigFile, atomically: true, encoding: .utf8)

        let statusRes = await CLIRunner.execute(arguments: ["agymg", "status", "--json"])
        XCTAssertEqual(statusRes.exitCode, 0)
        let status = try JSONDecoder().decode(CLIStatusResponse.self, from: Data(statusRes.stdout.utf8))
        XCTAssertEqual(status.health.status, "error")
        XCTAssertGreaterThanOrEqual(status.health.errorCount, 2)
        XCTAssertGreaterThanOrEqual(status.health.driftCount, 2)

        let doctorRes = await CLIRunner.execute(arguments: ["agymg", "doctor", "--json"])
        XCTAssertEqual(doctorRes.exitCode, 1)
        let doctor = try JSONDecoder.iso8601.decode(CLIDoctorResponse.self, from: Data(doctorRes.stdout.utf8))
        XCTAssertEqual(doctor.status, "error")
        XCTAssertGreaterThanOrEqual(doctor.errorCount, 2)
        XCTAssertTrue(doctor.driftIssues.contains(where: { $0.id == "vault:corrupt:servers" && $0.severity == .error }))
        XCTAssertTrue(doctor.driftIssues.contains(where: { $0.id == "vault:corrupt:global_selection" && $0.severity == .error }))

        let healthRes = await CLIRunner.execute(arguments: ["agymg", "health", "--json"])
        XCTAssertEqual(healthRes.exitCode, 1)
        let health = try JSONDecoder.iso8601.decode(CLIHealthResponse.self, from: Data(healthRes.stdout.utf8))
        XCTAssertEqual(health.status, "error")
        XCTAssertGreaterThanOrEqual(health.errorCount, 2)
        XCTAssertTrue(health.p0Errors.contains(where: { $0.contains("master_mcp.json") }))
        XCTAssertTrue(health.p0Errors.contains(where: { $0.contains("global_selection.json") }))
    }

    // MARK: - Bug #5 & #6: `doctor`/`status` count failed project audits; `health` exact match without substring suppression

    func testDoctorAndStatusFailOnFailedProjectAuditAndHealthNeverSuppressesBySubstring() async throws {
        let projDir = try await seedBasicVault()
        let syncRes = await CLIRunner.execute(arguments: ["agymg", "sync", "--json"])
        XCTAssertEqual(syncRes.exitCode, 0, syncRes.stderr)

        // Missing project with 0 enabled resources (previously skipped by detectDrift so doctor exited 0)
        let missingPath = sandboxDir.appendingPathComponent("missing-empty-workspace").path
        let doctorMissing = await CLIRunner.execute(arguments: ["agymg", "doctor", "--project", missingPath, "--json"])
        XCTAssertEqual(doctorMissing.exitCode, 1)
        let decodedDoc = try JSONDecoder.iso8601.decode(CLIDoctorResponse.self, from: Data(doctorMissing.stdout.utf8))
        XCTAssertEqual(decodedDoc.status, "error")
        XCTAssertEqual(decodedDoc.errorCount, 1)
        XCTAssertEqual(decodedDoc.projectAudits.first?.status, "FAILED")

        let statusMissing = await CLIRunner.execute(arguments: ["agymg", "status", "--project", missingPath, "--json"])
        XCTAssertEqual(statusMissing.exitCode, 0)
        let decodedStatus = try JSONDecoder().decode(CLIStatusResponse.self, from: Data(statusMissing.stdout.utf8))
        XCTAssertEqual(decodedStatus.health.status, "error")
        XCTAssertEqual(decodedStatus.health.errorCount, 1)

        // Substring collision repro: broken MCP "my-api-server" + missing project "api"
        let vault = VaultService()
        var servers = await vault.loadServersReadOnly()
        servers.append(MCPServerDefinition(id: "my-api-server", config: ["command": .string("/nonexistent/bin/my-api")]))
        await vault.saveServers(servers)

        let missingApiPath = PathConstants.defaultProjectsDirectory.appendingPathComponent("api").path
        await vault.saveProjects([
            ProjectProfile(id: "demo", name: "demo", path: projDir.path, enabledMCPServerIds: ["supabase"]),
            ProjectProfile(id: "api", name: "api", path: missingApiPath)
        ])

        let healthRes = await CLIRunner.execute(arguments: ["agymg", "health", "--json"])
        XCTAssertEqual(healthRes.exitCode, 1)
        let health = try JSONDecoder.iso8601.decode(CLIHealthResponse.self, from: Data(healthRes.stdout.utf8))
        XCTAssertTrue(health.p0Errors.contains(where: { $0.hasPrefix("mcp:my-api-server") }))
        XCTAssertTrue(health.p0Errors.contains(where: { $0.hasPrefix("project:api ") || $0.hasPrefix("project:api —") }),
                      "Project 'api' P0 audit failure must not be suppressed by 'my-api-server' substring match. Got: \(health.p0Errors)")
        XCTAssertEqual(health.errorCount, 2)
    }

    // MARK: - Bug #10: Deduplicate overlapping doctor + guardrail duplicate-MCP and OAuth findings in `health`

    func testHealthDeduplicatesOverlappingDuplicateMCPAndOAuthFindings() async throws {
        let projDir = try await seedBasicVault()
        let vault = VaultService()

        // Enable both standalone "supabase" and plugin "supa-plug" (which bundles "supabase") globally,
        // plus an expired remote OAuth server.
        let expiredRemoteURL = "https://oauth-dedup.example.com/mcp"
        var servers = await vault.loadServersReadOnly()
        servers.append(MCPServerDefinition(id: "oauth-remote", config: ["serverUrl": .string(expiredRemoteURL)]))
        await vault.saveServers(servers)
        await vault.saveGlobalSelection(GlobalSelection(
            enabledMCPServerIds: ["healthy-sh", "supabase", "oauth-remote"],
            enabledSkillIds: ["ask"],
            enabledPluginIds: ["supa-plug"]
        ))

        let syncRes = await CLIRunner.execute(arguments: ["agymg", "sync", "--json"])
        XCTAssertEqual(syncRes.exitCode, 0, syncRes.stderr)

        // Write expired OAuth token (no refresh token -> error / critical) with 0600 perms
        let tokenFile = PathConstants.engineMCPOAuthTokensFile
        try fm.createDirectory(at: tokenFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tokenPayload: [String: Any] = [
            expiredRemoteURL: [
                "token": [
                    "access_token": "expired-token-value",
                    "expiry": "2020-01-01T00:00:00Z"
                ]
            ]
        ]
        try PathConstants.writeSecureData(
            try JSONSerialization.data(withJSONObject: tokenPayload),
            to: tokenFile,
            permissions: 0o600
        )

        let healthRes = await CLIRunner.execute(arguments: ["agymg", "health", "--project", projDir.path, "--json"])
        XCTAssertEqual(healthRes.exitCode, 1)
        let health = try JSONDecoder.iso8601.decode(CLIHealthResponse.self, from: Data(healthRes.stdout.utf8))

        // Global duplicate MCP ("supabase" vs "supa-plug") must be reported once in warnings (not both drift and guardrail)
        let globalPluginDupWarnings = health.warnings.filter { $0.contains("global") && $0.contains("supa-plug") && $0.contains("supabase") }
        XCTAssertEqual(globalPluginDupWarnings.count, 1, "Expected 1 deduplicated global plugin duplicate-MCP warning, got: \(globalPluginDupWarnings)")
        XCTAssertFalse(health.warnings.contains(where: { $0.contains("Duplicate global MCP: supabase") }))

        // Expired OAuth token for oauth-remote must be reported once in p0Errors (not both mcp:oauth-remote and guardrail:OAuth Token)
        let oauthErrors = health.p0Errors.filter { $0.contains("oauth-remote") || $0.contains("oauth-dedup.example.com") }
        XCTAssertEqual(oauthErrors.count, 1, "Expected 1 deduplicated OAuth expiry error, got: \(oauthErrors)")
        XCTAssertEqual(health.errorCount, health.p0Errors.count)
    }

    // MARK: - Bug #7: `install-app` bundle validation, atomic staging preserving existing bundle, and codesign check

    func testInstallAppValidatesBundleAndPreservesExistingAppOnFailure() async throws {
        let destDir = sandboxDir.appendingPathComponent("Apps", isDirectory: true)
        let existingApp = destDir.appendingPathComponent("agymg.app", isDirectory: true)
        let existingBin = existingApp.appendingPathComponent("Contents/MacOS/agymg")
        try fm.createDirectory(at: existingBin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\necho original-good-app\n".write(to: existingBin, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: existingBin.path)

        // 1. validateSourceAppBundle with requireInfoPlist: true rejects missing Info.plist, missing executable, non-.app
        let missingPlistApp = sandboxDir.appendingPathComponent("no-plist/agymg.app", isDirectory: true)
        let missingPlistBin = missingPlistApp.appendingPathComponent("Contents/MacOS/agymg")
        try fm.createDirectory(at: missingPlistBin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\necho ok\n".write(to: missingPlistBin, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: missingPlistBin.path)
        XCTAssertNotNil(CLIRunner.validateSourceAppBundle(at: missingPlistApp, requireInfoPlist: true))
        XCTAssertNil(CLIRunner.validateSourceAppBundle(at: missingPlistApp, requireInfoPlist: false))

        let notAnApp = sandboxDir.appendingPathComponent("plain-folder", isDirectory: true)
        try fm.createDirectory(at: notAnApp, withIntermediateDirectories: true)
        XCTAssertNotNil(CLIRunner.validateSourceAppBundle(at: notAnApp, requireInfoPlist: true))

        // 2. Rejecting invalid --source directory preserves existing destination bundle
        let badSourceRes = await CLIRunner.execute(
            arguments: ["agymg", "install-app", "--source", notAnApp.path, "--dest", destDir.path]
        )
        XCTAssertEqual(badSourceRes.exitCode, 1)
        XCTAssertEqual(try String(contentsOf: existingBin, encoding: .utf8), "#!/bin/sh\necho original-good-app\n")

        // 3. Unsignable subcomponent causes codesign --deep re-sign failure -> exits 1 AND preserves existing destination bundle
        let badSignApp = sandboxDir.appendingPathComponent("corrupt-sign/agymg.app", isDirectory: true)
        let badSignBin = badSignApp.appendingPathComponent("Contents/MacOS/agymg")
        try fm.createDirectory(at: badSignBin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\necho bad-new-app\n".write(to: badSignBin, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: badSignBin.path)
        let validPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>CFBundleExecutable</key><string>agymg</string>
        <key>CFBundleIdentifier</key><string>com.nikolastanojevic.agymg</string>
        <key>CFBundlePackageType</key><string>APPL</string>
        </dict></plist>
        """
        try validPlist.write(
            to: badSignApp.appendingPathComponent("Contents/Info.plist"),
            atomically: true,
            encoding: .utf8
        )
        // Malformed nested .app bundle triggers deterministic `codesign --force --deep` failure.
        try fm.createDirectory(
            at: badSignApp.appendingPathComponent("Contents/Helpers/Broken.app/Contents", isDirectory: true),
            withIntermediateDirectories: true
        )

        let resignFailRes = await CLIRunner.execute(
            arguments: ["agymg", "install-app", "--source", badSignApp.path, "--dest", destDir.path]
        )
        XCTAssertEqual(resignFailRes.exitCode, 1)
        XCTAssertTrue(resignFailRes.stderr.contains("codesign"), "Expected codesign failure message, got: \(resignFailRes.stderr)")
        XCTAssertEqual(
            try String(contentsOf: existingBin, encoding: .utf8),
            "#!/bin/sh\necho original-good-app\n",
            "Existing agymg.app must remain intact when staged codesign fails"
        )
        // Confirm no leftover staging directories remain in destDir
        let remainingEntries = try fm.contentsOfDirectory(atPath: destDir.path)
        XCTAssertEqual(remainingEntries, ["agymg.app"])
    }

    // MARK: - Bug #9: Resolved relative `--project` passed to `loadSavedProjectsWithoutTCC`

    func testRelativeProjectPathWorksAcrossStatusListDoctorAndHealth() async throws {
        let projDir = try await seedBasicVault()
        let syncRes = await CLIRunner.execute(arguments: ["agymg", "sync", "--json"])
        XCTAssertEqual(syncRes.exitCode, 0, syncRes.stderr)

        let parentDir = projDir.deletingLastPathComponent().path

        let statusRes = await CLIRunner.execute(
            arguments: ["agymg", "status", "--project", "./demo", "--json"],
            currentDirectoryPath: parentDir
        )
        XCTAssertEqual(statusRes.exitCode, 0)
        let status = try JSONDecoder().decode(CLIStatusResponse.self, from: Data(statusRes.stdout.utf8))
        XCTAssertEqual(status.project?.id, "demo")
        XCTAssertEqual(status.project?.isRegistered, true)

        let listRes = await CLIRunner.execute(
            arguments: ["agymg", "list", "mcps", "--project", "./demo", "--json"],
            currentDirectoryPath: parentDir
        )
        XCTAssertEqual(listRes.exitCode, 0)
        let list = try JSONDecoder().decode(CLIListResponse.self, from: Data(listRes.stdout.utf8))
        XCTAssertEqual(list.projectId, "demo")

        let doctorRes = await CLIRunner.execute(
            arguments: ["agymg", "doctor", "--project", "./demo", "--json"],
            currentDirectoryPath: parentDir
        )
        XCTAssertEqual(doctorRes.exitCode, 0)
        let doctor = try JSONDecoder.iso8601.decode(CLIDoctorResponse.self, from: Data(doctorRes.stdout.utf8))
        XCTAssertEqual(doctor.projectAudits.map(\.projectId), ["demo"])

        let healthRes = await CLIRunner.execute(
            arguments: ["agymg", "health", "--project", "./demo", "--json"],
            currentDirectoryPath: parentDir
        )
        XCTAssertEqual(healthRes.exitCode, 0)
    }

    // MARK: - Bug #12: `Scripts/package_app.sh` argument validation & relative `--output` resolution

    func testPackageAppScriptRejectsEmptyOutputAndResolvesRelativeOutputAgainstCallerCWD() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let scriptURL = repoRoot.appendingPathComponent("Scripts/package_app.sh")
        let scriptSource = try String(contentsOf: scriptURL, encoding: .utf8)

        // Verify CALLER_PWD is captured before cd "$ROOT"
        let callerIdx = try XCTUnwrap(scriptSource.range(of: "CALLER_PWD=\"$(pwd)\"")?.lowerBound)
        let cdRootIdx = try XCTUnwrap(scriptSource.range(of: "cd \"$ROOT\"")?.lowerBound)
        XCTAssertLessThan(callerIdx, cdRootIdx, "CALLER_PWD must be captured before cd \"$ROOT\"")
        XCTAssertTrue(scriptSource.contains("OUTPUT_DIR=\"$CALLER_PWD/$OUTPUT_DIR\""))

        // Syntax check via bash -n
        let syntax = Process()
        syntax.executableURL = URL(fileURLWithPath: "/bin/bash")
        syntax.arguments = ["-n", scriptURL.path]
        try syntax.run()
        syntax.waitUntilExit()
        XCTAssertEqual(syntax.terminationStatus, 0)

        // Argument parsing validation (exits before swift build)
        let badArgCases: [[String]] = [
            ["--output="],
            ["--output=   "],
            ["--output", ""],
            ["--output", "   "],
            ["--output", "--zip"],
            ["--output"],
            ["--unknown-flag"]
        ]
        for args in badArgCases {
            let proc = Process()
            let errPipe = Pipe()
            proc.executableURL = URL(fileURLWithPath: "/bin/bash")
            proc.arguments = [scriptURL.path] + args
            proc.currentDirectoryURL = sandboxDir
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = errPipe
            try proc.run()
            proc.waitUntilExit()
            XCTAssertEqual(proc.terminationStatus, 2, "Expected exit 2 for package_app.sh \(args.joined(separator: " "))")
            let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            XCTAssertFalse(errStr.isEmpty)
        }

        // Verify --help exits 0 from an external CWD
        let helpProc = Process()
        let outPipe = Pipe()
        helpProc.executableURL = URL(fileURLWithPath: "/bin/bash")
        helpProc.arguments = [scriptURL.path, "--help"]
        helpProc.currentDirectoryURL = sandboxDir
        helpProc.standardOutput = outPipe
        helpProc.standardError = FileHandle.nullDevice
        try helpProc.run()
        helpProc.waitUntilExit()
        XCTAssertEqual(helpProc.terminationStatus, 0)
    }
}

private extension JSONDecoder {
    static var iso8601: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
