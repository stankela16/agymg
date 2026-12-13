import XCTest
import Darwin
import SQLite3
@testable import AntigravityManager

final class V2PerformanceAndPulseTests: XCTestCase {
    private let fm = FileManager.default
    private var sandbox: URL!
    private var projectsRoot: URL!

    override func setUp() {
        super.setUp()
        sandbox = fm.temporaryDirectory.appendingPathComponent("V2PerfPulseTests_\(UUID().uuidString)", isDirectory: true)
        let geminiDir = sandbox.appendingPathComponent(".gemini", isDirectory: true)
        projectsRoot = sandbox.appendingPathComponent("Projects", isDirectory: true)
        try? fm.createDirectory(at: geminiDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: projectsRoot, withIntermediateDirectories: true)
        PathConstants.customGeminiDirectory = geminiDir
        PathConstants.customProjectsDirectory = projectsRoot
    }

    override func tearDown() {
        if let sandbox {
            try? fm.removeItem(at: sandbox)
        }
        PathConstants.customGeminiDirectory = nil
        PathConstants.customProjectsDirectory = nil
        super.tearDown()
    }

    // MARK: - 1. Underscored MCP Attribution, Skill Read Filtering & Exact Project Boundary Attribution

    func testUnderscoredMCPAttributionSkillReadsAndExactProjectBoundaries() async throws {
        let brainConv1 = sandbox.appendingPathComponent("brain/conv-cf/.system_generated/logs", isDirectory: true)
        let brainConv2 = sandbox.appendingPathComponent("brain/conv-boundary/.system_generated/logs", isDirectory: true)
        let claudeProjEncoded = sandbox.appendingPathComponent("claude/-Users-dev-my-app-v2", isDirectory: true)
        let claudeSubagentDir = claudeProjEncoded.appendingPathComponent("session-123/subagents", isDirectory: true)
        let skillDir = sandbox.appendingPathComponent("skills/real-skill", isDirectory: true)
        let unusedSkillDir = sandbox.appendingPathComponent("skills/uncalled-skill", isDirectory: true)

        for dir in [brainConv1, brainConv2, claudeSubagentDir, skillDir, unusedSkillDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        try "---\nname: real-skill\ndescription: Real\n---\nBody".write(
            to: skillDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8
        )
        try "---\nname: uncalled-skill\ndescription: Unused\n---\nBody".write(
            to: unusedSkillDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8
        )

        // Transcript 1: SYSTEM_MESSAGE lists uncalled-skill (must NOT count), while real tool_calls read real-skill
        // and invoke underscored MCPs (cloudflare_cloudflare, figma_figma)
        let agyLog1 = """
        {"step_index":0,"type":"SYSTEM_MESSAGE","status":"DONE","content":"<skills>- uncalled-skill (/Users/dev/.gemini/config/skills/uncalled-skill/SKILL.md): Never called</skills> Working in /Users/dev/web-app/src"}
        {"step_index":1,"type":"PLANNER_RESPONSE","status":"DONE","tool_calls":[{"name":"read_file","args":{"Path":"\\"/Users/dev/.gemini/config/skills/real-skill/SKILL.md\\""}}]}
        {"step_index":2,"type":"PLANNER_RESPONSE","status":"DONE","tool_calls":[{"name":"mcp_cloudflare_cloudflare_list_zones","args":{}},{"name":"mcp_figma_figma_get_file","args":{}}]}
        {"step_index":3,"type":"PLANNER_RESPONSE","status":"DONE","tool_calls":[{"name":"call_mcp_tool","args":{"ServerName":"\\"cloudflare_cloudflare\\"","ToolName":"\\"get_zone\\""}}]}
        {"step_index":4,"type":"PLANNER_RESPONSE","status":"DONE","tool_calls":[{"name":"run_command","args":{"CommandLine":"\\"cat /Users/dev/.gemini/config/skills/uncalled-skill/SKILL.md\\""}}]}
        """
        try agyLog1.write(to: brainConv1.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

        // Transcript 2: Mentions /Users/dev/web-app-v2/src — must NOT match /Users/dev/web-app!
        let agyLog2 = """
        {"step_index":0,"type":"USER_INPUT","content":"Editing /Users/dev/web-app-v2/src/index.ts"}
        {"step_index":1,"type":"PLANNER_RESPONSE","status":"DONE","tool_calls":[{"name":"mcp_figma_figma_get_nodes","args":{}}]}
        """
        try agyLog2.write(to: brainConv2.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

        // Claude nested subagent transcript under encoded path with '_' and '.' -> '-'
        let claudeSubagentLog = """
        {"type":"tool_use","name":"mcp__cloudflare_cloudflare__deploy"}
        {"type":"tool_use","name":"Skill","input":{"skill":"real-skill"}}
        """
        try claudeSubagentLog.write(
            to: claudeSubagentDir.appendingPathComponent("agent-sub1.jsonl"),
            atomically: true,
            encoding: .utf8
        )

        let servers = [
            MCPServerDefinition(id: "cloudflare", config: ["command": .string("node")]),
            MCPServerDefinition(id: "cloudflare_cloudflare", config: ["serverUrl": .string("https://mcp.cloudflare.com")]),
            MCPServerDefinition(id: "figma", config: ["command": .string("node")]),
            MCPServerDefinition(id: "figma_figma", config: ["serverUrl": .string("https://mcp.figma.com")])
        ]
        let skills = [
            SkillDefinition(id: "real-skill", name: "Real", description: "Real", path: skillDir.path),
            SkillDefinition(id: "uncalled-skill", name: "Uncalled", description: "Unused", path: unusedSkillDir.path)
        ]
        let projects = [
            ProjectProfile(id: "web-app", name: "web-app", path: "/Users/dev/web-app", enabledMCPServerIds: ["cloudflare_cloudflare", "figma_figma"]),
            ProjectProfile(id: "web-app-v2", name: "web-app-v2", path: "/Users/dev/web-app-v2", enabledMCPServerIds: ["figma_figma"]),
            ProjectProfile(id: "my-app", name: "my_app.v2", path: "/Users/dev/my_app.v2", enabledMCPServerIds: ["cloudflare_cloudflare"])
        ]

        let service = ContextUsageService(configuration: .init(
            claudeProjectsRoot: sandbox.appendingPathComponent("claude", isDirectory: true),
            antigravityBrainRoots: [sandbox.appendingPathComponent("brain", isDirectory: true)],
            antigravityMCPSchemaRoots: []
        ))

        let snapshot = await service.computeSnapshot(servers: servers, skills: skills, projects: projects)

        // Underscored MCPs must match full ID, NOT truncated "cloudflare"/"figma"
        XCTAssertEqual(snapshot.mcpStats(for: "cloudflare_cloudflare").calls(inProject: "web-app"), 2)
        XCTAssertEqual(snapshot.mcpStats(for: "cloudflare_cloudflare").calls(inProject: "my-app"), 1)
        XCTAssertEqual(snapshot.mcpStats(for: "cloudflare").totalCalls30d, 0)

        // Exact path boundary: web-app gets 1 figma_figma call (conv-cf); web-app-v2 gets 1 (conv-boundary)
        XCTAssertEqual(snapshot.mcpStats(for: "figma_figma").calls(inProject: "web-app"), 1)
        XCTAssertEqual(snapshot.mcpStats(for: "figma_figma").calls(inProject: "web-app-v2"), 1)
        XCTAssertEqual(snapshot.mcpStats(for: "figma").totalCalls30d, 0)

        // Skill attribution: SYSTEM_MESSAGE listing & run_command must NOT count; read_file + Claude subagent Skill MUST count
        XCTAssertEqual(snapshot.skillStats(for: "uncalled-skill").totalCalls30d, 0)
        XCTAssertEqual(snapshot.skillStats(for: "real-skill").calls(inProject: "web-app"), 1)
        XCTAssertEqual(snapshot.skillStats(for: "real-skill").calls(inProject: "my-app"), 1)

        // Underscored MCPs must NOT be falsely marked dormant
        let webSummary = snapshot.summary(for: projects[0], globalServerIds: [], globalSkillIds: [])
        XCTAssertTrue(webSummary.dormantProjectMCPIds.isEmpty)
    }

    // MARK: - 2. Disk-Persisted Incremental Cache, Zero Cache Wipe on Project Changes & Benchmark

    func testDiskCachedIncrementalUsageScanAndPerformanceBenchmark() async throws {
        let brainRoot = sandbox.appendingPathComponent("bench-brain", isDirectory: true)
        let cacheURL = sandbox.appendingPathComponent("cache/usage_index.json")

        let fileCount = 24
        let fillerLine = "{\"type\":\"GENERIC\",\"content\":\"" + String(repeating: "x", count: 800) + "\"}\n"
        // ~400 KB per file * 24 files = ~9.6 MB corpus
        let fillerBlock = String(repeating: fillerLine, count: 480)

        for idx in 0..<fileCount {
            let logDir = brainRoot.appendingPathComponent("conv-\(idx)/.system_generated/logs", isDirectory: true)
            try fm.createDirectory(at: logDir, withIntermediateDirectories: true)
            let transcript = """
            {"type":"USER_INPUT","content":"Working in /Users/dev/project-\(idx % 6)/Sources/App.swift"}
            \(fillerBlock){"type":"PLANNER_RESPONSE","status":"DONE","tool_calls":[{"name":"mcp_supabase_mcp_query","args":{}}]}
            """
            try transcript.write(to: logDir.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)
        }

        let servers = [MCPServerDefinition(id: "supabase_mcp", config: ["command": .string("npx")])]
        var projects = (0..<40).map { i in
            ProjectProfile(id: "p-\(i)", name: "project-\(i)", path: "/Users/dev/project-\(i)")
        }

        let config = ContextUsageService.Configuration(
            claudeProjectsRoot: nil,
            antigravityBrainRoots: [brainRoot],
            antigravityMCPSchemaRoots: [],
            observationWindowDays: 30,
            cacheFileURL: cacheURL
        )

        // Cold run: streaming scan of ~9.6 MB across 40 projects
        let coldService = ContextUsageService(configuration: config)
        let coldStart = CFAbsoluteTimeGetCurrent()
        let coldSnapshot = await coldService.computeSnapshot(servers: servers, skills: [], projects: projects)
        let coldElapsed = CFAbsoluteTimeGetCurrent() - coldStart

        XCTAssertEqual(coldSnapshot.scannedSessionsCount, fileCount)
        XCTAssertEqual(coldSnapshot.mcpStats(for: "supabase_mcp").totalCalls30d, fileCount)
        let coldStats = await coldService.cacheStats()
        XCTAssertEqual(coldStats.lastParsedFiles, fileCount)
        XCTAssertEqual(coldStats.lastCacheHits, 0)
        XCTAssertTrue(fm.fileExists(atPath: cacheURL.path), "Incremental usage index must be persisted atomically to disk")
        XCTAssertLessThan(coldElapsed, 5.0, "Cold streaming scan of ~10 MB corpus should finish quickly")

        // Warm run in a NEW service instance + added project -> must hit disk cache 100% with 0 re-parses!
        projects.append(ProjectProfile(id: "p-added", name: "project-5-added", path: "/Users/dev/project-5"))
        let warmService = ContextUsageService(configuration: config)
        let warmStart = CFAbsoluteTimeGetCurrent()
        let warmSnapshot = await warmService.computeSnapshot(servers: servers, skills: [], projects: projects)
        let warmElapsed = CFAbsoluteTimeGetCurrent() - warmStart

        let warmStats = await warmService.cacheStats()
        XCTAssertEqual(warmStats.lastParsedFiles, 0, "Adding/removing projects must NEVER wipe or re-parse cached transcripts")
        XCTAssertEqual(warmStats.lastCacheHits, fileCount)
        XCTAssertEqual(warmSnapshot.mcpStats(for: "supabase_mcp").calls(inProject: "p-added"), fileCount / 6)
        XCTAssertLessThan(warmElapsed, 0.5, "Warm disk-cached aggregation should complete in milliseconds")

        // Touch 1 file with extra call -> only 1 file re-parsed
        let touchedFile = brainRoot.appendingPathComponent("conv-0/.system_generated/logs/transcript.jsonl")
        let updatedContent = try String(contentsOf: touchedFile, encoding: .utf8)
            + "\n{\"type\":\"PLANNER_RESPONSE\",\"status\":\"DONE\",\"tool_calls\":[{\"name\":\"mcp_supabase_mcp_query\",\"args\":{}}]}\n"
        try updatedContent.write(to: touchedFile, atomically: true, encoding: .utf8)

        let incSnapshot = await warmService.computeSnapshot(servers: servers, skills: [], projects: projects)
        let incStats = await warmService.cacheStats()
        XCTAssertEqual(incStats.lastParsedFiles, 1)
        XCTAssertEqual(incStats.lastCacheHits, fileCount - 1)
        XCTAssertEqual(incSnapshot.mcpStats(for: "supabase_mcp").totalCalls30d, fileCount + 1)
    }

    // MARK: - 3. Modern Context Budget: Plugin Footprints, 100-Tool Ceiling & Claude Deferred Tool Search

    func testPluginFootprintToolCeilingAndClaudeDeferredToolSearch() async throws {
        let pluginDir = PathConstants.vaultPluginsDirectory.appendingPathComponent("design-kit", isDirectory: true)
        let schemaRoot = sandbox.appendingPathComponent("schemas", isDirectory: true)
        let pluginSchemaDir = schemaRoot.appendingPathComponent("design-kit_figma-bundled", isDirectory: true)
        let heavyMCPSchemaDir = schemaRoot.appendingPathComponent("mega-mcp", isDirectory: true)

        for dir in [pluginDir, pluginSchemaDir, heavyMCPSchemaDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let mcpPayload = try JSONSerialization.data(withJSONObject: [
            "mcpServers": ["figma-bundled": ["serverUrl": "https://mcp.figma.com/mcp"]]
        ])
        try mcpPayload.write(to: pluginDir.appendingPathComponent("mcp_config.json"))

        // 45 tools in plugin-bundled MCP + 45 tools in standalone mega-mcp = 90 tools (near ceiling)
        let largeSchema = String(repeating: "a", count: 2_000) // ~500 eager tokens per tool
        for i in 0..<45 {
            try largeSchema.write(to: pluginSchemaDir.appendingPathComponent("t\(i).json"), atomically: true, encoding: .utf8)
            try largeSchema.write(to: heavyMCPSchemaDir.appendingPathComponent("m\(i).json"), atomically: true, encoding: .utf8)
        }

        let plugin = PluginDefinition(id: "design-kit", name: "Design Kit", path: pluginDir.path, hasMCP: true, hasSkills: false)
        let megaServer = MCPServerDefinition(id: "mega-mcp", config: ["command": .string("node")])
        let extraServer = MCPServerDefinition(id: "extra-mcp", config: ["command": .string("node")])
        let extraSchemaDir = schemaRoot.appendingPathComponent("extra-mcp", isDirectory: true)
        try fm.createDirectory(at: extraSchemaDir, withIntermediateDirectories: true)
        for i in 0..<15 {
            try largeSchema.write(to: extraSchemaDir.appendingPathComponent("e\(i).json"), atomically: true, encoding: .utf8)
        }

        let projNear = ProjectProfile(
            id: "near",
            name: "Near",
            path: "/Users/dev/near",
            enabledMCPServerIds: ["mega-mcp"],
            enabledPluginIds: ["design-kit"]
        )
        let projOver = ProjectProfile(
            id: "over",
            name: "Over",
            path: "/Users/dev/over",
            enabledMCPServerIds: ["mega-mcp", "extra-mcp"],
            enabledPluginIds: ["design-kit"]
        )

        let service = ContextUsageService(configuration: .init(
            claudeProjectsRoot: nil,
            antigravityBrainRoots: [],
            antigravityMCPSchemaRoots: [schemaRoot]
        ))

        let snapshot = await service.computeSnapshot(
            servers: [megaServer, extraServer],
            skills: [],
            projects: [projNear, projOver],
            plugins: [plugin]
        )

        let nearSummary = snapshot.summary(for: projNear, globalServerIds: [], globalSkillIds: [], globalPluginIds: [])
        XCTAssertEqual(nearSummary.activePluginCount, 1)
        XCTAssertEqual(nearSummary.dormantProjectPluginIds, ["design-kit"])
        XCTAssertEqual(nearSummary.antigravityToolCount, 90)
        XCTAssertEqual(nearSummary.antigravityToolLimit, 100)
        XCTAssertTrue(nearSummary.isNearToolCeiling)
        XCTAssertFalse(nearSummary.isOverToolCeiling)
        XCTAssertEqual(nearSummary.health, .heavy)

        // Claude Code deferred Tool Search kicks in when eager schemas exceed 10k tokens
        XCTAssertTrue(nearSummary.isClaudeToolSearchDeferred)
        XCTAssertGreaterThan(nearSummary.claudeEagerStartupTokens, 40_000)
        XCTAssertEqual(nearSummary.claudeStartupTokens, nearSummary.claudeDeferredStartupTokens)
        XCTAssertLessThan(nearSummary.claudeStartupTokens, 3_000)

        let overSummary = snapshot.summary(for: projOver, globalServerIds: [], globalSkillIds: [], globalPluginIds: [])
        XCTAssertEqual(overSummary.antigravityToolCount, 105)
        XCTAssertFalse(overSummary.isNearToolCeiling)
        XCTAssertTrue(overSummary.isOverToolCeiling)
        XCTAssertEqual(overSummary.health, .bloated)
    }

    // MARK: - 4. LiveAgentPulseService Tail-Only Parsing (Running / WaitingForApproval / Completed / Idle)

    func testLiveAgentPulseServiceTailParsingAcrossHarnesses() async throws {
        // Default config under XCTest must be a safe no-op
        let defaultPulse = LiveAgentPulseService()
        let emptyPulses = await defaultPulse.scanActiveSessions()
        XCTAssertTrue(emptyPulses.isEmpty)
        XCTAssertFalse(LiveAgentPulseService.preferredAppIdentifiers(for: .antigravity).isEmpty)
        XCTAssertFalse(LiveAgentPulseService.preferredAppIdentifiers(for: .claudeCode).isEmpty)
        XCTAssertFalse(LiveAgentPulseService.preferredAppIdentifiers(for: .openCode).isEmpty)

        let now = Date()
        let brainRoot = sandbox.appendingPathComponent("pulse-brain", isDirectory: true)
        let claudeRoot = sandbox.appendingPathComponent("pulse-claude", isDirectory: true)
        let openCodeRoot = sandbox.appendingPathComponent("pulse-opencode", isDirectory: true)

        // 1. Large (> 1 MB) Antigravity transcript ending in ask_question -> .waitingForApproval (tail-only seek!)
        let agyApprovalDir = brainRoot.appendingPathComponent("conv-approve/.system_generated/logs", isDirectory: true)
        try fm.createDirectory(at: agyApprovalDir, withIntermediateDirectories: true)
        let bigPadding = String(repeating: "{\"type\":\"GENERIC\",\"content\":\"\(String(repeating: "p", count: 500))\"}\n", count: 2_200)
        let agyApprovalTail = """
        {"type":"USER_INPUT","content":"Check /Users/dev/alpha-proj/Sources/Main.swift"}
        {"type":"PLANNER_RESPONSE","status":"DONE","model":"gemini-2.5-pro","input_tokens":50000,"cache_read_tokens":200000,"tool_calls":[{"name":"ask_question","args":{"questions":"Proceed?"}}]}
        """
        let agyApprovalURL = agyApprovalDir.appendingPathComponent("transcript.jsonl")
        try (bigPadding + agyApprovalTail).write(to: agyApprovalURL, atomically: true, encoding: .utf8)

        // 2. Antigravity transcript with in-flight tool call (even 45s old) -> .running
        let agyRunningDir = brainRoot.appendingPathComponent("conv-running", isDirectory: true)
        try fm.createDirectory(at: agyRunningDir, withIntermediateDirectories: true)
        let agyRunningURL = agyRunningDir.appendingPathComponent("transcript.jsonl")
        try """
        {"type":"USER_INPUT","content":"Build /Users/dev/alpha-proj"}
        {"type":"PLANNER_RESPONSE","status":"RUNNING","tool_calls":[{"name":"run_command","args":{"toolSummary":"Running swift test"}}]}
        """.write(to: agyRunningURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-45)], ofItemAtPath: agyRunningURL.path)

        // 3. Claude Code completed session (90s ago, end_turn, 35% context)
        let claudeProjDir = claudeRoot.appendingPathComponent("-Users-dev-beta-proj", isDirectory: true)
        try fm.createDirectory(at: claudeProjDir, withIntermediateDirectories: true)
        let claudeDoneURL = claudeProjDir.appendingPathComponent("sess-done.jsonl")
        try """
        {"type":"assistant","cwd":"/Users/dev/beta-proj","message":{"model":"claude-sonnet-4","stop_reason":"end_turn","usage":{"input_tokens":10000,"cache_read_input_tokens":60000},"content":[{"type":"text","text":"All set."}]}}
        """.write(to: claudeDoneURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-90)], ofItemAtPath: claudeDoneURL.path)

        // 4. Claude Code idle session (8 minutes ago) + stale session (25 minutes ago, excluded)
        let claudeIdleURL = claudeProjDir.appendingPathComponent("sess-idle.jsonl")
        try """
        {"type":"assistant","cwd":"/Users/dev/beta-proj","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"Idle."}]}}
        """.write(to: claudeIdleURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-480)], ofItemAtPath: claudeIdleURL.path)

        let claudeOldURL = claudeProjDir.appendingPathComponent("sess-old.jsonl")
        try "{\"type\":\"result\"}\n".write(to: claudeOldURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-1_500)], ofItemAtPath: claudeOldURL.path)

        // 5. OpenCode file-based session running
        let openCodeSessionsDir = openCodeRoot.appendingPathComponent("sessions", isDirectory: true)
        try fm.createDirectory(at: openCodeSessionsDir, withIntermediateDirectories: true)
        let openCodeURL = openCodeSessionsDir.appendingPathComponent("oc-1.json")
        try """
        {"directory":"/Users/dev/alpha-proj","status":"running","title":"Refactor parser","contextPercent":42}
        """.write(to: openCodeURL, atomically: true, encoding: .utf8)

        let projects = [
            ProjectProfile(id: "alpha", name: "AlphaProj", path: "/Users/dev/alpha-proj"),
            ProjectProfile(id: "beta", name: "BetaProj", path: "/Users/dev/beta-proj")
        ]

        let pulseService = LiveAgentPulseService(configuration: .init(
            antigravityBrainRoots: [brainRoot],
            claudeProjectsRoot: claudeRoot,
            openCodeDataRoot: openCodeRoot
        ))

        let start = CFAbsoluteTimeGetCurrent()
        let pulses = await pulseService.scanActiveSessions(projects: projects, now: now)
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        XCTAssertLessThan(elapsed, 0.5, "Tail-only pulse scan must never read full multi-MB files")
        XCTAssertEqual(pulses.count, 5, "Old 25m session must be excluded")

        // Sorted by urgency: waitingForApproval first
        XCTAssertEqual(pulses.first?.id, "antigravity:conv-approve")
        XCTAssertEqual(pulses.first?.status, .waitingForApproval)
        XCTAssertEqual(pulses.first?.projectName, "AlphaProj")
        XCTAssertEqual(pulses.first?.estimatedContextPercent, 25)

        let runningPulse = try XCTUnwrap(pulses.first(where: { $0.id == "antigravity:conv-running" }))
        XCTAssertEqual(runningPulse.status, .running)
        XCTAssertEqual(runningPulse.lastActionSummary, "Running swift test")

        let completedPulse = try XCTUnwrap(pulses.first(where: { $0.id == "claude:sess-done" }))
        XCTAssertEqual(completedPulse.status, .completed)
        XCTAssertEqual(completedPulse.projectName, "BetaProj")
        XCTAssertEqual(completedPulse.estimatedContextPercent, 35)

        let idlePulse = try XCTUnwrap(pulses.first(where: { $0.id == "claude:sess-idle" }))
        XCTAssertEqual(idlePulse.status, .idle)

        let ocPulse = try XCTUnwrap(pulses.first(where: { $0.id == "opencode:oc-1" }))
        XCTAssertEqual(ocPulse.harness, .openCode)
        XCTAssertEqual(ocPulse.status, .running)
        XCTAssertEqual(ocPulse.estimatedContextPercent, 42)
    }

    // MARK: - 5. Plugin-Bundled MCP Non-Drift & .claude/skills/ Broken Symlink Audit

    func testPluginBundledMCPCausesZeroFalseDriftAndAuditsClaudeBrokenSymlinks() async throws {
        let projectURL = projectsRoot.appendingPathComponent("CleanPluginApp", isDirectory: true)
        try fm.createDirectory(at: projectURL, withIntermediateDirectories: true)
        try ".agents/plugins/agy-manager/\n".write(
            to: projectURL.appendingPathComponent(".gitignore"),
            atomically: true,
            encoding: .utf8
        )

        let pluginDir = PathConstants.vaultPluginsDirectory.appendingPathComponent("mobbin", isDirectory: true)
        try fm.createDirectory(at: pluginDir, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["name": "mobbin"]).write(to: pluginDir.appendingPathComponent("plugin.json"))
        try JSONSerialization.data(withJSONObject: [
            "mcpServers": ["mobbin": ["serverUrl": "https://api.mobbin.com/mcp"]]
        ]).write(to: pluginDir.appendingPathComponent("mcp_config.json"))

        let mobbinPlugin = PluginDefinition(id: "mobbin", name: "Mobbin", path: pluginDir.path, hasMCP: true, hasSkills: false)
        let mobbinServer = MCPServerDefinition(id: "mobbin", config: ["serverUrl": .string("https://api.mobbin.com/mcp")])
        let xcodeServer = MCPServerDefinition(id: "xcode", config: ["command": .string("/usr/bin/xcrun")])

        // Sync both Global Core (with mobbin plugin + overlapping mobbin global server + xcode)
        // and Project (with mobbin plugin + xcode)
        let project = ProjectProfile(
            id: "clean-plugin",
            name: "CleanPluginApp",
            path: projectURL.path,
            enabledMCPServerIds: ["mobbin", "xcode"],
            enabledPluginIds: ["mobbin"]
        )

        let syncEngine = SyncEngine()
        try await syncEngine.syncAll(
            servers: [mobbinServer, xcodeServer],
            globalServerIds: ["mobbin", "xcode"],
            skills: [],
            globalSkillIds: [],
            plugins: [mobbinPlugin],
            globalPluginIds: ["mobbin"],
            projects: [project]
        )

        // ProjectAuditService.auditManifest must report .passed (even with 1-arg call!) because mobbin is plugin-bundled
        let auditService = ProjectAuditService()
        let manifest1Arg = auditService.auditManifest(project: project)
        XCTAssertEqual(manifest1Arg.status, .passed, "1-arg auditManifest must exclude plugin-bundled MCPs: \(manifest1Arg.detail)")
        let manifestFull = auditService.auditManifest(project: project, servers: [mobbinServer, xcodeServer], plugins: [mobbinPlugin])
        XCTAssertEqual(manifestFull.status, .passed)

        // MCPDiagnosticsService.detectDrift must NOT report bogus agy-mcp-disabled, claude-mcp-missing, or manifest drift
        let diag = MCPDiagnosticsService()
        let drift = diag.detectDrift(
            servers: [mobbinServer, xcodeServer],
            globalServerIds: ["mobbin", "xcode"],
            skills: [],
            globalSkillIds: [],
            projects: [project],
            plugins: [mobbinPlugin],
            globalPluginIds: ["mobbin"]
        )
        XCTAssertFalse(drift.issues.contains(where: { $0.id.contains("agy-mcp-disabled:mobbin") }))
        XCTAssertFalse(drift.issues.contains(where: { $0.id.contains("claude-mcp-missing:mobbin") }))
        XCTAssertFalse(drift.issues.contains(where: { $0.id == "drift:proj:clean-plugin:manifest" }))

        // Broken symlink in <project>/.claude/skills/ must be flagged by auditSymlinks
        let claudeSkillsDir = projectURL.appendingPathComponent(".claude/skills", isDirectory: true)
        try fm.createDirectory(at: claudeSkillsDir, withIntermediateDirectories: true)
        let brokenLink = claudeSkillsDir.appendingPathComponent("ghost-skill")
        try fm.createSymbolicLink(atPath: brokenLink.path, withDestinationPath: "/nonexistent/vault/skills/ghost-skill")

        let symlinkAudit = auditService.auditSymlinks(project: project)
        XCTAssertEqual(symlinkAudit.status, .warning)
        XCTAssertTrue(symlinkAudit.detail.contains(".claude/skills/ghost-skill"))
    }

    // MARK: - 6. Proactive Guardrails Detection & Safe 1-Click Remediation (All 7 Categories)

    func testProactiveGuardrailsDetectionAndSafeFixes() throws {
        let now = Date()
        let diag = MCPDiagnosticsService()
        let liveProjectDir = projectsRoot.appendingPathComponent("LiveRepo", isDirectory: true)
        try fm.createDirectory(at: liveProjectDir, withIntermediateDirectories: true)

        // (1) Expired OAuth token (non-refreshable critical + never leak token secret)
        let secretAccess = "ya29.TOP_SECRET_OAUTH_TOKEN_999"
        let oauthFile = PathConstants.engineMCPOAuthTokensFile
        try fm.createDirectory(at: oauthFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let expiredISO = ISO8601DateFormatter().string(from: now.addingTimeInterval(-3_600))
        let oauthJSON: [String: Any] = [
            "https://mcp.expired.example.com/mcp": [
                "token": ["access_token": secretAccess, "expiry": expiredISO]
            ]
        ]
        try PathConstants.writeSecureData(try JSONSerialization.data(withJSONObject: oauthJSON), to: oauthFile, permissions: 0o600)

        // (2) Broken Claude Code hook & broken Antigravity hook
        let claudeSettings = PathConstants.claudeSettingsFile
        try fm.createDirectory(at: claudeSettings.deletingLastPathComponent(), withIntermediateDirectories: true)
        let claudeSettingsJSON: [String: Any] = [
            "hooks": [
                "SessionStart": [[
                    "hooks": [["type": "command", "command": "/nonexistent/missing_claude_hook.py"]]
                ]]
            ]
        ]
        try JSONSerialization.data(withJSONObject: claudeSettingsJSON).write(to: claudeSettings)

        let agyHooksFile = PathConstants.globalConfigDirectory.appendingPathComponent("hooks.json")
        try fm.createDirectory(at: agyHooksFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let agyHooksJSON: [String: Any] = [
            "PreToolUse": [["command": "bash /nonexistent/missing_agy_hook.sh"]]
        ]
        try JSONSerialization.data(withJSONObject: agyHooksJSON).write(to: agyHooksFile)

        // (3) World-readable 0644 secret-bearing MCP backup file
        let leakyBackup = PathConstants.globalConfigDirectory.appendingPathComponent("mcp_config.json.bak")
        try "{\"mcpServers\":{}}".write(to: leakyBackup, atomically: true, encoding: .utf8)
        _ = Darwin.chmod(leakyBackup.path, 0o644)

        // (4) Broken symlinks in ~/.gemini/config/skills/, ~/.claude/skills/, ~/.agents/skills/
        let skillDirs = [
            PathConstants.globalSkillsDirectory,
            PathConstants.claudeGlobalSkillsDirectory,
            PathConstants.effectiveHomeDirectory.appendingPathComponent(".agents/skills", isDirectory: true)
        ]
        var brokenSymlinkPaths: [String] = []
        for (idx, dir) in skillDirs.enumerated() {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let link = dir.appendingPathComponent("broken-\(idx)")
            try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "/nonexistent/target-\(idx)")
            brokenSymlinkPaths.append(link.path)
        }

        // (5) Stale deleted project in ~/.claude.json AND ~/.gemini/config/projects/
        let deadProjectPath = projectsRoot.appendingPathComponent("DeletedGhostRepo").path
        let claudeConfig = PathConstants.claudeConfigFile
        let claudeJSON: [String: Any] = [
            "mcpServers": ["shared-mcp": ["type": "http", "url": "https://shared.example.com/mcp"]],
            "projects": [
                liveProjectDir.path: ["mcpServers": ["shared-mcp": ["type": "http", "url": "https://shared.example.com/mcp"]]],
                deadProjectPath: ["mcpServers": [:]]
            ]
        ]
        try PathConstants.writeSecureData(try JSONSerialization.data(withJSONObject: claudeJSON), to: claudeConfig, permissions: 0o600)

        let geminiProjectsDir = PathConstants.globalProjectsDirectory
        try fm.createDirectory(at: geminiProjectsDir, withIntermediateDirectories: true)
        let staleGeminiProjFile = geminiProjectsDir.appendingPathComponent("dead-uuid.json")
        let staleGeminiJSON: [String: Any] = [
            "id": "dead-uuid",
            "name": "DeletedGhostRepo",
            "projectResources": [
                "resources": [["gitFolder": ["folderUri": "file://\(deadProjectPath)"]]]
            ]
        ]
        try JSONSerialization.data(withJSONObject: staleGeminiJSON).write(to: staleGeminiProjFile)

        // (6) Duplicate MCP in <project>/.mcp.json overlapping ~/.claude.json
        let dotMCP = liveProjectDir.appendingPathComponent(".mcp.json")
        try JSONSerialization.data(withJSONObject: [
            "mcpServers": ["shared-mcp": ["url": "https://shared.example.com/mcp"]]
        ]).write(to: dotMCP)

        // (7) Antigravity 100-tool ceiling via ContextUsageSnapshot (102 tools -> critical)
        let liveProj = ProjectProfile(id: "live", name: "LiveRepo", path: liveProjectDir.path, enabledMCPServerIds: ["huge-mcp"])
        let snapshot = ContextUsageSnapshot(
            mcpFootprints: [
                "huge-mcp": ResourceFootprint(antigravityStartupTokens: 700, claudeStartupTokens: 20_000, onDemandTokens: 20_000, toolCount: 102)
            ]
        )

        let issues = diag.scanGuardrails(
            servers: [MCPServerDefinition(id: "huge-mcp", config: ["command": .string("node")])],
            globalServerIds: [],
            skills: [],
            globalSkillIds: [],
            projects: [liveProj],
            plugins: [],
            globalPluginIds: [],
            contextSnapshot: snapshot,
            referenceDate: now
        )

        // Assert all 7 categories detected
        let categories = Set(issues.map(\.category))
        XCTAssertTrue(categories.contains(.oauthToken))
        XCTAssertTrue(categories.contains(.brokenHook))
        XCTAssertTrue(categories.contains(.secretPermissions))
        XCTAssertTrue(categories.contains(.brokenSymlink))
        XCTAssertTrue(categories.contains(.staleProject))
        XCTAssertTrue(categories.contains(.toolCeiling))
        XCTAssertTrue(categories.contains(.duplicateMCP))

        // Ensure zero secret leakage
        for issue in issues {
            XCTAssertFalse(issue.detail.contains(secretAccess))
            XCTAssertFalse(issue.title.contains(secretAccess))
        }

        // Verify broken hooks found for BOTH Claude Code and Antigravity
        let hookIssues = issues.filter { $0.category == .brokenHook }
        XCTAssertEqual(hookIssues.count, 2)

        // Verify tool ceiling severity is .critical for 102 tools
        let ceilingIssue = try XCTUnwrap(issues.first(where: { $0.category == .toolCeiling }))
        XCTAssertEqual(ceilingIssue.severity, .critical)

        // Apply 1-click fixes for chmod600, broken symlinks, stale Claude project, stale Gemini project
        let fixableIssues = issues.filter { $0.fixKind != nil }
        XCTAssertEqual(fixableIssues.count, 6, "Expected 1 chmod + 3 broken symlinks + 1 stale Claude project + 1 stale Gemini project")

        for issue in fixableIssues {
            let res = diag.applyGuardrailFix(issue)
            XCTAssertTrue(res.succeeded, "Fix failed for \(issue.id): \(res.message)")
            if issue.category == .staleProject {
                let backupPath = try XCTUnwrap(res.backupPath, "Stale project prune MUST create a backup first")
                XCTAssertTrue(fm.fileExists(atPath: backupPath))
                let bAttrs = try fm.attributesOfItem(atPath: backupPath)
                let bMode = ((bAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o777
                XCTAssertEqual(bMode, 0o600)
            }
        }

        // Verify post-fix disk state
        let bakAttrs = try fm.attributesOfItem(atPath: leakyBackup.path)
        let bakMode = ((bakAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o777
        XCTAssertEqual(bakMode, 0o600)

        for linkPath in brokenSymlinkPaths {
            XCTAssertNil(try? fm.destinationOfSymbolicLink(atPath: linkPath))
        }

        XCTAssertFalse(fm.fileExists(atPath: staleGeminiProjFile.path))
        let updatedClaudeData = try Data(contentsOf: claudeConfig)
        let updatedClaudeJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: updatedClaudeData) as? [String: Any])
        let remainingProjects = try XCTUnwrap(updatedClaudeJSON["projects"] as? [String: Any])
        XCTAssertNil(remainingProjects[deadProjectPath], "Deleted project must be pruned")
        XCTAssertNotNil(remainingProjects[liveProjectDir.path], "Live project must be preserved")

        // Re-scan: fixable categories must now be clean!
        let postFixIssues = diag.scanGuardrails(
            servers: [MCPServerDefinition(id: "huge-mcp", config: ["command": .string("node")])],
            projects: [liveProj],
            contextSnapshot: snapshot,
            referenceDate: now
        )
        XCTAssertTrue(postFixIssues.filter { $0.category == .secretPermissions }.isEmpty)
        XCTAssertTrue(postFixIssues.filter { $0.category == .brokenSymlink }.isEmpty)
        XCTAssertTrue(postFixIssues.filter { $0.category == .staleProject }.isEmpty)

        // Safety refusals: never delete a real directory, valid symlink, or still-existing project
        let realSkillDir = PathConstants.globalSkillsDirectory.appendingPathComponent("real-skill-dir", isDirectory: true)
        try fm.createDirectory(at: realSkillDir, withIntermediateDirectories: true)
        let validSymlink = PathConstants.claudeGlobalSkillsDirectory.appendingPathComponent("valid-link")
        try fm.createSymbolicLink(at: validSymlink, withDestinationURL: realSkillDir)

        XCTAssertFalse(diag.applyGuardrailFix(.pruneBrokenSymlink(path: realSkillDir.path)).succeeded)
        XCTAssertTrue(fm.fileExists(atPath: realSkillDir.path))
        XCTAssertFalse(diag.applyGuardrailFix(.pruneBrokenSymlink(path: validSymlink.path)).succeeded)
        XCTAssertTrue(fm.fileExists(atPath: validSymlink.path))
        XCTAssertFalse(diag.applyGuardrailFix(.pruneStaleClaudeProject(
            claudeConfigPath: claudeConfig.path,
            projectPath: liveProjectDir.path
        )).succeeded)

        // Warning-level (85..<100) Antigravity tool ceiling check
        let nearSnapshot = ContextUsageSnapshot(
            mcpFootprints: [
                "near-mcp": ResourceFootprint(antigravityStartupTokens: 560, claudeStartupTokens: 15_000, onDemandTokens: 15_000, toolCount: 90)
            ]
        )
        let nearIssues = diag.scanGuardrails(
            servers: [MCPServerDefinition(id: "near-mcp", config: ["command": .string("node")])],
            globalServerIds: ["near-mcp"],
            contextSnapshot: nearSnapshot,
            referenceDate: now
        )
        let nearCeiling = try XCTUnwrap(nearIssues.first(where: { $0.category == .toolCeiling }))
        XCTAssertEqual(nearCeiling.severity, .warning)
    }

    // MARK: - 7. OpenCode SQLite & Claude Code Approval Prompt Detection

    func testOpenCodeSQLiteAndClaudeApprovalPulseDetection() async throws {
        let now = Date()
        let claudeRoot = sandbox.appendingPathComponent("pulse-claude-approval", isDirectory: true)
        let claudeProj = claudeRoot.appendingPathComponent("-Users-dev-gamma", isDirectory: true)
        try fm.createDirectory(at: claudeProj, withIntermediateDirectories: true)

        let claudeAskURL = claudeProj.appendingPathComponent("sess-ask.jsonl")
        try """
        {"type":"assistant","cwd":"/Users/dev/gamma","message":{"model":"claude-sonnet-4","stop_reason":"tool_use","usage":{"input_tokens":40000},"content":[{"type":"tool_use","name":"AskUserQuestion","input":{"question":"Deploy to prod?"}}]}}
        """.write(to: claudeAskURL, atomically: true, encoding: .utf8)

        let openCodeRoot = sandbox.appendingPathComponent("pulse-opencode-db", isDirectory: true)
        try fm.createDirectory(at: openCodeRoot, withIntermediateDirectories: true)
        let dbURL = openCodeRoot.appendingPathComponent("opencode.db")

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let createSQL = """
        CREATE TABLE session_v2 (
            id TEXT PRIMARY KEY,
            directory TEXT,
            title TEXT,
            model TEXT,
            tokens_input INTEGER,
            tokens_cache_read INTEGER,
            permission TEXT,
            time_updated INTEGER,
            time_busy INTEGER,
            time_idle INTEGER,
            idle_outcome TEXT
        );
        """
        XCTAssertEqual(sqlite3_exec(db, createSQL, nil, nil, nil), SQLITE_OK)
        let nowMs = Int64((now.timeIntervalSince1970 * 1_000.0).rounded())
        let insertSQL = """
        INSERT INTO session_v2 VALUES (
            'oc-sql-1', '/Users/dev/gamma', 'Fix SQLite pulse', 'claude-sonnet',
            30000, 10000, '{"tool":"bash"}', \(nowMs), \(nowMs), 0, ''
        );
        """
        XCTAssertEqual(sqlite3_exec(db, insertSQL, nil, nil, nil), SQLITE_OK)

        let pulseService = LiveAgentPulseService(configuration: .init(
            antigravityBrainRoots: [],
            claudeProjectsRoot: claudeRoot,
            openCodeDataRoot: openCodeRoot
        ))
        let pulses = await pulseService.scanActiveSessions(
            projects: [ProjectProfile(id: "gamma", name: "Gamma", path: "/Users/dev/gamma")],
            now: now
        )

        XCTAssertEqual(pulses.count, 2)
        let claudeAsk = try XCTUnwrap(pulses.first(where: { $0.id == "claude:sess-ask" }))
        XCTAssertEqual(claudeAsk.status, .waitingForApproval)
        XCTAssertEqual(claudeAsk.estimatedContextPercent, 20)

        let ocSQL = try XCTUnwrap(pulses.first(where: { $0.id == "opencode:oc-sql-1" }))
        XCTAssertEqual(ocSQL.harness, .openCode)
        XCTAssertEqual(ocSQL.status, .waitingForApproval)
        XCTAssertEqual(ocSQL.projectName, "Gamma")
        XCTAssertEqual(ocSQL.estimatedContextPercent, 20)
    }
}
