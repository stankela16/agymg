import Foundation
import AppKit
import Darwin

public struct CLIExecutionResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32 = 0, stdout: String = "", stderr: String = "") {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public struct CLISafeResourceItem: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let category: String?
    public let description: String?

    public init(id: String, name: String, category: String? = nil, description: String? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.description = description
    }
}

public struct CLIBriefProjectSection: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let path: String
    public let isRegistered: Bool
    public let stackLabels: [String]
    public let isEmptyProjectSetup: Bool
}

public struct CLIBriefActiveSection: Codable, Sendable, Equatable {
    public let projectMCPs: [CLISafeResourceItem]
    public let globalMCPs: [CLISafeResourceItem]
    public let projectSkills: [CLISafeResourceItem]
    public let localSkills: [CLISafeResourceItem]
    public let globalSkills: [CLISafeResourceItem]
    public let projectPlugins: [CLISafeResourceItem]
    public let globalPlugins: [CLISafeResourceItem]
}

public struct CLIBriefCatalogSection: Codable, Sendable, Equatable {
    public let inactiveMCPs: [CLISafeResourceItem]
    public let inactiveSkills: [CLISafeResourceItem]
    public let inactivePlugins: [CLISafeResourceItem]
}

public struct CLIBriefResponse: Codable, Sendable, Equatable {
    public let project: CLIBriefProjectSection
    public let active: CLIBriefActiveSection
    public let recommendations: [ResourceRecommendation]
    public let vaultCatalog: CLIBriefCatalogSection
}

public struct CLISetResponse: Codable, Sendable, Equatable {
    public let scope: String
    public let targetId: String
    public let targetPath: String?
    public let enabledMCPs: [String]
    public let disabledMCPs: [String]
    public let enabledSkills: [String]
    public let disabledSkills: [String]
    public let enabledPlugins: [String]
    public let disabledPlugins: [String]
    public let unknownIds: [String]
    public let skippedDuplicateMCPs: [String]
    public let requiresSessionReloadForMCP: Bool
    public let message: String

    public init(
        scope: String,
        targetId: String,
        targetPath: String?,
        enabledMCPs: [String],
        disabledMCPs: [String],
        enabledSkills: [String],
        disabledSkills: [String],
        enabledPlugins: [String],
        disabledPlugins: [String],
        unknownIds: [String],
        skippedDuplicateMCPs: [String] = [],
        requiresSessionReloadForMCP: Bool,
        message: String
    ) {
        self.scope = scope
        self.targetId = targetId
        self.targetPath = targetPath
        self.enabledMCPs = enabledMCPs
        self.disabledMCPs = disabledMCPs
        self.enabledSkills = enabledSkills
        self.disabledSkills = disabledSkills
        self.enabledPlugins = enabledPlugins
        self.disabledPlugins = disabledPlugins
        self.unknownIds = unknownIds
        self.skippedDuplicateMCPs = skippedDuplicateMCPs
        self.requiresSessionReloadForMCP = requiresSessionReloadForMCP
        self.message = message
    }
}

public struct CLIStatusCounts: Codable, Sendable, Equatable {
    public let mcps: Int
    public let skills: Int
    public let plugins: Int
    public let projects: Int?

    public init(mcps: Int, skills: Int, plugins: Int, projects: Int? = nil) {
        self.mcps = mcps
        self.skills = skills
        self.plugins = plugins
        self.projects = projects
    }
}

public struct CLIStatusProjectSummary: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let path: String
    public let isRegistered: Bool
    public let activeMCPs: Int
    public let activeSkills: Int
    public let localSkills: Int
    public let activePlugins: Int

    public init(
        id: String,
        name: String,
        path: String,
        isRegistered: Bool,
        activeMCPs: Int,
        activeSkills: Int,
        localSkills: Int,
        activePlugins: Int
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.isRegistered = isRegistered
        self.activeMCPs = activeMCPs
        self.activeSkills = activeSkills
        self.localSkills = localSkills
        self.activePlugins = activePlugins
    }
}

public struct CLIStatusHealthSummary: Codable, Sendable, Equatable {
    public let status: String
    public let errorCount: Int
    public let warningCount: Int
    public let driftCount: Int

    public init(status: String, errorCount: Int, warningCount: Int, driftCount: Int) {
        self.status = status
        self.errorCount = errorCount
        self.warningCount = warningCount
        self.driftCount = driftCount
    }
}

public struct CLIStatusResponse: Codable, Sendable, Equatable {
    public let version: String
    public let vaultPath: String
    public let vaultCounts: CLIStatusCounts
    public let globalActive: CLIStatusCounts
    public let project: CLIStatusProjectSummary?
    public let health: CLIStatusHealthSummary

    public init(
        version: String,
        vaultPath: String,
        vaultCounts: CLIStatusCounts,
        globalActive: CLIStatusCounts,
        project: CLIStatusProjectSummary?,
        health: CLIStatusHealthSummary
    ) {
        self.version = version
        self.vaultPath = vaultPath
        self.vaultCounts = vaultCounts
        self.globalActive = globalActive
        self.project = project
        self.health = health
    }
}

public struct CLIListResourceItem: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let category: String?
    public let detail: String?
    public let scope: String
    public let isGlobal: Bool
    public let isProjectActive: Bool
    public let projectCount: Int

    public init(
        id: String,
        name: String,
        category: String? = nil,
        detail: String? = nil,
        scope: String,
        isGlobal: Bool,
        isProjectActive: Bool,
        projectCount: Int
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.detail = detail
        self.scope = scope
        self.isGlobal = isGlobal
        self.isProjectActive = isProjectActive
        self.projectCount = projectCount
    }
}

public struct CLIListProjectItem: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let path: String
    public let mcpCount: Int
    public let skillCount: Int
    public let pluginCount: Int

    public init(id: String, name: String, path: String, mcpCount: Int, skillCount: Int, pluginCount: Int) {
        self.id = id
        self.name = name
        self.path = path
        self.mcpCount = mcpCount
        self.skillCount = skillCount
        self.pluginCount = pluginCount
    }
}

public struct CLIListResponse: Codable, Sendable, Equatable {
    public let filter: String
    public let projectId: String?
    public let projectPath: String?
    public let mcps: [CLIListResourceItem]
    public let skills: [CLIListResourceItem]
    public let plugins: [CLIListResourceItem]
    public let projects: [CLIListProjectItem]

    public init(
        filter: String,
        projectId: String?,
        projectPath: String?,
        mcps: [CLIListResourceItem],
        skills: [CLIListResourceItem],
        plugins: [CLIListResourceItem],
        projects: [CLIListProjectItem]
    ) {
        self.filter = filter
        self.projectId = projectId
        self.projectPath = projectPath
        self.mcps = mcps
        self.skills = skills
        self.plugins = plugins
        self.projects = projects
    }
}

public struct CLISyncResponse: Codable, Sendable, Equatable {
    public let scope: String
    public let targetPath: String?
    public let syncedGlobal: Bool
    public let syncedProjects: [String]
    public let skippedProjects: [String]
    public let errors: [String]
    public let status: String

    public init(
        scope: String,
        targetPath: String?,
        syncedGlobal: Bool,
        syncedProjects: [String],
        skippedProjects: [String],
        errors: [String],
        status: String
    ) {
        self.scope = scope
        self.targetPath = targetPath
        self.syncedGlobal = syncedGlobal
        self.syncedProjects = syncedProjects
        self.skippedProjects = skippedProjects
        self.errors = errors
        self.status = status
    }
}

public struct CLIHealthResponse: Codable, Sendable, Equatable {
    public let status: String
    public let errorCount: Int
    public let warningCount: Int
    public let driftCount: Int
    public let p0Errors: [String]
    public let warnings: [String]
    public let doctor: CLIDoctorResponse
    public let guardrails: [GuardrailIssue]
    public let fixResults: [GuardrailFixResult]

    public init(
        status: String,
        errorCount: Int,
        warningCount: Int,
        driftCount: Int,
        p0Errors: [String],
        warnings: [String],
        doctor: CLIDoctorResponse,
        guardrails: [GuardrailIssue] = [],
        fixResults: [GuardrailFixResult] = []
    ) {
        self.status = status
        self.errorCount = errorCount
        self.warningCount = warningCount
        self.driftCount = driftCount
        self.p0Errors = p0Errors
        self.warnings = warnings
        self.doctor = doctor
        self.guardrails = guardrails
        self.fixResults = fixResults
    }
}

public enum CLIRunner {
    public static var currentVersion: String {
        if Bundle.main.bundleURL.pathExtension == "app",
           let bundled = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
           !bundled.isEmpty {
            return bundled
        }
        return PathConstants.appVersion
    }

    public static let supportedSubcommands: Set<String> = [
        "status",
        "list",
        "sync",
        "health",
        "brief",
        "set",
        "doctor",
        "import-skill",
        "hook-session-start",
        "install-app",
        "uninstall",
        "help",
        "--help",
        "-h",
        "--version",
        "-v"
    ]

    public static func isLaunchServicesFlag(_ arg: String) -> Bool {
        let trimmed = arg.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("-psn_")
            || trimmed.hasPrefix("-NS")
            || trimmed.hasPrefix("-Apple")
            || trimmed == "-NSDocumentRevisionsDebugMode"
    }

    public static func shouldHandle(arguments: [String]) -> Bool {
        guard arguments.count > 1 else { return false }
        let args = Array(arguments.dropFirst())
        var i = 0
        while i < args.count {
            let arg = args[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if arg.hasPrefix("-psn_") {
                i += 1
                continue
            }
            if arg.hasPrefix("-NS") || arg.hasPrefix("-Apple") || arg == "-NSDocumentRevisionsDebugMode" {
                if i + 1 < args.count && !args[i + 1].hasPrefix("-") {
                    i += 2
                } else {
                    i += 1
                }
                continue
            }
            return true
        }
        return false
    }

    public static func runFromCommandLine(arguments: [String]) -> Int32 {
        let subcommand = arguments.count > 1 ? arguments[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let stdinData: Data? = (subcommand == "hook-session-start") ? readNonBlockingStdinIfPiped() : nil
        let box = ResultBox()
        let semaphore = DispatchSemaphore(value: 0)

        Task.detached(priority: .userInitiated) {
            let res = await execute(arguments: arguments, stdinData: stdinData)
            box.set(res)
            semaphore.signal()
        }
        semaphore.wait()

        let result = box.get()
        if !result.stdout.isEmpty {
            FileHandle.standardOutput.write(Data(result.stdout.utf8))
            if !result.stdout.hasSuffix("\n") {
                FileHandle.standardOutput.write(Data("\n".utf8))
            }
        }
        if !result.stderr.isEmpty {
            FileHandle.standardError.write(Data(result.stderr.utf8))
            if !result.stderr.hasSuffix("\n") {
                FileHandle.standardError.write(Data("\n".utf8))
            }
        }
        return result.exitCode
    }

    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value = CLIExecutionResult(exitCode: 0)
        func set(_ newValue: CLIExecutionResult) {
            lock.lock()
            value = newValue
            lock.unlock()
        }
        func get() -> CLIExecutionResult {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    public static func readNonBlockingStdinIfPiped(from fd: Int32 = STDIN_FILENO, initialTimeoutMs: Int32 = 80) -> Data? {
        guard isatty(fd) == 0 else { return nil }
        var collected = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        var isFirstChunk = true

        while true {
            var pollFd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let timeout: Int32 = isFirstChunk ? initialTimeoutMs : 10
            let ready = poll(&pollFd, 1, timeout)
            guard ready > 0 && (pollFd.revents & Int16(POLLIN | POLLHUP)) != 0 else {
                break
            }
            let bytesRead = Darwin.read(fd, &buffer, buffer.count)
            isFirstChunk = false
            if bytesRead > 0 {
                collected.append(contentsOf: buffer[0..<bytesRead])
                if collected.count > 262_144 { break }
            } else {
                break
            }
        }
        return collected.isEmpty ? nil : collected
    }

    public static func execute(
        arguments: [String],
        stdinData: Data? = nil,
        currentDirectoryPath: String? = nil
    ) async -> CLIExecutionResult {
        let args = Array(arguments.dropFirst())
        guard let subcommand = args.first else {
            return CLIExecutionResult(exitCode: 2, stderr: helpText)
        }
        let rest = Array(args.dropFirst())
        let cwd = currentDirectoryPath ?? FileManager.default.currentDirectoryPath

        switch subcommand {
        case "help", "--help", "-h":
            if let unknown = rest.first {
                return usageError("Unknown argument '\(unknown)' for '\(subcommand)'.", usage: "agymg --help")
            }
            return CLIExecutionResult(exitCode: 0, stdout: helpText)
        case "--version", "-v":
            if let unknown = rest.first {
                return usageError("Unknown argument '\(unknown)' for '\(subcommand)'.", usage: "agymg --version")
            }
            return CLIExecutionResult(exitCode: 0, stdout: "agymg \(currentVersion)")
        case "status":
            return await handleStatus(args: rest, currentDirectoryPath: cwd)
        case "list":
            return await handleList(args: rest, currentDirectoryPath: cwd)
        case "sync":
            return await handleSync(args: rest, currentDirectoryPath: cwd)
        case "health":
            return await handleHealth(args: rest, currentDirectoryPath: cwd)
        case "brief":
            return await handleBrief(args: rest, currentDirectoryPath: cwd)
        case "set":
            return await handleSet(args: rest, currentDirectoryPath: cwd)
        case "doctor":
            return await handleDoctor(args: rest, currentDirectoryPath: cwd)
        case "import-skill":
            return await handleImportSkill(args: rest, currentDirectoryPath: cwd)
        case "hook-session-start":
            return await handleHookSessionStart(args: rest, stdinData: stdinData, currentDirectoryPath: cwd)
        case "install-app":
            return handleInstallApp(args: rest, currentDirectoryPath: cwd)
        case "uninstall":
            return await handleUninstall(args: rest)
        default:
            return CLIExecutionResult(
                exitCode: 2,
                stderr: "Error: Unknown subcommand '\(subcommand)'.\nRun 'agymg --help' to see available commands.\n\n\(helpText)"
            )
        }
    }

    private static func usageError(_ message: String, usage: String) -> CLIExecutionResult {
        CLIExecutionResult(exitCode: 2, stderr: "Error: \(message)\nUsage: \(usage)")
    }

    private static func encodePrettyJSON<T: Encodable>(_ value: T, iso8601Dates: Bool = false) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if iso8601Dates {
            encoder.dateEncodingStrategy = .iso8601
        }
        guard let data = try? encoder.encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private enum ParsedProjectArgs {
        case ok(projectPath: String?, outputJSON: Bool, showHelp: Bool)
        case error(CLIExecutionResult)
    }

    private static func parseProjectAndJSONArgs(
        _ args: [String],
        usage: String
    ) -> ParsedProjectArgs {
        var requestedPath: String? = nil
        var outputJSON = false

        var i = 0
        while i < args.count {
            let arg = args[i]
            if arg == "--help" || arg == "-h" {
                return .ok(projectPath: nil, outputJSON: false, showHelp: true)
            } else if arg == "--json" {
                outputJSON = true
            } else if arg == "--project" {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    return .error(usageError("Missing value for '--project'.", usage: usage))
                }
                let value = args[i + 1]
                guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return .error(usageError("Empty value for '--project'.", usage: usage))
                }
                requestedPath = value
                i += 1
            } else if arg.hasPrefix("--project=") {
                let value = String(arg.dropFirst("--project=".count))
                guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return .error(usageError("Empty value for '--project='.", usage: usage))
                }
                requestedPath = value
            } else if arg.hasPrefix("-") {
                return .error(usageError("Unknown flag '\(arg)'.", usage: usage))
            } else {
                return .error(usageError("Unexpected argument '\(arg)'.", usage: usage))
            }
            i += 1
        }
        return .ok(projectPath: requestedPath, outputJSON: outputJSON, showHelp: false)
    }

    // MARK: - Subcommand: status
    private static func handleStatus(args: [String], currentDirectoryPath: String) async -> CLIExecutionResult {
        let usage = "agymg status [--project <path>] [--json]"
        let parsed: (projectPath: String?, outputJSON: Bool, showHelp: Bool)
        switch parseProjectAndJSONArgs(args, usage: usage) {
        case .ok(let projectPath, let outputJSON, let showHelp):
            parsed = (projectPath, outputJSON, showHelp)
        case .error(let errorResult):
            return errorResult
        }
        if parsed.showHelp {
            return CLIExecutionResult(exitCode: 0, stdout: "Usage: \(usage)")
        }

        let vault = VaultService()
        let servers = await vault.loadServersReadOnly()
        let globalSelection = await vault.loadGlobalSelection()
        let skills = SkillScannerService().scanVaultSkills(readOnly: true)
        let plugins = PluginScannerService().scanAllPlugins(projects: [], readOnly: true)
        let resolvedAllowingCWD = resolveCLIPath(parsed.projectPath, relativeTo: currentDirectoryPath)
        let savedProjects = await vault.loadSavedProjectsWithoutTCC(allowingCWD: resolvedAllowingCWD)
        let corruptDomains = await vault.corruptDomains
        let lastLoadError = await vault.lastLoadError

        let skillScanner = SkillScannerService()
        let resolvedProjectSummary: CLIStatusProjectSummary?
        let doctorProjects: [ProjectProfile]

        if let requestedPath = parsed.projectPath {
            let resolvedPath = resolveCLIPath(requestedPath, relativeTo: currentDirectoryPath)
            let (proj, isRegistered) = resolveOrCreateProject(for: resolvedPath, in: savedProjects)
            let localSkills = skillScanner.scanProjectLocalSkills(projectPath: proj.path)
            let validServerIds = Set(servers.map(\.id))
            let validSkillIds = Set(skills.map(\.id))
            let validPluginIds = Set(plugins.map(\.id))
            resolvedProjectSummary = CLIStatusProjectSummary(
                id: proj.id,
                name: proj.name,
                path: proj.path,
                isRegistered: isRegistered,
                activeMCPs: proj.enabledMCPServerIds.intersection(validServerIds).count,
                activeSkills: proj.enabledSkillIds.intersection(validSkillIds).count,
                localSkills: localSkills.count,
                activePlugins: proj.enabledPluginIds.intersection(validPluginIds).count
            )
            doctorProjects = [proj]
        } else {
            let resolvedCWD = resolveCLIPath(nil, relativeTo: currentDirectoryPath)
            let (candidateProj, isRegistered) = resolveOrCreateProject(for: resolvedCWD, in: savedProjects)
            if isRegistered {
                let localSkills = skillScanner.scanProjectLocalSkills(projectPath: candidateProj.path)
                let validServerIds = Set(servers.map(\.id))
                let validSkillIds = Set(skills.map(\.id))
                let validPluginIds = Set(plugins.map(\.id))
                resolvedProjectSummary = CLIStatusProjectSummary(
                    id: candidateProj.id,
                    name: candidateProj.name,
                    path: candidateProj.path,
                    isRegistered: true,
                    activeMCPs: candidateProj.enabledMCPServerIds.intersection(validServerIds).count,
                    activeSkills: candidateProj.enabledSkillIds.intersection(validSkillIds).count,
                    localSkills: localSkills.count,
                    activePlugins: candidateProj.enabledPluginIds.intersection(validPluginIds).count
                )
            } else {
                resolvedProjectSummary = nil
            }
            doctorProjects = savedProjects
        }

        let rawReport = MCPDiagnosticsService().runDoctor(
            servers: servers,
            globalServerIds: globalSelection.enabledMCPServerIds,
            skills: skills,
            globalSkillIds: globalSelection.enabledSkillIds,
            projects: doctorProjects,
            plugins: plugins,
            globalPluginIds: globalSelection.enabledPluginIds
        )
        let report = normalizeDoctorReport(
            rawReport,
            corruptDomains: corruptDomains,
            lastLoadError: lastLoadError
        )

        let validServerIds = Set(servers.map(\.id))
        let validSkillIds = Set(skills.map(\.id))
        let validPluginIds = Set(plugins.map(\.id))

        let response = CLIStatusResponse(
            version: currentVersion,
            vaultPath: PathConstants.vaultDirectory.path,
            vaultCounts: CLIStatusCounts(
                mcps: servers.count,
                skills: skills.count,
                plugins: plugins.count,
                projects: savedProjects.count
            ),
            globalActive: CLIStatusCounts(
                mcps: globalSelection.enabledMCPServerIds.intersection(validServerIds).count,
                skills: globalSelection.enabledSkillIds.intersection(validSkillIds).count,
                plugins: globalSelection.enabledPluginIds.intersection(validPluginIds).count
            ),
            project: resolvedProjectSummary,
            health: CLIStatusHealthSummary(
                status: report.status,
                errorCount: report.errorCount,
                warningCount: report.warningCount,
                driftCount: report.driftIssues.count
            )
        )

        if parsed.outputJSON {
            if let str = encodePrettyJSON(response) {
                return CLIExecutionResult(exitCode: 0, stdout: str)
            }
            return CLIExecutionResult(exitCode: 1, stderr: "Failed to encode status JSON")
        }

        var lines: [String] = []
        lines.append("agymg \(response.version) — Status: \(response.health.status.uppercased())")
        lines.append("Vault:     \(MCPServerDefinition.abbreviatingHome(response.vaultPath))")
        lines.append("Catalog:   \(response.vaultCounts.mcps) MCPs | \(response.vaultCounts.skills) skills | \(response.vaultCounts.plugins) plugins | \(response.vaultCounts.projects ?? 0) projects")
        lines.append("Global:    \(response.globalActive.mcps) MCPs | \(response.globalActive.skills) skills | \(response.globalActive.plugins) plugins active")
        if let proj = response.project {
            let regLabel = proj.isRegistered ? "registered" : "unregistered"
            let localPart = proj.localSkills > 0 ? " (+\(proj.localSkills) local)" : ""
            lines.append("Workspace: \(proj.name) [\(regLabel)] — \(proj.activeMCPs) MCPs | \(proj.activeSkills) skills\(localPart) | \(proj.activePlugins) plugins")
        }
        lines.append("Health:    \(response.health.errorCount) errors, \(response.health.warningCount) warnings, \(response.health.driftCount) drift issue(s)")
        return CLIExecutionResult(exitCode: 0, stdout: lines.joined(separator: "\n"))
    }

    // MARK: - Subcommand: list
    private static func handleList(args: [String], currentDirectoryPath: String) async -> CLIExecutionResult {
        let usage = "agymg list [mcps|skills|plugins|projects] [--project <path>] [--json]"
        var rawFilter: String? = nil
        var requestedPath: String? = nil
        var outputJSON = false

        var i = 0
        while i < args.count {
            let arg = args[i]
            if arg == "--help" || arg == "-h" {
                return CLIExecutionResult(exitCode: 0, stdout: "Usage: \(usage)")
            } else if arg == "--json" {
                outputJSON = true
            } else if arg == "--project" {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    return usageError("Missing value for '--project'.", usage: usage)
                }
                let value = args[i + 1]
                guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return usageError("Empty value for '--project'.", usage: usage)
                }
                requestedPath = value
                i += 1
            } else if arg.hasPrefix("--project=") {
                let value = String(arg.dropFirst("--project=".count))
                guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return usageError("Empty value for '--project='.", usage: usage)
                }
                requestedPath = value
            } else if arg.hasPrefix("-") {
                return usageError("Unknown flag '\(arg)'.", usage: usage)
            } else if rawFilter == nil {
                rawFilter = arg.lowercased()
            } else {
                return usageError("Unexpected argument '\(arg)'.", usage: usage)
            }
            i += 1
        }

        let normalizedFilter: String
        switch rawFilter {
        case nil, "all":
            normalizedFilter = "all"
        case "mcps", "mcp":
            normalizedFilter = "mcps"
        case "skills", "skill":
            normalizedFilter = "skills"
        case "plugins", "plugin":
            normalizedFilter = "plugins"
        case "projects", "project":
            normalizedFilter = "projects"
        case let other?:
            return usageError("Unknown list category '\(other)'. Expected one of: mcps, skills, plugins, projects.", usage: usage)
        }

        let vault = VaultService()
        let servers = await vault.loadServersReadOnly().sorted { $0.id < $1.id }
        let globalSelection = await vault.loadGlobalSelection()
        let skills = SkillScannerService().scanVaultSkills(readOnly: true).sorted { $0.id < $1.id }
        let plugins = PluginScannerService().scanAllPlugins(projects: [], readOnly: true).sorted { $0.id < $1.id }
        let resolvedAllowingCWD = resolveCLIPath(requestedPath, relativeTo: currentDirectoryPath)
        let projects = await vault.loadSavedProjectsWithoutTCC(allowingCWD: resolvedAllowingCWD).sorted { $0.id < $1.id }

        let targetProject: ProjectProfile?
        if let requestedPath {
            let resolvedPath = resolveCLIPath(requestedPath, relativeTo: currentDirectoryPath)
            targetProject = resolveOrCreateProject(for: resolvedPath, in: projects).project
        } else {
            targetProject = nil
        }

        func scopeLabel(isGlobal: Bool, isProject: Bool, projectCount: Int) -> String {
            switch (isGlobal, isProject) {
            case (true, true): return "global+project"
            case (true, false): return "global"
            case (false, true): return "project"
            case (false, false):
                return projectCount > 0 ? "\(projectCount) project(s)" : "inactive"
            }
        }

        let includeMCPs = normalizedFilter == "all" || normalizedFilter == "mcps"
        let includeSkills = normalizedFilter == "all" || normalizedFilter == "skills"
        let includePlugins = normalizedFilter == "all" || normalizedFilter == "plugins"
        let includeProjects = normalizedFilter == "all" || normalizedFilter == "projects"

        let mcpItems: [CLIListResourceItem] = includeMCPs ? servers.map { server in
            let isGlobal = globalSelection.enabledMCPServerIds.contains(server.id)
            let isProj = targetProject?.enabledMCPServerIds.contains(server.id) ?? false
            let count = projects.filter { $0.enabledMCPServerIds.contains(server.id) }.count
            return CLIListResourceItem(
                id: server.id,
                name: server.name,
                category: server.category,
                detail: server.transportLabel,
                scope: scopeLabel(isGlobal: isGlobal, isProject: isProj, projectCount: count),
                isGlobal: isGlobal,
                isProjectActive: isProj,
                projectCount: count
            )
        } : []

        let skillItems: [CLIListResourceItem] = includeSkills ? skills.map { skill in
            let isGlobal = globalSelection.enabledSkillIds.contains(skill.id)
            let isProj = targetProject?.enabledSkillIds.contains(skill.id) ?? false
            let count = projects.filter { $0.enabledSkillIds.contains(skill.id) }.count
            return CLIListResourceItem(
                id: skill.id,
                name: skill.name,
                category: skill.category,
                detail: skill.category,
                scope: scopeLabel(isGlobal: isGlobal, isProject: isProj, projectCount: count),
                isGlobal: isGlobal,
                isProjectActive: isProj,
                projectCount: count
            )
        } : []

        let pluginItems: [CLIListResourceItem] = includePlugins ? plugins.map { plugin in
            let isGlobal = globalSelection.enabledPluginIds.contains(plugin.id)
            let isProj = targetProject?.enabledPluginIds.contains(plugin.id) ?? false
            let count = projects.filter { $0.enabledPluginIds.contains(plugin.id) }.count
            let parts = [plugin.hasMCP ? "MCP" : nil, plugin.hasSkills ? "Skills" : nil].compactMap { $0 }
            return CLIListResourceItem(
                id: plugin.id,
                name: plugin.name,
                category: nil,
                detail: parts.isEmpty ? "Bundle" : parts.joined(separator: "+"),
                scope: scopeLabel(isGlobal: isGlobal, isProject: isProj, projectCount: count),
                isGlobal: isGlobal,
                isProjectActive: isProj,
                projectCount: count
            )
        } : []

        let projectItems: [CLIListProjectItem] = includeProjects ? projects.map { proj in
            CLIListProjectItem(
                id: proj.id,
                name: proj.name,
                path: proj.path,
                mcpCount: proj.enabledMCPServerIds.count,
                skillCount: proj.enabledSkillIds.count,
                pluginCount: proj.enabledPluginIds.count
            )
        } : []

        let response = CLIListResponse(
            filter: normalizedFilter,
            projectId: targetProject?.id,
            projectPath: targetProject?.path,
            mcps: mcpItems,
            skills: skillItems,
            plugins: pluginItems,
            projects: projectItems
        )

        if outputJSON {
            if let str = encodePrettyJSON(response) {
                return CLIExecutionResult(exitCode: 0, stdout: str)
            }
            return CLIExecutionResult(exitCode: 1, stderr: "Failed to encode list JSON")
        }

        func pad(_ text: String, to width: Int) -> String {
            if text.count >= width { return text + "  " }
            return text + String(repeating: " ", count: width - text.count)
        }

        var lines: [String] = []
        if let targetProject {
            lines.append("Workspace scope: \(targetProject.name) (\(targetProject.path))")
        }

        if includeMCPs {
            lines.append("MCP SERVERS (\(mcpItems.count))")
            if mcpItems.isEmpty {
                lines.append("  (none)")
            } else {
                let idWidth = max(16, (mcpItems.map(\.id.count).max() ?? 16) + 2)
                for item in mcpItems {
                    lines.append("  \(pad(item.id, to: idWidth))\(pad(item.scope, to: 16))\(item.detail ?? "")")
                }
            }
        }

        if includeSkills {
            if !lines.isEmpty { lines.append("") }
            lines.append("SKILLS (\(skillItems.count))")
            if skillItems.isEmpty {
                lines.append("  (none)")
            } else {
                let idWidth = max(16, (skillItems.map(\.id.count).max() ?? 16) + 2)
                for item in skillItems {
                    lines.append("  \(pad(item.id, to: idWidth))\(pad(item.scope, to: 16))\(item.category ?? "")")
                }
            }
        }

        if includePlugins {
            if !lines.isEmpty { lines.append("") }
            lines.append("PLUGINS (\(pluginItems.count))")
            if pluginItems.isEmpty {
                lines.append("  (none)")
            } else {
                let idWidth = max(16, (pluginItems.map(\.id.count).max() ?? 16) + 2)
                for item in pluginItems {
                    lines.append("  \(pad(item.id, to: idWidth))\(pad(item.scope, to: 16))\(item.detail ?? "")")
                }
            }
        }

        if includeProjects {
            if !lines.isEmpty { lines.append("") }
            lines.append("PROJECTS (\(projectItems.count))")
            if projectItems.isEmpty {
                lines.append("  (none)")
            } else {
                let idWidth = max(16, (projectItems.map(\.id.count).max() ?? 16) + 2)
                for item in projectItems {
                    let counts = "\(item.mcpCount) MCP, \(item.skillCount) skill, \(item.pluginCount) plugin"
                    lines.append("  \(pad(item.id, to: idWidth))\(pad(counts, to: 30))\(MCPServerDefinition.abbreviatingHome(item.path))")
                }
            }
        }

        return CLIExecutionResult(exitCode: 0, stdout: lines.joined(separator: "\n"))
    }

    // MARK: - Subcommand: sync
    private static func handleSync(args: [String], currentDirectoryPath: String) async -> CLIExecutionResult {
        let usage = "agymg sync [--project <path>] [--json]"
        let parsed: (projectPath: String?, outputJSON: Bool, showHelp: Bool)
        switch parseProjectAndJSONArgs(args, usage: usage) {
        case .ok(let projectPath, let outputJSON, let showHelp):
            parsed = (projectPath, outputJSON, showHelp)
        case .error(let errorResult):
            return errorResult
        }
        if parsed.showHelp {
            return CLIExecutionResult(exitCode: 0, stdout: "Usage: \(usage)")
        }

        let fm = FileManager.default
        let vault = VaultService()
        await vault.initializeVaultIfNeeded()
        let syncEngine = SyncEngine()
        let skillScanner = SkillScannerService()
        let pluginScanner = PluginScannerService()

        let targetRawPath = parsed.projectPath.map { resolveCLIPath($0, relativeTo: currentDirectoryPath) }
        let projects = await vault.loadSavedProjectsWithoutTCC(allowingCWD: targetRawPath)
        let safeProjects = projects.filter { canSafelyScanProject($0.path, allowingCWD: targetRawPath) }
        let (allServers, _) = await vault.scanAndIngestServers(projects: safeProjects)
        let allSkills = skillScanner.scanVaultSkills()
        let allPlugins = pluginScanner.scanAllPlugins(projects: safeProjects)

        var syncedProjects: [String] = []
        var skippedProjects: [String] = []
        var errors: [String] = []
        var syncedGlobal = false

        if let targetRawPath {
            let (targetProject, _) = resolveOrCreateProject(for: targetRawPath, in: projects)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: targetProject.path, isDirectory: &isDir), isDir.boolValue else {
                let errMsg = "Project directory does not exist: \(targetProject.path)"
                let response = CLISyncResponse(
                    scope: "project",
                    targetPath: targetProject.path,
                    syncedGlobal: false,
                    syncedProjects: [],
                    skippedProjects: [targetProject.id],
                    errors: [errMsg],
                    status: "error"
                )
                if parsed.outputJSON, let str = encodePrettyJSON(response) {
                    return CLIExecutionResult(exitCode: 1, stdout: str, stderr: "Error: \(errMsg)")
                }
                return CLIExecutionResult(exitCode: 1, stderr: "Error: \(errMsg)")
            }

            do {
                try await syncEngine.syncProject(
                    project: targetProject,
                    allServers: allServers,
                    allSkills: allSkills,
                    allPlugins: allPlugins
                )
                syncedProjects.append(targetProject.id)
                notifyMenuBarApp(
                    projectPath: targetProject.path,
                    projectId: targetProject.id,
                    projectName: targetProject.name,
                    source: "cli-sync",
                    didMutateVault: true
                )
            } catch {
                errors.append("\(targetProject.id): \(error.localizedDescription)")
            }

            let response = CLISyncResponse(
                scope: "project",
                targetPath: targetProject.path,
                syncedGlobal: false,
                syncedProjects: syncedProjects,
                skippedProjects: skippedProjects,
                errors: errors,
                status: errors.isEmpty ? "ok" : "error"
            )
            let exitCode: Int32 = errors.isEmpty ? 0 : 1
            if parsed.outputJSON, let str = encodePrettyJSON(response) {
                return CLIExecutionResult(
                    exitCode: exitCode,
                    stdout: str,
                    stderr: errors.isEmpty ? "" : "Sync failed: \(errors.joined(separator: "; "))"
                )
            }
            if errors.isEmpty {
                return CLIExecutionResult(exitCode: 0, stdout: "Synced project '\(targetProject.name)' (\(targetProject.path)).")
            }
            return CLIExecutionResult(exitCode: 1, stderr: "Sync failed for '\(targetProject.name)': \(errors.joined(separator: "; "))")
        } else {
            let globalSelection = await vault.loadGlobalSelection()
            do {
                try await syncEngine.syncGlobalConfig(
                    servers: allServers,
                    enabledIds: globalSelection.enabledMCPServerIds,
                    allPlugins: allPlugins,
                    enabledPluginIds: globalSelection.enabledPluginIds
                )
                try await syncEngine.syncGlobalSkills(allSkills: allSkills, enabledSkillIds: globalSelection.enabledSkillIds)
                try await syncEngine.syncGlobalPlugins(allPlugins: allPlugins, enabledPluginIds: globalSelection.enabledPluginIds)
                syncedGlobal = true
            } catch {
                errors.append("global: \(error.localizedDescription)")
            }

            for project in projects {
                var isDir: ObjCBool = false
                guard canSafelyScanProject(project.path, allowingCWD: nil),
                      fm.fileExists(atPath: project.path, isDirectory: &isDir),
                      isDir.boolValue else {
                    skippedProjects.append(project.id)
                    continue
                }
                do {
                    try await syncEngine.syncProject(
                        project: project,
                        allServers: allServers,
                        allSkills: allSkills,
                        allPlugins: allPlugins
                    )
                    syncedProjects.append(project.id)
                } catch {
                    errors.append("\(project.id): \(error.localizedDescription)")
                }
            }

            notifyMenuBarApp(
                projectPath: currentDirectoryPath,
                projectId: nil,
                projectName: nil,
                source: "cli-sync",
                didMutateVault: true
            )

            let response = CLISyncResponse(
                scope: "all",
                targetPath: nil,
                syncedGlobal: syncedGlobal,
                syncedProjects: syncedProjects,
                skippedProjects: skippedProjects,
                errors: errors,
                status: errors.isEmpty ? "ok" : "error"
            )
            let exitCode: Int32 = errors.isEmpty ? 0 : 1
            if parsed.outputJSON, let str = encodePrettyJSON(response) {
                return CLIExecutionResult(
                    exitCode: exitCode,
                    stdout: str,
                    stderr: errors.isEmpty ? "" : "Sync completed with errors: \(errors.joined(separator: "; "))"
                )
            }

            var lines: [String] = []
            lines.append("Sync status: \(response.status.uppercased())")
            lines.append("- Global Core: \(syncedGlobal ? "synced" : "failed")")
            lines.append("- Projects synced: \(syncedProjects.count)\(skippedProjects.isEmpty ? "" : " (\(skippedProjects.count) skipped)")")
            if !errors.isEmpty {
                lines.append("- Errors (\(errors.count)): \(errors.joined(separator: "; "))")
            }
            return CLIExecutionResult(
                exitCode: exitCode,
                stdout: lines.joined(separator: "\n"),
                stderr: errors.isEmpty ? "" : "Sync completed with \(errors.count) error(s)."
            )
        }
    }

    // MARK: - Subcommand: health
    private struct DiagnosticsContext {
        let servers: [MCPServerDefinition]
        let globalSelection: GlobalSelection
        let skills: [SkillDefinition]
        let plugins: [PluginDefinition]
        let projects: [ProjectProfile]
        let targetProject: ProjectProfile?
        let corruptDomains: Set<String>
        let lastLoadError: VaultLoadError?
    }

    private static func loadDiagnosticsContext(
        requestedPath: String?,
        currentDirectoryPath: String
    ) async -> DiagnosticsContext {
        let vault = VaultService()
        let servers = await vault.loadServersReadOnly()
        let globalSelection = await vault.loadGlobalSelection()
        let skills = SkillScannerService().scanVaultSkills(readOnly: true)
        let plugins = PluginScannerService().scanAllPlugins(projects: [], readOnly: true)
        let resolvedAllowingCWD = resolveCLIPath(requestedPath, relativeTo: currentDirectoryPath)
        var projects = await vault.loadSavedProjectsWithoutTCC(allowingCWD: resolvedAllowingCWD)
        let corruptDomains = await vault.corruptDomains
        let lastLoadError = await vault.lastLoadError
        var targetProject: ProjectProfile? = nil

        if let requestedPath {
            let resolvedPath = resolveCLIPath(requestedPath, relativeTo: currentDirectoryPath)
            let (targetProj, _) = resolveOrCreateProject(for: resolvedPath, in: projects)
            projects = [targetProj]
            targetProject = targetProj
        }

        return DiagnosticsContext(
            servers: servers,
            globalSelection: globalSelection,
            skills: skills,
            plugins: plugins,
            projects: projects,
            targetProject: targetProject,
            corruptDomains: corruptDomains,
            lastLoadError: lastLoadError
        )
    }

    private static func isFailedProjectAudit(_ audit: CLIDoctorAuditSummary) -> Bool {
        let lowered = audit.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lowered == "failed"
            || lowered.contains("error")
            || lowered.contains("fail")
            || lowered.contains("action required")
    }

    private static func vaultFilename(forCorruptDomain domain: String) -> String {
        switch domain {
        case "servers": return PathConstants.vaultMCPFile.lastPathComponent
        case "global_selection": return PathConstants.vaultGlobalConfigFile.lastPathComponent
        case "projects": return PathConstants.vaultProjectsFile.lastPathComponent
        default: return "\(domain).json"
        }
    }

    private static func corruptVaultDriftIssues(
        corruptDomains: Set<String>,
        lastLoadError: VaultLoadError?
    ) -> [DriftIssue] {
        corruptDomains.sorted().map { domain in
            let filename = vaultFilename(forCorruptDomain: domain)
            let reason: String
            if let err = lastLoadError, err.domain == domain {
                reason = err.message
            } else {
                reason = "File could not be decoded as valid JSON."
            }
            return DriftIssue(
                id: "vault:corrupt:\(domain)",
                scope: "vault",
                target: "vault:\(filename)",
                detail: "Corrupt Vault file '\(filename)' (\(domain)): \(reason)",
                severity: .error
            )
        }
    }

    private static func normalizeDoctorReport(
        _ rawReport: CLIDoctorResponse,
        corruptDomains: Set<String>,
        lastLoadError: VaultLoadError?
    ) -> CLIDoctorResponse {
        let existingIds = Set(rawReport.driftIssues.map(\.id))
        let corruptIssues = corruptVaultDriftIssues(
            corruptDomains: corruptDomains,
            lastLoadError: lastLoadError
        ).filter { !existingIds.contains($0.id) }

        let allDriftIssues = rawReport.driftIssues + corruptIssues

        let serverErrors = rawReport.serverHealth.filter { $0.state == .error }.count
        let rawDriftErrors = rawReport.driftIssues.filter { $0.severity == .error }.count
        let driftErrorProjectIds = Set(
            rawReport.driftIssues
                .filter { $0.severity == .error && $0.scope.hasPrefix("project:") }
                .map { String($0.scope.dropFirst("project:".count)) }
        )
        let unrepresentedFailedAudits = rawReport.projectAudits.filter { audit in
            isFailedProjectAudit(audit) && !driftErrorProjectIds.contains(audit.projectId)
        }.count

        // Preserve any failed-audit counting performed upstream without double-counting.
        let baseErrorCount = max(rawReport.errorCount, serverErrors + rawDriftErrors + unrepresentedFailedAudits)
        let totalErrorCount = baseErrorCount + corruptIssues.count
        let warningCount = rawReport.warningCount

        let status: String
        if totalErrorCount > 0 {
            status = "error"
        } else if warningCount > 0 || rawReport.status == "warning" {
            status = "warning"
        } else {
            status = "healthy"
        }

        return CLIDoctorResponse(
            status: status,
            serverHealth: rawReport.serverHealth,
            driftIssues: allDriftIssues,
            projectAudits: rawReport.projectAudits,
            errorCount: totalErrorCount,
            warningCount: warningCount
        )
    }

    private static func handleHealth(args: [String], currentDirectoryPath: String) async -> CLIExecutionResult {
        let usage = "agymg health [--project <path>] [--fix] [--json]"
        var requestedPath: String? = nil
        var applyFixes = false
        var outputJSON = false

        var i = 0
        while i < args.count {
            let arg = args[i]
            if arg == "--help" || arg == "-h" {
                return CLIExecutionResult(exitCode: 0, stdout: "Usage: \(usage)")
            } else if arg == "--json" {
                outputJSON = true
            } else if arg == "--fix" {
                applyFixes = true
            } else if arg == "--project" {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    return usageError("Missing value for '--project'.", usage: usage)
                }
                let value = args[i + 1]
                guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return usageError("Empty value for '--project'.", usage: usage)
                }
                requestedPath = value
                i += 1
            } else if arg.hasPrefix("--project=") {
                let value = String(arg.dropFirst("--project=".count))
                guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return usageError("Empty value for '--project='.", usage: usage)
                }
                requestedPath = value
            } else if arg.hasPrefix("-") {
                return usageError("Unknown flag '\(arg)'.", usage: usage)
            } else {
                return usageError("Unexpected argument '\(arg)'.", usage: usage)
            }
            i += 1
        }

        let ctx = await loadDiagnosticsContext(requestedPath: requestedPath, currentDirectoryPath: currentDirectoryPath)
        let diagnostics = MCPDiagnosticsService()

        var guardrails = diagnostics.scanGuardrails(
            servers: ctx.servers,
            globalServerIds: ctx.globalSelection.enabledMCPServerIds,
            skills: ctx.skills,
            globalSkillIds: ctx.globalSelection.enabledSkillIds,
            projects: ctx.projects,
            plugins: ctx.plugins,
            globalPluginIds: ctx.globalSelection.enabledPluginIds
        )

        var fixResults: [GuardrailFixResult] = []
        if applyFixes {
            for issue in guardrails where issue.fixKind != nil {
                fixResults.append(diagnostics.applyGuardrailFix(issue))
            }
            if fixResults.contains(where: \.succeeded) {
                guardrails = diagnostics.scanGuardrails(
                    servers: ctx.servers,
                    globalServerIds: ctx.globalSelection.enabledMCPServerIds,
                    skills: ctx.skills,
                    globalSkillIds: ctx.globalSelection.enabledSkillIds,
                    projects: ctx.projects,
                    plugins: ctx.plugins,
                    globalPluginIds: ctx.globalSelection.enabledPluginIds
                )
                notifyMenuBarApp(
                    projectPath: ctx.targetProject?.path ?? currentDirectoryPath,
                    projectId: ctx.targetProject?.id,
                    projectName: ctx.targetProject?.name,
                    source: "cli-health-fix",
                    didMutateVault: true
                )
            }
        }

        let rawReport = diagnostics.runDoctor(
            servers: ctx.servers,
            globalServerIds: ctx.globalSelection.enabledMCPServerIds,
            skills: ctx.skills,
            globalSkillIds: ctx.globalSelection.enabledSkillIds,
            projects: ctx.projects,
            plugins: ctx.plugins,
            globalPluginIds: ctx.globalSelection.enabledPluginIds
        )
        let report = normalizeDoctorReport(
            rawReport,
            corruptDomains: ctx.corruptDomains,
            lastLoadError: ctx.lastLoadError
        )

        var p0Errors: [String] = []
        var warnings: [String] = []

        let serverById = Dictionary(uniqueKeysWithValues: ctx.servers.map { ($0.id, $0) })
        var reportedOAuthErrorHashes: Set<String> = []
        var reportedOAuthWarningHashes: Set<String> = []
        var reportedOAuthErrorHosts: Set<String> = []
        var reportedOAuthWarningHosts: Set<String> = []

        for item in report.serverHealth {
            if item.state == .error {
                p0Errors.append("mcp:\(item.serverId) — \(item.summary): \(item.detail)")
            } else if item.state == .warning {
                warnings.append("mcp:\(item.serverId) — \(item.summary): \(item.detail)")
            }
            if item.oauthExpiry != nil,
               (item.state == .error || item.state == .warning),
               let rawURL = serverById[item.serverId]?.serverUrl {
                let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
                let normalized = SyncEngine.normalizeServerURL(trimmed)
                let hashId = PathConstants.stableShortHash(normalized)
                let host = (URL(string: normalized)?.host ?? URL(string: trimmed)?.host)?.lowercased()
                if item.state == .error {
                    reportedOAuthErrorHashes.insert(hashId)
                    if let host, !host.isEmpty { reportedOAuthErrorHosts.insert(host) }
                } else {
                    reportedOAuthWarningHashes.insert(hashId)
                    if let host, !host.isEmpty { reportedOAuthWarningHosts.insert(host) }
                }
            }
        }

        var driftErrorProjectIds: Set<String> = []
        var driftDuplicateMCPKeys: Set<String> = []
        for drift in report.driftIssues {
            if drift.severity == .error {
                p0Errors.append("drift:\(drift.scope) (\(drift.target)) — \(drift.detail)")
                if drift.scope.hasPrefix("project:") {
                    driftErrorProjectIds.insert(String(drift.scope.dropFirst("project:".count)))
                }
            } else {
                warnings.append("drift:\(drift.scope) (\(drift.target)) — \(drift.detail)")
            }
            if drift.id.hasPrefix("drift:duplicate-mcp:global:") {
                let serverId = String(drift.id.dropFirst("drift:duplicate-mcp:global:".count))
                driftDuplicateMCPKeys.insert("global:\(serverId)")
            } else if drift.id.hasPrefix("drift:duplicate-mcp:proj:") {
                let suffix = String(drift.id.dropFirst("drift:duplicate-mcp:proj:".count))
                driftDuplicateMCPKeys.insert("proj:\(suffix)")
            }
        }

        for audit in report.projectAudits {
            if isFailedProjectAudit(audit) && !driftErrorProjectIds.contains(audit.projectId) {
                let detail = audit.warnings.isEmpty
                    ? "Project audit failed (\(audit.status))"
                    : audit.warnings.joined(separator: "; ")
                p0Errors.append("project:\(audit.projectName) — \(detail)")
            }
        }

        func isOverlappingDoctorFinding(_ issue: GuardrailIssue) -> Bool {
            if issue.category == .duplicateMCP {
                if issue.id.hasPrefix("guardrail:dup-mcp:global-plugin:") {
                    let serverId = String(issue.id.dropFirst("guardrail:dup-mcp:global-plugin:".count))
                    return driftDuplicateMCPKeys.contains("global:\(serverId)")
                }
                if issue.id.hasPrefix("guardrail:dup-mcp:proj-plugin:") {
                    let suffix = String(issue.id.dropFirst("guardrail:dup-mcp:proj-plugin:".count))
                    return driftDuplicateMCPKeys.contains("proj:\(suffix)")
                }
            } else if issue.category == .oauthToken {
                let hashId: String?
                if issue.id.hasPrefix("guardrail:oauth-expired:") {
                    hashId = String(issue.id.dropFirst("guardrail:oauth-expired:".count))
                } else if issue.id.hasPrefix("guardrail:oauth-expiring:") {
                    hashId = String(issue.id.dropFirst("guardrail:oauth-expiring:".count))
                } else {
                    hashId = nil
                }
                let titleHost = issue.title.components(separatedBy: ": ").last?
                    .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                switch issue.severity {
                case .critical:
                    if let hashId, reportedOAuthErrorHashes.contains(hashId) { return true }
                    if let titleHost, !titleHost.isEmpty, reportedOAuthErrorHosts.contains(titleHost) { return true }
                case .warning:
                    if let hashId, reportedOAuthWarningHashes.contains(hashId) { return true }
                    if let titleHost, !titleHost.isEmpty, reportedOAuthWarningHosts.contains(titleHost) { return true }
                case .info:
                    return false
                }
            }
            return false
        }

        var uniqueGuardrailCriticals = 0
        var uniqueGuardrailWarnings = 0
        for issue in guardrails {
            if isOverlappingDoctorFinding(issue) {
                continue
            }
            let line = "guardrail:\(issue.category.rawValue) — \(issue.title): \(issue.detail)"
            switch issue.severity {
            case .critical:
                uniqueGuardrailCriticals += 1
                p0Errors.append(line)
            case .warning:
                uniqueGuardrailWarnings += 1
                warnings.append(line)
            case .info:
                break
            }
        }

        let hasP0Errors = !p0Errors.isEmpty || report.status == "error" || report.errorCount > 0 || uniqueGuardrailCriticals > 0
        let hasWarnings = !warnings.isEmpty || report.status == "warning" || report.warningCount > 0 || uniqueGuardrailWarnings > 0
        let overallStatus = hasP0Errors ? "error" : (hasWarnings ? "warning" : "healthy")
        let exitCode: Int32 = hasP0Errors ? 1 : 0
        let response = CLIHealthResponse(
            status: overallStatus,
            errorCount: max(report.errorCount + uniqueGuardrailCriticals, p0Errors.count),
            warningCount: max(report.warningCount + uniqueGuardrailWarnings, warnings.count),
            driftCount: report.driftIssues.count,
            p0Errors: p0Errors,
            warnings: warnings,
            doctor: report,
            guardrails: guardrails,
            fixResults: fixResults
        )

        if outputJSON {
            if let str = encodePrettyJSON(response, iso8601Dates: true) {
                return CLIExecutionResult(exitCode: exitCode, stdout: str)
            }
            return CLIExecutionResult(exitCode: 1, stderr: "Failed to encode health JSON")
        }

        var lines: [String] = []
        lines.append("agymg Health — \(response.status.uppercased()) (\(response.errorCount) P0 error(s), \(response.warningCount) warning(s), \(response.driftCount) drift, \(response.guardrails.count) guardrail(s))")
        if !fixResults.isEmpty {
            lines.append("")
            lines.append("APPLIED FIXES (\(fixResults.count)):")
            for fix in fixResults {
                let tag = fix.succeeded ? "FIXED" : "FAILED"
                lines.append("  [\(tag)] \(fix.issueId) — \(fix.message)")
            }
        }
        if !p0Errors.isEmpty {
            lines.append("")
            lines.append("P0 ERRORS (\(p0Errors.count)):")
            for err in p0Errors {
                lines.append("  [ERROR] \(err)")
            }
        }
        if !warnings.isEmpty {
            lines.append("")
            lines.append("WARNINGS (\(warnings.count)):")
            for warn in warnings {
                lines.append("  [WARN]  \(warn)")
            }
        }
        let remainingFixableCount = guardrails.filter { $0.fixKind != nil }.count
        if remainingFixableCount > 0 && !applyFixes {
            lines.append("")
            lines.append("Tip: Run 'agymg health --fix' to safely remediate \(remainingFixableCount) auto-fixable guardrail issue(s).")
        }
        if p0Errors.isEmpty && warnings.isEmpty && guardrails.isEmpty {
            lines.append("All MCP servers, guardrails, workspace audits, and sync targets are healthy.")
        }
        return CLIExecutionResult(exitCode: exitCode, stdout: lines.joined(separator: "\n"))
    }

    private static func buildDoctorReport(requestedPath: String?, currentDirectoryPath: String) async -> CLIDoctorResponse {
        let ctx = await loadDiagnosticsContext(requestedPath: requestedPath, currentDirectoryPath: currentDirectoryPath)
        let rawReport = MCPDiagnosticsService().runDoctor(
            servers: ctx.servers,
            globalServerIds: ctx.globalSelection.enabledMCPServerIds,
            skills: ctx.skills,
            globalSkillIds: ctx.globalSelection.enabledSkillIds,
            projects: ctx.projects,
            plugins: ctx.plugins,
            globalPluginIds: ctx.globalSelection.enabledPluginIds
        )
        return normalizeDoctorReport(
            rawReport,
            corruptDomains: ctx.corruptDomains,
            lastLoadError: ctx.lastLoadError
        )
    }

    // MARK: - Subcommand: brief
    private static func handleBrief(args: [String], currentDirectoryPath: String) async -> CLIExecutionResult {
        let usage = "agymg brief [--project <path>] [--json]"
        let parsed: (projectPath: String?, outputJSON: Bool, showHelp: Bool)
        switch parseProjectAndJSONArgs(args, usage: usage) {
        case .ok(let projectPath, let outputJSON, let showHelp):
            parsed = (projectPath, outputJSON, showHelp)
        case .error(let errorResult):
            return errorResult
        }
        if parsed.showHelp {
            return CLIExecutionResult(exitCode: 0, stdout: "Usage: \(usage)")
        }

        let vault = VaultService()
        await vault.initializeVaultIfNeeded()

        let rawPath = resolveCLIPath(parsed.projectPath, relativeTo: currentDirectoryPath)
        let snapshot = await buildSnapshot(for: rawPath, vault: vault, source: "cli-brief", readOnly: false)

        if parsed.outputJSON {
            if let jsonString = encodePrettyJSON(snapshot) {
                return CLIExecutionResult(exitCode: 0, stdout: jsonString)
            }
            return CLIExecutionResult(exitCode: 1, stderr: "Failed to encode brief JSON")
        }

        return CLIExecutionResult(exitCode: 0, stdout: formatBriefMarkdown(snapshot))
    }

    // MARK: - Subcommand: doctor
    private static func handleDoctor(args: [String], currentDirectoryPath: String) async -> CLIExecutionResult {
        let usage = "agymg doctor [--project <path>] [--json]"
        let parsed: (projectPath: String?, outputJSON: Bool, showHelp: Bool)
        switch parseProjectAndJSONArgs(args, usage: usage) {
        case .ok(let projectPath, let outputJSON, let showHelp):
            parsed = (projectPath, outputJSON, showHelp)
        case .error(let errorResult):
            return errorResult
        }
        if parsed.showHelp {
            return CLIExecutionResult(exitCode: 0, stdout: "Usage: \(usage)")
        }

        let report = await buildDoctorReport(requestedPath: parsed.projectPath, currentDirectoryPath: currentDirectoryPath)
        let exitCode: Int32 = (report.status == "error" || report.errorCount > 0) ? 1 : 0

        if parsed.outputJSON {
            if let jsonString = encodePrettyJSON(report, iso8601Dates: true) {
                return CLIExecutionResult(exitCode: exitCode, stdout: jsonString)
            }
            return CLIExecutionResult(exitCode: 1, stderr: "Failed to encode doctor JSON")
        }

        var lines: [String] = []
        lines.append("# agymg Doctor — Status: \(report.status.uppercased()) (\(report.errorCount) errors, \(report.warningCount) warnings)")
        lines.append("")
        lines.append("## MCP Server Health (\(report.serverHealth.count))")
        if report.serverHealth.isEmpty {
            lines.append("- No MCP servers registered in Master Vault.")
        } else {
            for item in report.serverHealth {
                lines.append("- [\(item.state.rawValue.uppercased())] `\(item.serverId)`: \(item.summary) — \(item.detail)")
            }
        }
        lines.append("")
        lines.append("## Config Drift (\(report.driftIssues.count))")
        if report.driftIssues.isEmpty {
            lines.append("- No config drift detected between Master Vault, Antigravity, and Claude Code.")
        } else {
            for drift in report.driftIssues {
                lines.append("- [\(drift.severity.rawValue.uppercased())] (\(drift.scope)) \(drift.target): \(drift.detail)")
            }
        }
        if !report.projectAudits.isEmpty {
            lines.append("")
            lines.append("## Workspace Safety Audits (\(report.projectAudits.count))")
            for audit in report.projectAudits {
                let warnSuffix = audit.warnings.isEmpty ? "" : " — \(audit.warnings.joined(separator: "; "))"
                lines.append("- [\(audit.status)] `\(audit.projectName)`\(warnSuffix)")
            }
        }
        return CLIExecutionResult(exitCode: exitCode, stdout: lines.joined(separator: "\n"))
    }

    // MARK: - Subcommand: import-skill
    private static func handleImportSkill(args: [String], currentDirectoryPath: String) async -> CLIExecutionResult {
        let usage = "agymg import-skill <path-or-github-url> [--id <skill-id>] [--overwrite] [--json]"
        var sourceInput: String? = nil
        var customId: String? = nil
        var overwrite = false
        var outputJSON = false

        var i = 0
        while i < args.count {
            let arg = args[i]
            if arg == "--help" || arg == "-h" {
                return CLIExecutionResult(exitCode: 0, stdout: "Usage: \(usage)")
            } else if arg == "--overwrite" {
                overwrite = true
            } else if arg == "--json" {
                outputJSON = true
            } else if arg == "--id" {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    return usageError("Missing value for '--id'.", usage: usage)
                }
                let value = args[i + 1]
                guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return usageError("Empty value for '--id'.", usage: usage)
                }
                customId = value
                i += 1
            } else if arg.hasPrefix("--id=") {
                let value = String(arg.dropFirst("--id=".count))
                guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return usageError("Empty value for '--id='.", usage: usage)
                }
                customId = value
            } else if arg.hasPrefix("-") {
                return usageError("Unknown flag '\(arg)'.", usage: usage)
            } else if sourceInput == nil {
                sourceInput = arg
            } else {
                return usageError("Unexpected argument '\(arg)'.", usage: usage)
            }
            i += 1
        }

        guard let sourceInput, !sourceInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return usageError("Missing <path-or-github-url>.", usage: usage)
        }

        let vault = VaultService()
        await vault.initializeVaultIfNeeded()
        let importer = SkillImportService()
        let trimmedSource = sourceInput.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            let skill: SkillDefinition
            if trimmedSource.lowercased().hasPrefix("http://") || trimmedSource.lowercased().hasPrefix("https://") {
                skill = try await importer.importFromGitHubURL(trimmedSource, customId: customId, overwrite: overwrite)
            } else {
                let resolvedPath = resolveCLIPath(trimmedSource, relativeTo: currentDirectoryPath)
                skill = try importer.importFromLocalFolder(
                    sourceURL: URL(fileURLWithPath: resolvedPath, isDirectory: true),
                    customId: customId,
                    overwrite: overwrite
                )
            }

            notifyMenuBarApp(
                projectPath: currentDirectoryPath,
                projectId: nil,
                projectName: nil,
                source: "cli-import-skill",
                didMutateVault: true
            )

            if outputJSON {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                if let data = try? encoder.encode(skill),
                   let str = String(data: data, encoding: .utf8) {
                    return CLIExecutionResult(exitCode: 0, stdout: str)
                }
            }
            return CLIExecutionResult(
                exitCode: 0,
                stdout: "Imported skill '\(skill.id)' (\(skill.name)) into Master Vault at \(skill.path)"
            )
        } catch {
            return CLIExecutionResult(exitCode: 1, stderr: "Skill import failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Subcommand: set
    private static func handleSet(args: [String], currentDirectoryPath: String) async -> CLIExecutionResult {
        let usage = "agymg set [--project <path> | --global] [--enable-mcp <ids>] [--disable-mcp <ids>] [--enable-skill <ids>] [--disable-skill <ids>] [--enable-plugin <ids>] [--disable-plugin <ids>] [--json]"
        var requestedPath: String? = nil
        var isGlobal = false
        var outputJSON = false

        var enableMCP: [String] = []
        var disableMCP: [String] = []
        var enableSkill: [String] = []
        var disableSkill: [String] = []
        var enablePlugin: [String] = []
        var disablePlugin: [String] = []

        func parseList(_ raw: String) -> [String] {
            raw.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }

        func uniquePreservingOrder(_ items: [String]) -> [String] {
            var seen: Set<String> = []
            return items.filter { seen.insert($0).inserted }
        }

        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--help", "-h":
                return CLIExecutionResult(exitCode: 0, stdout: "Usage: \(usage)")
            case "--global":
                isGlobal = true
            case "--json":
                outputJSON = true
            case "--project":
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    return usageError("Missing value for '--project'.", usage: usage)
                }
                let val = args[i + 1]
                guard !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return usageError("Empty value for '--project'.", usage: usage)
                }
                requestedPath = val
                i += 1
            case "--enable-mcp":
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    return usageError("Missing value for '--enable-mcp'.", usage: usage)
                }
                let items = parseList(args[i + 1])
                guard !items.isEmpty else {
                    return usageError("Empty value for '--enable-mcp'.", usage: usage)
                }
                enableMCP.append(contentsOf: items)
                i += 1
            case "--disable-mcp":
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    return usageError("Missing value for '--disable-mcp'.", usage: usage)
                }
                let items = parseList(args[i + 1])
                guard !items.isEmpty else {
                    return usageError("Empty value for '--disable-mcp'.", usage: usage)
                }
                disableMCP.append(contentsOf: items)
                i += 1
            case "--enable-skill":
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    return usageError("Missing value for '--enable-skill'.", usage: usage)
                }
                let items = parseList(args[i + 1])
                guard !items.isEmpty else {
                    return usageError("Empty value for '--enable-skill'.", usage: usage)
                }
                enableSkill.append(contentsOf: items)
                i += 1
            case "--disable-skill":
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    return usageError("Missing value for '--disable-skill'.", usage: usage)
                }
                let items = parseList(args[i + 1])
                guard !items.isEmpty else {
                    return usageError("Empty value for '--disable-skill'.", usage: usage)
                }
                disableSkill.append(contentsOf: items)
                i += 1
            case "--enable-plugin":
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    return usageError("Missing value for '--enable-plugin'.", usage: usage)
                }
                let items = parseList(args[i + 1])
                guard !items.isEmpty else {
                    return usageError("Empty value for '--enable-plugin'.", usage: usage)
                }
                enablePlugin.append(contentsOf: items)
                i += 1
            case "--disable-plugin":
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    return usageError("Missing value for '--disable-plugin'.", usage: usage)
                }
                let items = parseList(args[i + 1])
                guard !items.isEmpty else {
                    return usageError("Empty value for '--disable-plugin'.", usage: usage)
                }
                disablePlugin.append(contentsOf: items)
                i += 1
            default:
                if arg.hasPrefix("--project=") {
                    let val = String(arg.dropFirst("--project=".count))
                    guard !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        return usageError("Empty value for '--project='.", usage: usage)
                    }
                    requestedPath = val
                } else if arg.hasPrefix("--enable-mcp=") {
                    let items = parseList(String(arg.dropFirst("--enable-mcp=".count)))
                    guard !items.isEmpty else {
                        return usageError("Empty value for '--enable-mcp='.", usage: usage)
                    }
                    enableMCP.append(contentsOf: items)
                } else if arg.hasPrefix("--disable-mcp=") {
                    let items = parseList(String(arg.dropFirst("--disable-mcp=".count)))
                    guard !items.isEmpty else {
                        return usageError("Empty value for '--disable-mcp='.", usage: usage)
                    }
                    disableMCP.append(contentsOf: items)
                } else if arg.hasPrefix("--enable-skill=") {
                    let items = parseList(String(arg.dropFirst("--enable-skill=".count)))
                    guard !items.isEmpty else {
                        return usageError("Empty value for '--enable-skill='.", usage: usage)
                    }
                    enableSkill.append(contentsOf: items)
                } else if arg.hasPrefix("--disable-skill=") {
                    let items = parseList(String(arg.dropFirst("--disable-skill=".count)))
                    guard !items.isEmpty else {
                        return usageError("Empty value for '--disable-skill='.", usage: usage)
                    }
                    disableSkill.append(contentsOf: items)
                } else if arg.hasPrefix("--enable-plugin=") {
                    let items = parseList(String(arg.dropFirst("--enable-plugin=".count)))
                    guard !items.isEmpty else {
                        return usageError("Empty value for '--enable-plugin='.", usage: usage)
                    }
                    enablePlugin.append(contentsOf: items)
                } else if arg.hasPrefix("--disable-plugin=") {
                    let items = parseList(String(arg.dropFirst("--disable-plugin=".count)))
                    guard !items.isEmpty else {
                        return usageError("Empty value for '--disable-plugin='.", usage: usage)
                    }
                    disablePlugin.append(contentsOf: items)
                } else if arg.hasPrefix("-") {
                    return usageError("Unknown flag '\(arg)'.", usage: usage)
                } else {
                    return usageError("Unexpected argument '\(arg)'.", usage: usage)
                }
            }
            i += 1
        }

        if isGlobal && requestedPath != nil {
            return usageError("Cannot combine '--global' with '--project'. Specify only one target scope.", usage: usage)
        }

        enableMCP = uniquePreservingOrder(enableMCP)
        disableMCP = uniquePreservingOrder(disableMCP)
        enableSkill = uniquePreservingOrder(enableSkill)
        disableSkill = uniquePreservingOrder(disableSkill)
        enablePlugin = uniquePreservingOrder(enablePlugin)
        disablePlugin = uniquePreservingOrder(disablePlugin)

        var conflictingIds: [String] = []
        conflictingIds.append(contentsOf: enableMCP.filter { disableMCP.contains($0) }.map { "mcp:\($0)" })
        conflictingIds.append(contentsOf: enableSkill.filter { disableSkill.contains($0) }.map { "skill:\($0)" })
        conflictingIds.append(contentsOf: enablePlugin.filter { disablePlugin.contains($0) }.map { "plugin:\($0)" })
        if !conflictingIds.isEmpty {
            return usageError(
                "Cannot both enable and disable the same resource ID(s): \(conflictingIds.joined(separator: ", ")).",
                usage: usage
            )
        }

        let hasAnyMutation = !enableMCP.isEmpty || !disableMCP.isEmpty
            || !enableSkill.isEmpty || !disableSkill.isEmpty
            || !enablePlugin.isEmpty || !disablePlugin.isEmpty

        guard hasAnyMutation else {
            return CLIExecutionResult(
                exitCode: 1,
                stderr: "No resource changes specified. Use --enable-mcp, --disable-mcp, --enable-skill, --disable-skill, --enable-plugin, or --disable-plugin."
            )
        }

        let fm = FileManager.default
        let targetRawPath = isGlobal ? nil : resolveCLIPath(requestedPath, relativeTo: currentDirectoryPath)
        if let targetRawPath {
            var isDir: ObjCBool = false
            let exists = fm.fileExists(atPath: targetRawPath, isDirectory: &isDir)
            guard exists && isDir.boolValue else {
                let errMsg = exists
                    ? "Project path is not a directory: \(targetRawPath)"
                    : "Project directory does not exist: \(targetRawPath)"
                return CLIExecutionResult(exitCode: 1, stderr: "Error: \(errMsg)")
            }
        }

        let vault = VaultService()
        await vault.initializeVaultIfNeeded()
        let syncEngine = SyncEngine()
        let skillScanner = SkillScannerService()
        let pluginScanner = PluginScannerService()
        var projects = await vault.loadSavedProjectsWithoutTCC(allowingCWD: targetRawPath)
        let safeProjects = projects.filter { canSafelyScanProject($0.path, allowingCWD: targetRawPath) }
        let (allServers, _) = await vault.scanAndIngestServers(projects: safeProjects)
        let allSkills = skillScanner.scanVaultSkills()
        let allPlugins = pluginScanner.scanAllPlugins(projects: safeProjects)

        let validServerIds = Set(allServers.map(\.id))
        let validSkillIds = Set(allSkills.map(\.id))
        let validPluginIds = Set(allPlugins.map(\.id))

        var unknownIds: [String] = []
        let validEnableMCP = enableMCP.filter { id in
            if validServerIds.contains(id) { return true }
            unknownIds.append("mcp:\(id)")
            return false
        }
        let validDisableMCP = disableMCP.filter { id in
            if validServerIds.contains(id) { return true }
            unknownIds.append("mcp:\(id)")
            return false
        }
        let validEnableSkill = enableSkill.filter { id in
            if validSkillIds.contains(id) { return true }
            unknownIds.append("skill:\(id)")
            return false
        }
        let validDisableSkill = disableSkill.filter { id in
            if validSkillIds.contains(id) { return true }
            unknownIds.append("skill:\(id)")
            return false
        }
        let validEnablePlugin = enablePlugin.filter { id in
            if validPluginIds.contains(id) { return true }
            unknownIds.append("plugin:\(id)")
            return false
        }
        let validDisablePlugin = disablePlugin.filter { id in
            if validPluginIds.contains(id) { return true }
            unknownIds.append("plugin:\(id)")
            return false
        }

        let hasAnyValidMutation = !validEnableMCP.isEmpty || !validDisableMCP.isEmpty
            || !validEnableSkill.isEmpty || !validDisableSkill.isEmpty
            || !validEnablePlugin.isEmpty || !validDisablePlugin.isEmpty

        if !hasAnyValidMutation && !unknownIds.isEmpty {
            let scopeName = isGlobal ? "global" : "project"
            let rawPath = isGlobal ? nil : (targetRawPath ?? resolveCLIPath(nil, relativeTo: currentDirectoryPath))
            let targetName: String
            let targetId: String
            if isGlobal {
                targetName = "Global Core"
                targetId = "global"
            } else {
                let (resolvedProject, _) = resolveOrCreateProject(for: rawPath ?? currentDirectoryPath, in: projects)
                targetName = resolvedProject.name
                targetId = resolvedProject.id
            }
            let response = CLISetResponse(
                scope: scopeName,
                targetId: targetId,
                targetPath: rawPath,
                enabledMCPs: [],
                disabledMCPs: [],
                enabledSkills: [],
                disabledSkills: [],
                enabledPlugins: [],
                disabledPlugins: [],
                unknownIds: unknownIds,
                skippedDuplicateMCPs: [],
                requiresSessionReloadForMCP: false,
                message: "No changes applied to '\(targetName)'. Unknown IDs in Vault: \(unknownIds.joined(separator: ", "))."
            )
            return formatSetOutput(response, asJSON: outputJSON)
        }

        let serverMap = Dictionary(uniqueKeysWithValues: allServers.map { ($0.id, $0) })
        let pluginHasMCP = Set(allPlugins.filter(\.hasMCP).map(\.id))
        let touchedMCPViaPlugin = !(Set(validEnablePlugin + validDisablePlugin).intersection(pluginHasMCP).isEmpty)

        if isGlobal {
            var selection = await vault.loadGlobalSelection()
            selection.enabledSkillIds.formUnion(validEnableSkill)
            selection.enabledSkillIds.subtract(validDisableSkill)
            selection.enabledPluginIds.formUnion(validEnablePlugin)
            selection.enabledPluginIds.subtract(validDisablePlugin)

            let bundledIndex = PluginScannerService.bundledMCPIndex(
                for: allPlugins,
                enabledPluginIds: selection.enabledPluginIds
            )
            var skippedDuplicateMCPs: [String] = []
            var effectiveEnableMCP: [String] = []
            for id in validEnableMCP {
                if let ownerPlugin = bundledIndex.conflictingPluginId(for: id, server: serverMap[id]) {
                    skippedDuplicateMCPs.append("\(id) (via plugin '\(ownerPlugin)')")
                } else {
                    effectiveEnableMCP.append(id)
                }
            }

            selection.enabledMCPServerIds.formUnion(effectiveEnableMCP)
            selection.enabledMCPServerIds.subtract(validDisableMCP)

            var autoDisabledMCPs: [String] = []
            for existingId in selection.enabledMCPServerIds.sorted() {
                if let ownerPlugin = bundledIndex.conflictingPluginId(for: existingId, server: serverMap[existingId]) {
                    selection.enabledMCPServerIds.remove(existingId)
                    autoDisabledMCPs.append(existingId)
                    let label = "\(existingId) (via plugin '\(ownerPlugin)')"
                    if !skippedDuplicateMCPs.contains(label) {
                        skippedDuplicateMCPs.append(label)
                    }
                }
            }

            let effectiveDisableMCP = validDisableMCP + autoDisabledMCPs.filter { !validDisableMCP.contains($0) }
            let requiresReload = !effectiveEnableMCP.isEmpty || !effectiveDisableMCP.isEmpty || touchedMCPViaPlugin

            do {
                try await syncEngine.syncGlobalConfig(
                    servers: allServers,
                    enabledIds: selection.enabledMCPServerIds,
                    allPlugins: allPlugins,
                    enabledPluginIds: selection.enabledPluginIds
                )
                try await syncEngine.syncGlobalSkills(allSkills: allSkills, enabledSkillIds: selection.enabledSkillIds)
                try await syncEngine.syncGlobalPlugins(allPlugins: allPlugins, enabledPluginIds: selection.enabledPluginIds)
                try await vault.saveGlobalSelectionThrowing(selection)
            } catch {
                return CLIExecutionResult(exitCode: 1, stderr: "Global sync error: \(error.localizedDescription)")
            }

            notifyMenuBarApp(projectPath: currentDirectoryPath, projectId: nil, projectName: nil, source: "cli-set", didMutateVault: true)

            let response = CLISetResponse(
                scope: "global",
                targetId: "global",
                targetPath: nil,
                enabledMCPs: effectiveEnableMCP,
                disabledMCPs: effectiveDisableMCP,
                enabledSkills: validEnableSkill,
                disabledSkills: validDisableSkill,
                enabledPlugins: validEnablePlugin,
                disabledPlugins: validDisablePlugin,
                unknownIds: unknownIds,
                skippedDuplicateMCPs: skippedDuplicateMCPs,
                requiresSessionReloadForMCP: requiresReload,
                message: buildSetSummaryMessage(
                    targetName: "Global Core",
                    enabledMCP: effectiveEnableMCP,
                    disabledMCP: effectiveDisableMCP,
                    enabledSkill: validEnableSkill,
                    disabledSkill: validDisableSkill,
                    enabledPlugin: validEnablePlugin,
                    disabledPlugin: validDisablePlugin,
                    unknownIds: unknownIds,
                    skippedDuplicateMCPs: skippedDuplicateMCPs,
                    requiresReload: requiresReload
                )
            )
            return formatSetOutput(response, asJSON: outputJSON)
        } else {
            let rawPath = targetRawPath ?? resolveCLIPath(nil, relativeTo: currentDirectoryPath)
            let (resolvedProject, isExistingInList) = resolveOrCreateProject(for: rawPath, in: projects)
            var targetProject = resolvedProject

            var targetIsDir: ObjCBool = false
            let targetExists = fm.fileExists(atPath: targetProject.path, isDirectory: &targetIsDir)
            guard targetExists && targetIsDir.boolValue else {
                let errMsg = targetExists
                    ? "Project path is not a directory: \(targetProject.path)"
                    : "Project directory does not exist: \(targetProject.path)"
                return CLIExecutionResult(exitCode: 1, stderr: "Error: \(errMsg)")
            }

            // Also respect local skills in <project>/.agents/skills when disabling/enabling
            let localSkillIds = Set(skillScanner.scanProjectLocalSkills(projectPath: targetProject.path).map(\.id))
            let filteredDisableSkill = validDisableSkill.filter { !localSkillIds.contains($0) }

            targetProject.enabledSkillIds.formUnion(validEnableSkill)
            targetProject.enabledSkillIds.subtract(filteredDisableSkill)
            targetProject.enabledPluginIds.formUnion(validEnablePlugin)
            targetProject.enabledPluginIds.subtract(validDisablePlugin)

            let bundledIndex = PluginScannerService.bundledMCPIndex(
                for: allPlugins,
                enabledPluginIds: targetProject.enabledPluginIds
            )
            var skippedDuplicateMCPs: [String] = []
            var effectiveEnableMCP: [String] = []
            for id in validEnableMCP {
                if let ownerPlugin = bundledIndex.conflictingPluginId(for: id, server: serverMap[id]) {
                    skippedDuplicateMCPs.append("\(id) (via plugin '\(ownerPlugin)')")
                } else {
                    effectiveEnableMCP.append(id)
                }
            }

            targetProject.enabledMCPServerIds.formUnion(effectiveEnableMCP)
            targetProject.enabledMCPServerIds.subtract(validDisableMCP)

            var autoDisabledMCPs: [String] = []
            for existingId in targetProject.enabledMCPServerIds.sorted() {
                if let ownerPlugin = bundledIndex.conflictingPluginId(for: existingId, server: serverMap[existingId]) {
                    targetProject.enabledMCPServerIds.remove(existingId)
                    autoDisabledMCPs.append(existingId)
                    let label = "\(existingId) (via plugin '\(ownerPlugin)')"
                    if !skippedDuplicateMCPs.contains(label) {
                        skippedDuplicateMCPs.append(label)
                    }
                }
            }

            let effectiveDisableMCP = validDisableMCP + autoDisabledMCPs.filter { !validDisableMCP.contains($0) }
            let requiresReload = !effectiveEnableMCP.isEmpty || !effectiveDisableMCP.isEmpty || touchedMCPViaPlugin

            if isExistingInList, let idx = projects.firstIndex(where: { $0.id == targetProject.id || $0.path == targetProject.path }) {
                projects[idx] = targetProject
            } else {
                projects.append(targetProject)
                projects.sort { $0.name.lowercased() < $1.name.lowercased() }
            }

            do {
                try await syncEngine.syncProject(
                    project: targetProject,
                    allServers: allServers,
                    allSkills: allSkills,
                    allPlugins: allPlugins
                )
                try await vault.saveProjectsThrowing(projects)
            } catch {
                return CLIExecutionResult(exitCode: 1, stderr: "Project sync error: \(error.localizedDescription)")
            }

            let ctx = ActiveWorkspaceContext(
                projectPath: targetProject.path,
                projectId: targetProject.id,
                projectName: targetProject.name,
                source: "cli-set",
                updatedAt: Date()
            )
            await vault.saveActiveContext(ctx)
            notifyMenuBarApp(
                projectPath: targetProject.path,
                projectId: targetProject.id,
                projectName: targetProject.name,
                source: "cli-set",
                didMutateVault: true
            )

            let response = CLISetResponse(
                scope: "project",
                targetId: targetProject.id,
                targetPath: targetProject.path,
                enabledMCPs: effectiveEnableMCP,
                disabledMCPs: effectiveDisableMCP,
                enabledSkills: validEnableSkill,
                disabledSkills: filteredDisableSkill,
                enabledPlugins: validEnablePlugin,
                disabledPlugins: validDisablePlugin,
                unknownIds: unknownIds,
                skippedDuplicateMCPs: skippedDuplicateMCPs,
                requiresSessionReloadForMCP: requiresReload,
                message: buildSetSummaryMessage(
                    targetName: targetProject.name,
                    enabledMCP: effectiveEnableMCP,
                    disabledMCP: effectiveDisableMCP,
                    enabledSkill: validEnableSkill,
                    disabledSkill: filteredDisableSkill,
                    enabledPlugin: validEnablePlugin,
                    disabledPlugin: validDisablePlugin,
                    unknownIds: unknownIds,
                    skippedDuplicateMCPs: skippedDuplicateMCPs,
                    requiresReload: requiresReload
                )
            )
            return formatSetOutput(response, asJSON: outputJSON)
        }
    }

    // MARK: - Subcommand: hook-session-start
    private static func handleHookSessionStart(
        args: [String],
        stdinData: Data?,
        currentDirectoryPath: String
    ) async -> CLIExecutionResult {
        let usage = "agymg hook-session-start [--format antigravity|claude-text] [--project <path>]"
        var format = "antigravity"
        var requestedPath: String? = nil

        var i = 0
        while i < args.count {
            let arg = args[i]
            if arg == "--help" || arg == "-h" {
                return CLIExecutionResult(exitCode: 0, stdout: "Usage: \(usage)")
            } else if arg == "--format" {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    return usageError("Missing value for '--format'.", usage: usage)
                }
                let val = args[i + 1].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !val.isEmpty else {
                    return usageError("Empty value for '--format'.", usage: usage)
                }
                format = val.lowercased()
                i += 1
            } else if arg.hasPrefix("--format=") {
                let val = String(arg.dropFirst("--format=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !val.isEmpty else {
                    return usageError("Empty value for '--format='.", usage: usage)
                }
                format = val.lowercased()
            } else if arg == "--project" {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    return usageError("Missing value for '--project'.", usage: usage)
                }
                let val = args[i + 1]
                guard !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return usageError("Empty value for '--project'.", usage: usage)
                }
                requestedPath = val
                i += 1
            } else if arg.hasPrefix("--project=") {
                let val = String(arg.dropFirst("--project=".count))
                guard !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return usageError("Empty value for '--project='.", usage: usage)
                }
                requestedPath = val
            } else if arg.hasPrefix("-") {
                return usageError("Unknown flag '\(arg)'.", usage: usage)
            } else {
                return usageError("Unexpected argument '\(arg)'.", usage: usage)
            }
            i += 1
        }

        guard format == "antigravity" || format == "claude-text" else {
            return usageError("Unsupported format '\(format)'. Expected 'antigravity' or 'claude-text'.", usage: usage)
        }

        // Extract workspace path from stdin JSON payload if not explicitly passed
        if requestedPath == nil, let stdinData, !stdinData.isEmpty {
            if let json = try? JSONSerialization.jsonObject(with: stdinData) as? [String: Any] {
                let rawPaths = (json["workspacePaths"] as? [String]) ?? (json["workspace_paths"] as? [String])
                if let firstWS = rawPaths?.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                    requestedPath = normalizeHookPath(firstWS)
                } else if let cwd = json["cwd"] as? String, !cwd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    requestedPath = normalizeHookPath(cwd)
                }
            }
        }

        let targetRawPath = resolveCLIPath(requestedPath, relativeTo: currentDirectoryPath)
        let vault = VaultService()

        let snapshot = await buildSnapshot(for: targetRawPath, vault: vault, source: "session-start", readOnly: true)

        if format == "claude-text" {
            let text = formatClaudeSessionStartText(snapshot)
            return CLIExecutionResult(exitCode: 0, stdout: text)
        } else {
            let json = formatAntigravitySessionStartJSON(snapshot)
            return CLIExecutionResult(exitCode: 0, stdout: json)
        }
    }

    private static func normalizeHookPath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("file://"), let url = URL(string: trimmed) {
            return url.path
        }
        return trimmed
    }

    private static func resolveCLIPath(_ requestedPath: String?, relativeTo currentDirectoryPath: String) -> String {
        let baseURL = URL(fileURLWithPath: currentDirectoryPath, isDirectory: true).standardizedFileURL
        guard let raw = requestedPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return baseURL.path
        }
        let cleaned = normalizeHookPath(raw)
        let expanded = (cleaned as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded).standardizedFileURL.path
        }
        return URL(fileURLWithPath: expanded, relativeTo: baseURL).standardizedFileURL.path
    }

    private static func canSafelyScanProject(_ projectPath: String, allowingCWD cwd: String?) -> Bool {
        if !PathConstants.isTCCProtectedPath(projectPath) {
            return true
        }
        guard let cwd else { return false }
        let stdCWD = URL(fileURLWithPath: cwd).standardizedFileURL.path
        let stdProj = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        return stdCWD == stdProj || stdCWD.hasPrefix(stdProj + "/")
    }

    // MARK: - Subcommand: install-app
    internal static func validateSourceAppBundle(
        at bundleURL: URL,
        requireInfoPlist: Bool = !PathConstants.isRunningUnderTests,
        fileManager fm: FileManager = .default
    ) -> String? {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: bundleURL.path, isDirectory: &isDir), isDir.boolValue else {
            return "Source app bundle does not exist at '\(bundleURL.path)'."
        }
        guard bundleURL.pathExtension.lowercased() == "app" else {
            return "Source path '\(bundleURL.path)' is not an .app bundle."
        }
        let executableURL = bundleURL.appendingPathComponent("Contents/MacOS/agymg")
        guard fm.isExecutableFile(atPath: executableURL.path) else {
            return "Source app bundle '\(bundleURL.path)' is missing executable Contents/MacOS/agymg."
        }
        if requireInfoPlist {
            let infoPlistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
            var plistIsDir: ObjCBool = false
            guard fm.fileExists(atPath: infoPlistURL.path, isDirectory: &plistIsDir), !plistIsDir.boolValue else {
                return "Source app bundle '\(bundleURL.path)' is missing Contents/Info.plist."
            }
        }
        return nil
    }

    private static func handleInstallApp(args: [String], currentDirectoryPath: String) -> CLIExecutionResult {
        let usage = "agymg install-app [--dest <dir>] [--source <path>]"
        var customDestDir: String? = nil
        var customSourceApp: String? = nil

        var i = 0
        while i < args.count {
            let arg = args[i]
            if arg == "--help" || arg == "-h" {
                return CLIExecutionResult(exitCode: 0, stdout: "Usage: \(usage)")
            } else if arg == "--dest" {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    return usageError("Missing value for '--dest'.", usage: usage)
                }
                let val = args[i + 1]
                guard !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return usageError("Empty value for '--dest'.", usage: usage)
                }
                customDestDir = val
                i += 1
            } else if arg.hasPrefix("--dest=") {
                let val = String(arg.dropFirst("--dest=".count))
                guard !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return usageError("Empty value for '--dest='.", usage: usage)
                }
                customDestDir = val
            } else if arg == "--source" {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    return usageError("Missing value for '--source'.", usage: usage)
                }
                let val = args[i + 1]
                guard !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return usageError("Empty value for '--source'.", usage: usage)
                }
                customSourceApp = val
                i += 1
            } else if arg.hasPrefix("--source=") {
                let val = String(arg.dropFirst("--source=".count))
                guard !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return usageError("Empty value for '--source='.", usage: usage)
                }
                customSourceApp = val
            } else if arg.hasPrefix("-") {
                return usageError("Unknown flag '\(arg)'.", usage: usage)
            } else {
                return usageError("Unexpected argument '\(arg)'.", usage: usage)
            }
            i += 1
        }

        let fm = FileManager.default
        let sourceApp: URL
        if let customSourceApp, !customSourceApp.isEmpty {
            let resolvedSource = resolveCLIPath(customSourceApp, relativeTo: currentDirectoryPath)
            let explicitURL = URL(fileURLWithPath: resolvedSource, isDirectory: true)
            if let validationError = validateSourceAppBundle(at: explicitURL, fileManager: fm) {
                return CLIExecutionResult(exitCode: 1, stderr: validationError)
            }
            sourceApp = explicitURL
        } else {
            var candidateSources: [URL] = []
            if Bundle.main.bundleURL.pathExtension == "app" {
                candidateSources.append(Bundle.main.bundleURL)
            }
            if let execURL = Bundle.main.executableURL?.resolvingSymlinksInPath() {
                let maybeApp = execURL
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                if maybeApp.pathExtension == "app" {
                    candidateSources.append(maybeApp)
                }
                let siblingLibexec = execURL
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .appendingPathComponent("libexec/agymg.app")
                candidateSources.append(siblingLibexec)
            }
            candidateSources.append(URL(fileURLWithPath: "/opt/homebrew/opt/agymg/libexec/agymg.app"))
            candidateSources.append(URL(fileURLWithPath: "/usr/local/opt/agymg/libexec/agymg.app"))
            candidateSources.append(URL(fileURLWithPath: currentDirectoryPath).appendingPathComponent("agymg.app"))

            guard let found = candidateSources.first(where: { validateSourceAppBundle(at: $0, fileManager: fm) == nil }) else {
                return CLIExecutionResult(
                    exitCode: 1,
                    stderr: "Could not locate packaged agymg.app bundle. Run './Scripts/package_app.sh release' first or reinstall via Homebrew."
                )
            }
            sourceApp = found
        }

        let destDirURL: URL
        if let customDestDir, !customDestDir.isEmpty {
            let resolvedDest = resolveCLIPath(customDestDir, relativeTo: currentDirectoryPath)
            destDirURL = URL(fileURLWithPath: resolvedDest, isDirectory: true)
        } else if fm.isWritableFile(atPath: "/Applications") {
            destDirURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        } else {
            destDirURL = PathConstants.effectiveHomeDirectory.appendingPathComponent("Applications", isDirectory: true)
        }

        do {
            try fm.createDirectory(at: destDirURL, withIntermediateDirectories: true)
        } catch {
            return CLIExecutionResult(exitCode: 1, stderr: "Failed to prepare destination directory '\(destDirURL.path)': \(error.localizedDescription)")
        }

        let destAppURL = destDirURL.appendingPathComponent("agymg.app", isDirectory: true)
        let destBinaryURL = destAppURL.appendingPathComponent("Contents/MacOS/agymg")
        let allowLiveSystemSideEffects = !PathConstants.isRunningUnderTests && !PathConstants.hasEnvironmentOverride && customDestDir == nil

        if sourceApp.resolvingSymlinksInPath().path == destAppURL.resolvingSymlinksInPath().path {
            var outputLines = ["agymg.app is already installed at \(destAppURL.path)"]
            if allowLiveSystemSideEffects {
                if let linked = ensureCLISymlink(to: destBinaryURL) {
                    outputLines.append("CLI symlink: \(linked.path) -> \(destBinaryURL.path)")
                }
            }
            return CLIExecutionResult(exitCode: 0, stdout: outputLines.joined(separator: "\n"))
        }

        // Stage copy and codesign verification into a temporary sibling bundle BEFORE replacing destAppURL.
        let stageAppURL = destDirURL.appendingPathComponent(".agymg_install_stage_\(UUID().uuidString).app", isDirectory: true)
        defer {
            if fm.fileExists(atPath: stageAppURL.path) {
                try? fm.removeItem(at: stageAppURL)
            }
        }

        let ditto = Process()
        let dittoErrPipe = Pipe()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = [sourceApp.path, stageAppURL.path]
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = dittoErrPipe
        do {
            try ditto.run()
            ditto.waitUntilExit()
            if ditto.terminationStatus != 0 {
                let errData = dittoErrPipe.fileHandleForReading.readDataToEndOfFile()
                let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let suffix = errText.isEmpty ? "" : ": \(errText)"
                return CLIExecutionResult(exitCode: ditto.terminationStatus, stderr: "ditto failed while staging agymg.app for \(destAppURL.path)\(suffix)")
            }
        } catch {
            return CLIExecutionResult(exitCode: 1, stderr: "Failed to copy agymg.app: \(error.localizedDescription)")
        }

        let infoPlistPath = stageAppURL.appendingPathComponent("Contents/Info.plist").path
        if fm.fileExists(atPath: infoPlistPath) {
            let verify = Process()
            verify.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            verify.arguments = ["--verify", "--deep", "--strict", stageAppURL.path]
            verify.standardOutput = FileHandle.nullDevice
            verify.standardError = FileHandle.nullDevice
            do {
                try verify.run()
                verify.waitUntilExit()
            } catch {
                return CLIExecutionResult(exitCode: 1, stderr: "Failed to run codesign verification on staged agymg.app: \(error.localizedDescription)")
            }
            if verify.terminationStatus != 0 {
                // Clear extended attributes BEFORE re-signing (never after).
                let xattr = Process()
                xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
                xattr.arguments = ["-cr", stageAppURL.path]
                xattr.standardOutput = FileHandle.nullDevice
                xattr.standardError = FileHandle.nullDevice
                try? xattr.run()
                xattr.waitUntilExit()

                let resign = Process()
                let resignErrPipe = Pipe()
                resign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                resign.arguments = [
                    "--force", "--deep",
                    "-i", "com.nikolastanojevic.agymg",
                    "-r", "=designated => identifier \"com.nikolastanojevic.agymg\"",
                    "-s", "-",
                    stageAppURL.path
                ]
                resign.standardOutput = FileHandle.nullDevice
                resign.standardError = resignErrPipe
                do {
                    try resign.run()
                    resign.waitUntilExit()
                } catch {
                    return CLIExecutionResult(exitCode: 1, stderr: "Failed to execute codesign re-sign: \(error.localizedDescription)")
                }
                guard resign.terminationStatus == 0 else {
                    let errData = resignErrPipe.fileHandleForReading.readDataToEndOfFile()
                    let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let detail = errText.isEmpty ? "exit code \(resign.terminationStatus)" : errText
                    return CLIExecutionResult(exitCode: 1, stderr: "codesign re-sign failed for staged agymg.app: \(detail)")
                }

                let postVerify = Process()
                postVerify.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                postVerify.arguments = ["--verify", "--deep", "--strict", stageAppURL.path]
                postVerify.standardOutput = FileHandle.nullDevice
                postVerify.standardError = FileHandle.nullDevice
                do {
                    try postVerify.run()
                    postVerify.waitUntilExit()
                } catch {
                    return CLIExecutionResult(exitCode: 1, stderr: "Failed to verify re-signed agymg.app: \(error.localizedDescription)")
                }
                guard postVerify.terminationStatus == 0 else {
                    return CLIExecutionResult(exitCode: 1, stderr: "codesign verification failed after re-signing staged agymg.app (exit code \(postVerify.terminationStatus)).")
                }
            }
        }

        // Gracefully stop any running GUI instance only right before swapping the live bundle.
        if allowLiveSystemSideEffects {
            stopRunningGUIInstances()
        }

        do {
            if fm.fileExists(atPath: destAppURL.path) {
                do {
                    _ = try fm.replaceItemAt(destAppURL, withItemAt: stageAppURL, backupItemName: nil, options: [])
                } catch {
                    let backupURL = destDirURL.appendingPathComponent(".agymg_backup_\(UUID().uuidString).app", isDirectory: true)
                    try fm.moveItem(at: destAppURL, to: backupURL)
                    do {
                        try fm.moveItem(at: stageAppURL, to: destAppURL)
                        try? fm.removeItem(at: backupURL)
                    } catch let swapError {
                        try? fm.moveItem(at: backupURL, to: destAppURL)
                        throw swapError
                    }
                }
            } else {
                try fm.moveItem(at: stageAppURL, to: destAppURL)
            }
        } catch {
            return CLIExecutionResult(exitCode: 1, stderr: "Failed to install staged agymg.app to '\(destAppURL.path)': \(error.localizedDescription)")
        }

        var outputLines = ["Installed agymg.app to \(destAppURL.path)"]
        if allowLiveSystemSideEffects {
            if let linked = ensureCLISymlink(to: destBinaryURL) {
                outputLines.append("Linked CLI binary: \(linked.path) -> \(destBinaryURL.path)")
            }
        }
        return CLIExecutionResult(
            exitCode: 0,
            stdout: outputLines.joined(separator: "\n")
        )
    }

    private static func stopRunningGUIInstances() {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.nikolastanojevic.agymg")
            .filter { $0.processIdentifier != selfPID }
        guard !runningApps.isEmpty else { return }

        for app in runningApps {
            _ = app.terminate()
        }

        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline && runningApps.contains(where: { !$0.isTerminated }) {
            Thread.sleep(forTimeInterval: 0.1)
        }

        let stubborn = runningApps.filter { !$0.isTerminated }
        if !stubborn.isEmpty {
            for app in stubborn {
                _ = app.forceTerminate()
            }
            let forceDeadline = Date().addingTimeInterval(0.5)
            while Date() < forceDeadline && stubborn.contains(where: { !$0.isTerminated }) {
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
    }

    @discardableResult
    internal static func ensureCLISymlink(
        to binaryURL: URL,
        candidateBinDirs: [URL]? = nil,
        fileManager: FileManager = .default
    ) -> URL? {
        guard fileManager.fileExists(atPath: binaryURL.path) else { return nil }
        let dirs = candidateBinDirs ?? [
            URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true),
            URL(fileURLWithPath: "/usr/local/bin", isDirectory: true),
            PathConstants.effectiveHomeDirectory.appendingPathComponent(".local/bin", isDirectory: true)
        ]

        func isBrewCellarSymlink(at url: URL) -> Bool {
            guard let target = try? fileManager.destinationOfSymbolicLink(atPath: url.path) else { return false }
            return target.contains("Cellar/agymg")
        }

        func replaceSymlink(at linkURL: URL) -> Bool {
            if fileManager.fileExists(atPath: linkURL.path) || (try? fileManager.destinationOfSymbolicLink(atPath: linkURL.path)) != nil {
                guard (try? fileManager.removeItem(at: linkURL)) != nil else { return false }
            }
            do {
                try fileManager.createSymbolicLink(atPath: linkURL.path, withDestinationPath: binaryURL.path)
                return true
            } catch {
                return false
            }
        }

        // 1. Prefer updating an existing non-Cellar CLI symlink so the user's current PATH entry stays fresh.
        for dir in dirs where fileManager.isWritableFile(atPath: dir.path) {
            let linkURL = dir.appendingPathComponent("agymg")
            if (try? fileManager.destinationOfSymbolicLink(atPath: linkURL.path)) != nil,
               !isBrewCellarSymlink(at: linkURL) {
                if replaceSymlink(at: linkURL) {
                    return linkURL
                }
            }
        }

        // 2. Otherwise link into the first writable standard bin directory without clobbering a Homebrew Cellar link.
        for dir in dirs {
            var isDir: ObjCBool = false
            if !fileManager.fileExists(atPath: dir.path, isDirectory: &isDir) {
                if dir.path.hasSuffix("/.local/bin") {
                    try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
                } else {
                    continue
                }
            } else if !isDir.boolValue {
                continue
            }
            guard fileManager.isWritableFile(atPath: dir.path) else { continue }
            let linkURL = dir.appendingPathComponent("agymg")
            if isBrewCellarSymlink(at: linkURL) {
                continue
            }
            if replaceSymlink(at: linkURL) {
                return linkURL
            }
        }

        return nil
    }

    // MARK: - Subcommand: uninstall
    private static func handleUninstall(args: [String]) async -> CLIExecutionResult {
        let usage = "agymg uninstall --restore [--purge-vault] [--json]"
        var restore = false
        var purgeVault = false
        var outputJSON = false

        for arg in args {
            switch arg {
            case "--help", "-h":
                return CLIExecutionResult(exitCode: 0, stdout: "Usage: \(usage)")
            case "--restore":
                restore = true
            case "--purge-vault":
                purgeVault = true
            case "--json":
                outputJSON = true
            default:
                return usageError("Unknown flag '\(arg)' for 'uninstall'.", usage: usage)
            }
        }

        guard restore else {
            return CLIExecutionResult(
                exitCode: 2,
                stderr: "Usage: \(usage)\nPass --restore to convert symlinked skills/plugins back into standalone directories and clean agymg wrappers and hooks."
            )
        }

        if !PathConstants.isRunningUnderTests && !PathConstants.hasEnvironmentOverride {
            stopRunningGUIInstances()
        }

        var projects: [ProjectProfile] = []
        if let data = try? Data(contentsOf: PathConstants.vaultProjectsFile),
           let saved = try? JSONDecoder().decode([ProjectProfile].self, from: data) {
            projects = saved
        } else {
            let vault = VaultService()
            projects = await vault.loadSavedProjectsWithoutTCC()
        }

        let syncEngine = SyncEngine()
        do {
            let summary = try await syncEngine.uninstallAndRestore(projects: projects, purgeVault: purgeVault)
            if outputJSON {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                let data = try encoder.encode(summary)
                let str = String(data: data, encoding: .utf8) ?? "{}"
                return CLIExecutionResult(exitCode: 0, stdout: str)
            }

            var lines: [String] = []
            lines.append("Restored standalone agent configuration successfully:")
            lines.append("- Restored global skills: \(summary.restoredGlobalSkills.count)")
            lines.append("- Restored global plugins: \(summary.restoredGlobalPlugins.count)")
            lines.append("- Removed project agy-manager wrappers: \(summary.removedProjectWrappers.count)")
            lines.append("- Removed project Vault symlinks: \(summary.removedProjectSymlinks.count)")
            lines.append("- Removed Claude OAuth helper script: \(summary.removedHelperScript ? "yes" : "no")")
            lines.append("- Cleaned Claude SessionStart hooks: \(summary.cleanedClaudeHooks ? "yes" : "no")")
            if summary.purgedVault {
                lines.append("- Purged Master Vault: \(summary.vaultPath)")
            } else {
                lines.append("- Preserved Master Vault & backups at: \(summary.vaultPath) (pass --purge-vault to delete)")
            }
            lines.append("")
            lines.append("To remove the app bundle and CLI binary:")
            lines.append("  brew uninstall agymg")
            lines.append("  rm -rf /Applications/agymg.app ~/Applications/agymg.app /opt/homebrew/bin/agymg /usr/local/bin/agymg ~/.local/bin/agymg")
            return CLIExecutionResult(exitCode: 0, stdout: lines.joined(separator: "\n"))
        } catch {
            return CLIExecutionResult(exitCode: 1, stderr: "Uninstall restore failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Snapshot & Resolution Helpers
    private static func buildSnapshot(
        for rawPath: String,
        vault: VaultService,
        source: String,
        readOnly: Bool
    ) async -> CLIBriefResponse {
        let projects = await vault.loadSavedProjectsWithoutTCC(allowingCWD: rawPath)
        let servers: [MCPServerDefinition]
        if readOnly {
            servers = await vault.loadServersReadOnly()
        } else {
            let safeProjects = projects.filter { canSafelyScanProject($0.path, allowingCWD: rawPath) }
            let (scanned, _) = await vault.scanAndIngestServers(projects: safeProjects)
            servers = scanned
        }
        let globalSelection = await vault.loadGlobalSelection()

        let skillScanner = SkillScannerService()
        let pluginScanner = PluginScannerService()
        let recService = ProjectRecommendationService()

        let allSkills = skillScanner.scanVaultSkills(readOnly: readOnly)
        let allPlugins: [PluginDefinition]
        if readOnly {
            allPlugins = pluginScanner.scanAllPlugins(projects: [], readOnly: true)
        } else {
            let safeProjects = projects.filter { canSafelyScanProject($0.path, allowingCWD: rawPath) }
            allPlugins = pluginScanner.scanAllPlugins(projects: safeProjects, readOnly: false)
        }

        let (project, isRegistered) = resolveOrCreateProject(for: rawPath, in: projects)
        let localSkills = skillScanner.scanProjectLocalSkills(projectPath: project.path)
        let localSkillIds = Set(localSkills.map(\.id))

        let stack = recService.inspectStack(at: project.path)
        let recommendations = recService.buildRecommendations(
            stack: stack,
            project: project,
            availableServers: servers,
            globalServerIds: globalSelection.enabledMCPServerIds,
            availableSkills: allSkills,
            globalSkillIds: globalSelection.enabledSkillIds,
            projectLocalSkillIds: localSkillIds,
            availablePlugins: allPlugins,
            globalPluginIds: globalSelection.enabledPluginIds
        )

        // Strictly honor readOnly: never write active_context.json during read-only hooks/queries.
        if !readOnly {
            let context = ActiveWorkspaceContext(
                projectPath: project.path,
                projectId: project.id,
                projectName: project.name,
                source: source,
                updatedAt: Date()
            )
            await vault.saveActiveContext(context)
        }
        notifyMenuBarApp(
            projectPath: project.path,
            projectId: project.id,
            projectName: project.name,
            source: source,
            didMutateVault: false
        )

        let projectMCPs = servers
            .filter { project.enabledMCPServerIds.contains($0.id) }
            .map { CLISafeResourceItem(id: $0.id, name: $0.name, category: $0.category) }

        let globalMCPs = servers
            .filter { globalSelection.enabledMCPServerIds.contains($0.id) }
            .map { CLISafeResourceItem(id: $0.id, name: $0.name, category: $0.category) }

        let projectSkills = allSkills
            .filter { project.enabledSkillIds.contains($0.id) }
            .map { CLISafeResourceItem(id: $0.id, name: $0.name, category: $0.category, description: $0.description) }

        let projectSkillIdSet = Set(projectSkills.map(\.id))
        let localSkillItems = localSkills
            .filter { !projectSkillIdSet.contains($0.id) }
            .map { CLISafeResourceItem(id: $0.id, name: $0.name, category: $0.category, description: $0.description) }

        let globalSkills = allSkills
            .filter { globalSelection.enabledSkillIds.contains($0.id) }
            .map { CLISafeResourceItem(id: $0.id, name: $0.name, category: $0.category, description: $0.description) }

        let projectPlugins = allPlugins
            .filter { project.enabledPluginIds.contains($0.id) }
            .map { CLISafeResourceItem(id: $0.id, name: $0.name, description: $0.description) }

        let globalPlugins = allPlugins
            .filter { globalSelection.enabledPluginIds.contains($0.id) }
            .map { CLISafeResourceItem(id: $0.id, name: $0.name, description: $0.description) }

        let activeServerIds = globalSelection.enabledMCPServerIds.union(project.enabledMCPServerIds)
        let activeSkillIds = globalSelection.enabledSkillIds.union(project.enabledSkillIds).union(localSkillIds)
        let activePluginIds = globalSelection.enabledPluginIds.union(project.enabledPluginIds)

        let inactiveMCPs = servers
            .filter { !activeServerIds.contains($0.id) }
            .map { CLISafeResourceItem(id: $0.id, name: $0.name, category: $0.category) }

        let inactiveSkills = allSkills
            .filter { !activeSkillIds.contains($0.id) }
            .map { CLISafeResourceItem(id: $0.id, name: $0.name, category: $0.category, description: $0.description) }

        let inactivePlugins = allPlugins
            .filter { !activePluginIds.contains($0.id) }
            .map { CLISafeResourceItem(id: $0.id, name: $0.name, description: $0.description) }

        let isEmptySetup = projectMCPs.isEmpty
            && projectSkills.isEmpty
            && localSkillItems.isEmpty
            && projectPlugins.isEmpty

        return CLIBriefResponse(
            project: CLIBriefProjectSection(
                id: project.id,
                name: project.name,
                path: project.path,
                isRegistered: isRegistered,
                stackLabels: stack.stackLabels,
                isEmptyProjectSetup: isEmptySetup
            ),
            active: CLIBriefActiveSection(
                projectMCPs: projectMCPs,
                globalMCPs: globalMCPs,
                projectSkills: projectSkills,
                localSkills: localSkillItems,
                globalSkills: globalSkills,
                projectPlugins: projectPlugins,
                globalPlugins: globalPlugins
            ),
            recommendations: recommendations,
            vaultCatalog: CLIBriefCatalogSection(
                inactiveMCPs: inactiveMCPs,
                inactiveSkills: inactiveSkills,
                inactivePlugins: inactivePlugins
            )
        )
    }

    public static func resolveOrCreateProject(
        for rawPath: String,
        in projects: [ProjectProfile]
    ) -> (project: ProjectProfile, isRegistered: Bool) {
        let fm = FileManager.default
        let stdInput = URL(fileURLWithPath: rawPath).standardizedFileURL.path
        let canonicalInput = URL(fileURLWithPath: rawPath).resolvingSymlinksInPath().path

        func safeProjectPath(_ projPath: String) -> String {
            let stdProj = URL(fileURLWithPath: projPath).standardizedFileURL.path
            if PathConstants.isTCCProtectedPath(projPath)
                && stdInput != stdProj
                && !stdInput.hasPrefix(stdProj + "/") {
                return stdProj
            }
            return URL(fileURLWithPath: projPath).resolvingSymlinksInPath().path
        }

        // 1. Match longest registered project path prefix (handles subdirectories and nested monorepo packages)
        let annotated = projects.map { (proj: $0, canonical: safeProjectPath($0.path)) }
            .sorted { $0.canonical.count > $1.canonical.count }
        for entry in annotated {
            if canonicalInput == entry.canonical || canonicalInput.hasPrefix(entry.canonical + "/") {
                return (entry.proj, true)
            }
        }

        // 2. Walk up to git root if inside an unregistered git repository (without probing TCC-protected Desktop/Documents/Downloads)
        var currentURL = URL(fileURLWithPath: canonicalInput, isDirectory: true)
        let homeStd = PathConstants.effectiveHomeDirectory.standardizedFileURL.path
        var stopPaths: Set<String> = [
            "/",
            homeStd,
            "\(homeStd)/Desktop",
            "\(homeStd)/Desktop/Projects",
            "\(homeStd)/Documents",
            "\(homeStd)/Downloads",
            "\(homeStd)/Projects",
            "\(homeStd)/Developer",
            "\(homeStd)/Code",
            "\(homeStd)/workspace"
        ]
        if let customProj = PathConstants.customProjectsDirectory?.resolvingSymlinksInPath().path {
            stopPaths.insert(customProj)
        } else if PathConstants.isRunningUnderTests || PathConstants.hasEnvironmentOverride {
            stopPaths.insert(PathConstants.defaultProjectsDirectory.resolvingSymlinksInPath().path)
        }
        if let authorizedRoot = ProjectFolderAccessManager.shared.authorizedDirectoryURL?.standardizedFileURL.path {
            stopPaths.insert(authorizedRoot)
        }
        var resolvedRootURL = currentURL
        while !stopPaths.contains(currentURL.path) {
            if fm.fileExists(atPath: currentURL.appendingPathComponent(".git").path)
                || fm.fileExists(atPath: currentURL.appendingPathComponent(".agents").path) {
                resolvedRootURL = currentURL
                break
            }
            let parent = currentURL.deletingLastPathComponent()
            if parent.path == currentURL.path { break }
            currentURL = parent
        }

        let name = resolvedRootURL.lastPathComponent.isEmpty ? "workspace" : resolvedRootURL.lastPathComponent
        let existingIds = Set(projects.map(\.id))
        let uniqueId: String
        if existingIds.contains(name) {
            let parentName = resolvedRootURL.deletingLastPathComponent().lastPathComponent
            let shortHash = PathConstants.stableShortHash(resolvedRootURL.path, length: 6)
            let candidate = parentName.isEmpty ? "\(name)-\(shortHash)" : "\(parentName)-\(name)"
            uniqueId = existingIds.contains(candidate) ? "\(name)-\(shortHash)" : candidate
        } else {
            uniqueId = name
        }
        var ephemeral = ProjectProfile(id: uniqueId, name: name, path: resolvedRootURL.path)

        // Inspect existing .agents/plugins, .agents/skills, and discovery manifests on disk
        let pluginsDir = resolvedRootURL.appendingPathComponent(".agents/plugins", isDirectory: true)
        if let pluginFolders = try? fm.contentsOfDirectory(at: pluginsDir, includingPropertiesForKeys: nil) {
            for pluginFolder in pluginFolders where !pluginFolder.lastPathComponent.hasPrefix(".") {
                let pluginName = pluginFolder.lastPathComponent
                guard PathConstants.isSafeResourceId(pluginName) else { continue }
                if pluginName == "agy-manager" {
                    let mcpFile = pluginFolder.appendingPathComponent("mcp_config.json")
                    if let data = try? Data(contentsOf: mcpFile),
                       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let servers = json["mcpServers"] as? [String: Any] {
                        for key in servers.keys where PathConstants.isSafeResourceId(key) {
                            ephemeral.enabledMCPServerIds.insert(key)
                        }
                    }
                } else {
                    ephemeral.enabledPluginIds.insert(pluginName)
                }
            }
        }
        ephemeral.enabledPluginIds.formUnion(SyncEngine.readManifestPluginIds(at: resolvedRootURL))

        let skillsDir = resolvedRootURL.appendingPathComponent(".agents/skills", isDirectory: true)
        if let skillFolders = try? fm.contentsOfDirectory(at: skillsDir, includingPropertiesForKeys: nil) {
            for skillFolder in skillFolders where !skillFolder.lastPathComponent.hasPrefix(".") {
                let skillName = skillFolder.lastPathComponent
                guard PathConstants.isSafeResourceId(skillName) else { continue }
                if (try? fm.destinationOfSymbolicLink(atPath: skillFolder.path)) != nil || SyncEngine.isManagedCopy(at: skillFolder) {
                    ephemeral.enabledSkillIds.insert(skillName)
                }
            }
        }
        ephemeral.enabledSkillIds.formUnion(SyncEngine.readManifestSkillIds(at: resolvedRootURL))

        return (ephemeral, false)
    }

    private static func notifyMenuBarApp(
        projectPath: String,
        projectId: String?,
        projectName: String?,
        source: String,
        didMutateVault: Bool
    ) {
        guard !PathConstants.isRunningUnderTests && !PathConstants.hasEnvironmentOverride else { return }
        var userInfo: [String: String] = [
            "projectPath": projectPath,
            "source": source,
            "didMutateVault": didMutateVault ? "true" : "false"
        ]
        if let projectId { userInfo["projectId"] = projectId }
        if let projectName { userInfo["projectName"] = projectName }

        DistributedNotificationCenter.default().postNotificationName(
            PathConstants.contextDidChangeNotification,
            object: nil,
            userInfo: userInfo,
            deliverImmediately: true
        )
    }

    // MARK: - Output Formatting
    private static func formatBriefMarkdown(_ brief: CLIBriefResponse) -> String {
        var lines: [String] = []
        let proj = brief.project
        let stackText = proj.stackLabels.isEmpty ? "" : " (\(proj.stackLabels.joined(separator: ", ")))"
        lines.append("# 📦 Vault Brief: \(proj.name)\(stackText)")
        lines.append("Path: `\(proj.path)`")
        lines.append("")

        let pMCP = brief.active.projectMCPs.map(\.id)
        let gMCP = brief.active.globalMCPs.map(\.id)
        let pSkills = brief.active.projectSkills.map(\.id)
        let lSkills = brief.active.localSkills.map(\.id)
        let gSkills = brief.active.globalSkills.map(\.id)
        let pPlugins = brief.active.projectPlugins.map(\.id)
        let gPlugins = brief.active.globalPlugins.map(\.id)

        lines.append("## 1. Active in This Project")
        lines.append("- **Project MCP (\(pMCP.count)):** \(pMCP.isEmpty ? "none" : pMCP.joined(separator: ", "))")
        lines.append("- **Global MCP (\(gMCP.count)):** \(gMCP.isEmpty ? "none" : gMCP.joined(separator: ", "))")
        lines.append("- **Project Skills (\(pSkills.count)):** \(pSkills.isEmpty ? "none" : pSkills.joined(separator: ", "))")
        if !lSkills.isEmpty {
            lines.append("- **Local Repo Skills (\(lSkills.count)):** \(lSkills.joined(separator: ", "))")
        }
        lines.append("- **Global Skills (\(gSkills.count)):** \(gSkills.isEmpty ? "none" : gSkills.joined(separator: ", "))")
        if !pPlugins.isEmpty || !gPlugins.isEmpty {
            let allPlug = (pPlugins.map { "\($0) (proj)" } + gPlugins.map { "\($0) (global)" }).joined(separator: ", ")
            lines.append("- **Plugins:** \(allPlug)")
        }
        lines.append("")

        lines.append("## 2. Recommended from Vault (\(brief.recommendations.count))")
        if brief.recommendations.isEmpty {
            lines.append("- All recognized recommendations for this stack are already active.")
        } else {
            for rec in brief.recommendations {
                lines.append("- **[\(rec.kind.displayLabel)] `\(rec.id)`** — \(rec.reason)")
            }
        }
        lines.append("")

        lines.append("## 3. Available in Vault Catalog (on demand)")
        let inMCP = brief.vaultCatalog.inactiveMCPs.map(\.id)
        let inSkills = brief.vaultCatalog.inactiveSkills.map(\.id)
        let inPlugins = brief.vaultCatalog.inactivePlugins.map(\.id)
        lines.append("- **Other MCP (\(inMCP.count)):** \(inMCP.isEmpty ? "none" : inMCP.joined(separator: ", "))")
        lines.append("- **Other Skills (\(inSkills.count)):** \(inSkills.isEmpty ? "none" : inSkills.joined(separator: ", "))")
        lines.append("- **Other Plugins (\(inPlugins.count)):** \(inPlugins.isEmpty ? "none" : inPlugins.joined(separator: ", "))")

        return lines.joined(separator: "\n")
    }

    private static func buildSetSummaryMessage(
        targetName: String,
        enabledMCP: [String],
        disabledMCP: [String],
        enabledSkill: [String],
        disabledSkill: [String],
        enabledPlugin: [String],
        disabledPlugin: [String],
        unknownIds: [String],
        skippedDuplicateMCPs: [String] = [],
        requiresReload: Bool
    ) -> String {
        var parts: [String] = []
        if !enabledMCP.isEmpty { parts.append("+MCP: \(enabledMCP.joined(separator: ", "))") }
        if !disabledMCP.isEmpty { parts.append("-MCP: \(disabledMCP.joined(separator: ", "))") }
        if !enabledSkill.isEmpty { parts.append("+Skill: \(enabledSkill.joined(separator: ", "))") }
        if !disabledSkill.isEmpty { parts.append("-Skill: \(disabledSkill.joined(separator: ", "))") }
        if !enabledPlugin.isEmpty { parts.append("+Plugin: \(enabledPlugin.joined(separator: ", "))") }
        if !disabledPlugin.isEmpty { parts.append("-Plugin: \(disabledPlugin.joined(separator: ", "))") }

        var msg = "Synchronized '\(targetName)': \(parts.joined(separator: " | "))."
        if !skippedDuplicateMCPs.isEmpty {
            msg += " Skipped/replaced duplicate standalone MCP(s) already provided by plugin(s): \(skippedDuplicateMCPs.joined(separator: ", "))."
        }
        if !unknownIds.isEmpty {
            msg += " Unknown IDs in Vault: \(unknownIds.joined(separator: ", "))."
        }
        if requiresReload {
            msg += " Note: MCP server changes require a session reload or new chat, while skills are active immediately."
        }
        return msg
    }

    private static func formatSetOutput(_ response: CLISetResponse, asJSON: Bool) -> CLIExecutionResult {
        let hasUnknowns = !response.unknownIds.isEmpty
        let exitCode: Int32 = hasUnknowns ? 1 : 0
        let stderr = hasUnknowns
            ? "Error: Unknown resource ID(s) in Vault: \(response.unknownIds.joined(separator: ", "))"
            : ""

        if asJSON {
            if let str = encodePrettyJSON(response) {
                return CLIExecutionResult(exitCode: exitCode, stdout: str, stderr: stderr)
            }
        }
        return CLIExecutionResult(exitCode: exitCode, stdout: response.message, stderr: stderr)
    }

    private static func buildSlimSessionHookSummary(_ brief: CLIBriefResponse) -> String {
        let globalMCPIds = brief.active.globalMCPs.map(\.id).sorted()
        let globalMCPSet = Set(globalMCPIds)
        let projMCPIds = brief.active.projectMCPs.map(\.id).filter { !globalMCPSet.contains($0) }.sorted()

        let globalSkillIds = brief.active.globalSkills.map(\.id).sorted()
        let globalSkillSet = Set(globalSkillIds)
        let projSkillIds = Set(brief.active.projectSkills.map(\.id))
            .union(brief.active.localSkills.map(\.id))
            .subtracting(globalSkillSet)
            .sorted()

        let globalPluginIds = brief.active.globalPlugins.map(\.id).sorted()
        let globalPluginSet = Set(globalPluginIds)
        let projPluginIds = brief.active.projectPlugins.map(\.id).filter { !globalPluginSet.contains($0) }.sorted()

        let stackSuffix = brief.project.stackLabels.isEmpty
            ? ""
            : " (\(brief.project.stackLabels.joined(separator: ", ")))"

        var lines: [String] = []
        lines.append("[agymg] Workspace: \(brief.project.name)\(stackSuffix) — \(brief.project.path)")

        let mcpSummary: String
        if projMCPIds.isEmpty {
            mcpSummary = globalMCPIds.isEmpty ? "none" : "\(globalMCPIds.count) global (\(globalMCPIds.prefix(6).joined(separator: ", "))\(globalMCPIds.count > 6 ? ", ..." : ""))"
        } else {
            mcpSummary = "\(projMCPIds.joined(separator: ", ")) (+\(globalMCPIds.count) global)"
        }
        lines.append("Active MCPs: \(mcpSummary)")

        let skillSummary: String
        if projSkillIds.isEmpty {
            skillSummary = "\(globalSkillIds.count) global"
        } else if projSkillIds.count <= 6 {
            skillSummary = "\(projSkillIds.joined(separator: ", ")) (+\(globalSkillIds.count) global)"
        } else {
            skillSummary = "\(projSkillIds.prefix(6).joined(separator: ", ")) +\(projSkillIds.count - 6) more (+\(globalSkillIds.count) global)"
        }
        lines.append("Active Skills: \(skillSummary)")

        if !projPluginIds.isEmpty || !globalPluginIds.isEmpty {
            let pluginParts = projPluginIds.isEmpty
                ? "\(globalPluginIds.count) global"
                : "\(projPluginIds.joined(separator: ", ")) (+\(globalPluginIds.count) global)"
            lines.append("Active Plugins: \(pluginParts)")
        }

        if !brief.recommendations.isEmpty {
            let topRecs = brief.recommendations.prefix(3).map { "\($0.kind.rawValue):\($0.id)" }.joined(separator: ", ")
            lines.append("Suggested (top \(min(3, brief.recommendations.count))): \(topRecs)")
        } else if brief.project.isEmptyProjectSetup {
            let stackDesc = brief.project.stackLabels.isEmpty ? "workspace" : brief.project.stackLabels.joined(separator: " + ")
            lines.append("Note: 0 project-scoped MCPs/skills enabled for \(stackDesc).")
        }

        // Include at most 2 concise workspace safety warnings (only when project has managed resources).
        if !brief.project.isEmptyProjectSetup {
            let projProfile = ProjectProfile(
                id: brief.project.id,
                name: brief.project.name,
                path: brief.project.path,
                enabledMCPServerIds: Set(brief.active.projectMCPs.map(\.id)),
                enabledSkillIds: Set(brief.active.projectSkills.map(\.id)),
                enabledPluginIds: Set(brief.active.projectPlugins.map(\.id))
            )
            let audit = ProjectAuditService().audit(project: projProfile)
            let warnings = audit.items.compactMap { item -> String? in
                guard item.status == .failed || item.status == .warning else { return nil }
                if item.id == "gitignore" && projProfile.enabledMCPServerIds.isEmpty && item.status == .warning {
                    return nil
                }
                return "\(item.title): \(item.detail)"
            }
            if !warnings.isEmpty {
                lines.append("Warnings: \(warnings.prefix(2).joined(separator: "; "))")
            }
        }

        lines.append("Tools: run /vault, 'agymg brief', 'agymg set', or 'agymg import-skill' (find-skills) when needed.")
        return lines.joined(separator: "\n")
    }

    private static func formatAntigravitySessionStartJSON(_ brief: CLIBriefResponse) -> String {
        let systemMsg = buildSlimSessionHookSummary(brief)

        // Note: Do NOT include HookSystemMessage.metadata map<string, string> here;
        // Antigravity 2.0's utils.ScrubInternalFields (proto_utils.go:34) panics with
        // "type mismatch: cannot convert string to message" when iterating map<string, string>.
        let payload: [String: Any] = [
            "injectSteps": [
                [
                    "systemMessage": [
                        "systemMessage": systemMsg
                    ]
                ]
            ]
        ]

        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "{}"
    }

    private static func formatClaudeSessionStartText(_ brief: CLIBriefResponse) -> String {
        let systemMsg = buildSlimSessionHookSummary(brief)
        return "# agymg Workspace\n\n\(systemMsg)"
    }

    public static let helpText = """
    agymg — Antigravity & Claude Code Control Center CLI

    USAGE:
      agymg status [--project <path>] [--json]
      agymg list [mcps|skills|plugins|projects] [--project <path>] [--json]
      agymg sync [--project <path>] [--json]
      agymg health [--project <path>] [--fix] [--json]
      agymg brief [--project <path>] [--json]
      agymg set [--project <path> | --global] [options] [--json]
      agymg doctor [--project <path>] [--json]
      agymg import-skill <path-or-github-url> [--id <skill-id>] [--overwrite] [--json]
      agymg hook-session-start [--format antigravity|claude-text] [--project <path>]
      agymg install-app [--dest <dir>] [--source <path>]
      agymg uninstall --restore [--purge-vault] [--json]
      agymg --version

    OPTIONS FOR 'set':
      --project <path>         Target project directory (defaults to current directory)
      --global                 Apply changes to Global Core instead of a project
      --enable-mcp <ids>       Comma-separated MCP server IDs to enable
      --disable-mcp <ids>      Comma-separated MCP server IDs to disable
      --enable-skill <ids>     Comma-separated Vault skill IDs to enable
      --disable-skill <ids>    Comma-separated Vault skill IDs to disable
      --enable-plugin <ids>    Comma-separated Vault plugin IDs to enable
      --disable-plugin <ids>   Comma-separated Vault plugin IDs to disable
      --json                   Output structured JSON response

    OPTIONS FOR 'uninstall':
      --restore                Restore symlinked skills/plugins to standalone directories and clean wrappers/hooks
      --purge-vault            Also delete ~/.gemini/manager-vault (including configuration backups)
      --json                   Output structured JSON summary
    """
}
