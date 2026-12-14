import Foundation
import Darwin

public enum MCPHealthState: String, Codable, Sendable, Equatable {
    case healthy
    case warning
    case error
    case unknown
}

public struct MCPServerHealthStatus: Codable, Sendable, Equatable, Identifiable {
    public var id: String { serverId }
    public let serverId: String
    public let state: MCPHealthState
    public let summary: String
    public let detail: String
    public let oauthExpiry: Date?
    public let isRemote: Bool

    public init(
        serverId: String,
        state: MCPHealthState,
        summary: String,
        detail: String,
        oauthExpiry: Date? = nil,
        isRemote: Bool
    ) {
        self.serverId = serverId
        self.state = state
        self.summary = summary
        self.detail = detail
        self.oauthExpiry = oauthExpiry
        self.isRemote = isRemote
    }
}

public enum DriftSeverity: String, Codable, Sendable, Equatable {
    case warning
    case error
}

public struct DriftIssue: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let scope: String
    public let target: String
    public let detail: String
    public let severity: DriftSeverity

    public init(id: String, scope: String, target: String, detail: String, severity: DriftSeverity) {
        self.id = id
        self.scope = scope
        self.target = target
        self.detail = detail
        self.severity = severity
    }
}

public struct DriftReport: Codable, Sendable, Equatable {
    public let issues: [DriftIssue]

    public var hasDrift: Bool {
        !issues.isEmpty
    }

    public init(issues: [DriftIssue]) {
        self.issues = issues
    }
}

public struct CLIDoctorAuditSummary: Codable, Sendable, Equatable {
    public let projectId: String
    public let projectName: String
    public let status: String
    public let warnings: [String]

    public init(projectId: String, projectName: String, status: String, warnings: [String]) {
        self.projectId = projectId
        self.projectName = projectName
        self.status = status
        self.warnings = warnings
    }
}

public struct CLIDoctorResponse: Codable, Sendable, Equatable {
    public let status: String
    public let serverHealth: [MCPServerHealthStatus]
    public let driftIssues: [DriftIssue]
    public let projectAudits: [CLIDoctorAuditSummary]
    public let errorCount: Int
    public let warningCount: Int

    public init(
        status: String,
        serverHealth: [MCPServerHealthStatus],
        driftIssues: [DriftIssue],
        projectAudits: [CLIDoctorAuditSummary],
        errorCount: Int,
        warningCount: Int
    ) {
        self.status = status
        self.serverHealth = serverHealth
        self.driftIssues = driftIssues
        self.projectAudits = projectAudits
        self.errorCount = errorCount
        self.warningCount = warningCount
    }
}

// MARK: - Proactive Guardrail Models

public enum GuardrailSeverity: String, Codable, Sendable, Equatable, CaseIterable {
    case info
    case warning
    case critical

    public var sortPriority: Int {
        switch self {
        case .critical: return 0
        case .warning: return 1
        case .info: return 2
        }
    }
}

public enum GuardrailCategory: String, Codable, Sendable, Equatable, CaseIterable {
    case oauthToken = "OAuth Token"
    case brokenHook = "Broken Hook"
    case secretPermissions = "Secret Permissions"
    case brokenSymlink = "Broken Symlink"
    case staleProject = "Stale Project"
    case toolCeiling = "Tool Ceiling"
    case duplicateMCP = "Duplicate MCP"
}

public enum GuardrailFixKind: Codable, Sendable, Equatable, Hashable {
    case chmod600(path: String)
    case pruneBrokenSymlink(path: String)
    case pruneStaleClaudeProject(claudeConfigPath: String, projectPath: String)
    case pruneStaleGeminiProject(projectFilePath: String)
}

public struct GuardrailIssue: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let severity: GuardrailSeverity
    public let category: GuardrailCategory
    public let title: String
    public let detail: String
    public let affectedPath: String
    public let fixKind: GuardrailFixKind?

    public init(
        id: String,
        severity: GuardrailSeverity,
        category: GuardrailCategory,
        title: String,
        detail: String,
        affectedPath: String,
        fixKind: GuardrailFixKind? = nil
    ) {
        self.id = id
        self.severity = severity
        self.category = category
        self.title = title
        self.detail = detail
        self.affectedPath = affectedPath
        self.fixKind = fixKind
    }
}

public struct GuardrailFixResult: Codable, Sendable, Equatable {
    public let issueId: String
    public let succeeded: Bool
    public let message: String
    public let backupPath: String?

    public init(issueId: String, succeeded: Bool, message: String, backupPath: String? = nil) {
        self.issueId = issueId
        self.succeeded = succeeded
        self.message = message
        self.backupPath = backupPath
    }
}

public struct MCPDiagnosticsService: Sendable {
    private struct OAuthTokenMeta {
        let hasAccessToken: Bool
        let hasRefreshToken: Bool
        let expiry: Date?
        let sourceFilePath: String
    }

    public init() {}

    public func inspectAllServers(_ servers: [MCPServerDefinition], referenceDate: Date = Date()) -> [String: MCPServerHealthStatus] {
        let oauthMeta = loadOAuthTokenMetadata()
        let needsAuthIds = loadNeedsAuthServerIds()
        var result: [String: MCPServerHealthStatus] = [:]
        for server in servers {
            result[server.id] = inspectServer(
                server,
                oauthMetaByURL: oauthMeta,
                needsAuthServerIds: needsAuthIds,
                referenceDate: referenceDate
            )
        }
        return result
    }

    public func inspectServer(
        _ server: MCPServerDefinition,
        referenceDate: Date = Date()
    ) -> MCPServerHealthStatus {
        inspectServer(
            server,
            oauthMetaByURL: loadOAuthTokenMetadata(),
            needsAuthServerIds: loadNeedsAuthServerIds(),
            referenceDate: referenceDate
        )
    }

    private func inspectServer(
        _ server: MCPServerDefinition,
        oauthMetaByURL: [String: OAuthTokenMeta],
        needsAuthServerIds: Set<String>,
        referenceDate: Date
    ) -> MCPServerHealthStatus {
        if let rawURL = server.serverUrl {
            return inspectRemoteServer(
                server,
                rawURL: rawURL,
                oauthMetaByURL: oauthMetaByURL,
                needsAuthServerIds: needsAuthServerIds,
                referenceDate: referenceDate
            )
        }
        return inspectStdioServer(server)
    }

    private func inspectRemoteServer(
        _ server: MCPServerDefinition,
        rawURL: String,
        oauthMetaByURL: [String: OAuthTokenMeta],
        needsAuthServerIds: Set<String>,
        referenceDate: Date
    ) -> MCPServerHealthStatus {
        let trimmedURL = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: trimmedURL),
              let scheme = parsed.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = parsed.host,
              !host.isEmpty else {
            let safeURLDisplay = trimmedURL.components(separatedBy: "?").first ?? trimmedURL
            return MCPServerHealthStatus(
                serverId: server.id,
                state: .error,
                summary: "Invalid URL",
                detail: "Remote server URL '\(safeURLDisplay)' is malformed or missing an HTTP/HTTPS host.",
                isRemote: true
            )
        }

        if let headersObj = server.config["headers"]?.objectValue {
            for (key, value) in headersObj.sorted(by: { $0.key < $1.key }) {
                if let str = value.stringValue, Self.isPlaceholderValue(str) {
                    return MCPServerHealthStatus(
                        serverId: server.id,
                        state: .warning,
                        summary: "Header unconfigured",
                        detail: "HTTP header '\(key)' has an empty or placeholder value.",
                        isRemote: true
                    )
                }
            }
        }

        if needsAuthServerIds.contains(server.id) {
            return MCPServerHealthStatus(
                serverId: server.id,
                state: .warning,
                summary: "Re-auth required",
                detail: "Claude Code authentication cache flagged '\(server.id)' as needing OAuth login.",
                isRemote: true
            )
        }

        let normalizedTarget = SyncEngine.normalizeServerURL(trimmedURL)
        let matchedMeta = oauthMetaByURL[normalizedTarget]
            ?? oauthMetaByURL.first(where: { key, _ in
                normalizedTarget.hasPrefix(key) || key.hasPrefix(normalizedTarget)
            })?.value

        if let meta = matchedMeta {
            if let expiry = meta.expiry {
                if expiry <= referenceDate {
                    if meta.hasRefreshToken {
                        return MCPServerHealthStatus(
                            serverId: server.id,
                            state: .warning,
                            summary: "Token expired (refreshable)",
                            detail: "OAuth access token expired; a refresh token is stored and will renew on next session.",
                            oauthExpiry: expiry,
                            isRemote: true
                        )
                    } else {
                        return MCPServerHealthStatus(
                            serverId: server.id,
                            state: .error,
                            summary: "OAuth expired",
                            detail: "OAuth access token expired with no refresh token stored.",
                            oauthExpiry: expiry,
                            isRemote: true
                        )
                    }
                }
                if expiry.timeIntervalSince(referenceDate) < 86_400 {
                    return MCPServerHealthStatus(
                        serverId: server.id,
                        state: .warning,
                        summary: "OAuth expiring soon",
                        detail: "OAuth token expires within 24 hours.",
                        oauthExpiry: expiry,
                        isRemote: true
                    )
                }
                return MCPServerHealthStatus(
                    serverId: server.id,
                    state: .healthy,
                    summary: "OAuth active",
                    detail: "Valid remote HTTPS/HTTP endpoint (\(host)) with active OAuth session.",
                    oauthExpiry: expiry,
                    isRemote: true
                )
            } else if meta.hasAccessToken || meta.hasRefreshToken {
                return MCPServerHealthStatus(
                    serverId: server.id,
                    state: .healthy,
                    summary: "OAuth configured",
                    detail: "Valid remote endpoint (\(host)) with OAuth credentials present.",
                    isRemote: true
                )
            }
        }

        return MCPServerHealthStatus(
            serverId: server.id,
            state: .healthy,
            summary: "Remote endpoint valid",
            detail: "Remote \(scheme.uppercased()) endpoint configured at \(host).",
            isRemote: true
        )
    }

    private func inspectStdioServer(_ server: MCPServerDefinition) -> MCPServerHealthStatus {
        guard let rawCmd = server.command?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawCmd.isEmpty else {
            return MCPServerHealthStatus(
                serverId: server.id,
                state: .error,
                summary: "Missing command",
                detail: "MCP server '\(server.id)' has neither a command nor a serverUrl configured.",
                isRemote: false
            )
        }

        guard let resolvedPath = resolveExecutablePath(for: rawCmd) else {
            return MCPServerHealthStatus(
                serverId: server.id,
                state: .error,
                summary: "Binary not found",
                detail: "Executable '\(rawCmd)' was not found on PATH or standard Homebrew/system directories.",
                isRemote: false
            )
        }

        if let envObj = server.config["env"]?.objectValue {
            for (key, value) in envObj.sorted(by: { $0.key < $1.key }) {
                if let str = value.stringValue, Self.isPlaceholderValue(str) {
                    return MCPServerHealthStatus(
                        serverId: server.id,
                        state: .warning,
                        summary: "Env var incomplete",
                        detail: "Environment variable '\(key)' has an empty or placeholder value.",
                        isRemote: false
                    )
                }
            }
        }

        return MCPServerHealthStatus(
            serverId: server.id,
            state: .healthy,
            summary: "Executable ready",
            detail: "Resolved binary at \(resolvedPath).",
            isRemote: false
        )
    }

    public func detectDrift(
        servers: [MCPServerDefinition],
        globalServerIds: Set<String>,
        skills: [SkillDefinition],
        globalSkillIds: Set<String>,
        projects: [ProjectProfile],
        plugins: [PluginDefinition] = [],
        globalPluginIds: Set<String> = []
    ) -> DriftReport {
        let fm = FileManager.default
        var issues: [DriftIssue] = []

        let serverMap = Dictionary(uniqueKeysWithValues: servers.map { ($0.id, $0) })
        let globalBundled = PluginScannerService.bundledMCPIndex(
            for: plugins,
            enabledPluginIds: globalPluginIds
        )
        // Mirror SyncEngine.syncGlobalConfig: standalone MCPs already provided by an enabled global plugin
        // are intentionally excluded from global standalone sync so no duplicate instance loads.
        let effectiveGlobalServerIds = globalServerIds.filter { serverId in
            globalBundled.conflictingPluginId(for: serverId, server: serverMap[serverId]) == nil
        }

        // 1. Global Antigravity mcp_config.json vs effective Global Core selection
        let agyMCPFile = PathConstants.globalMCPConfigFile.resolvingSymlinksInPath()
        let agyFileExists = fm.fileExists(atPath: agyMCPFile.path)
        if agyFileExists {
            if let data = try? Data(contentsOf: agyMCPFile),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let rawMCPServers = json["mcpServers"] {
                    if let mcpServers = rawMCPServers as? [String: [String: Any]] {
                        for id in effectiveGlobalServerIds.sorted() {
                            guard let entry = mcpServers[id] else {
                                issues.append(DriftIssue(
                                    id: "drift:agy-mcp-missing:\(id)",
                                    scope: "global",
                                    target: "antigravity:mcp_config.json",
                                    detail: "Global MCP '\(id)' is missing from ~/.gemini/config/mcp_config.json.",
                                    severity: .warning
                                ))
                                continue
                            }
                            if (entry["disabled"] as? Bool) == true {
                                issues.append(DriftIssue(
                                    id: "drift:agy-mcp-disabled:\(id)",
                                    scope: "global",
                                    target: "antigravity:mcp_config.json",
                                    detail: "Global MCP '\(id)' is marked disabled in ~/.gemini/config/mcp_config.json.",
                                    severity: .warning
                                ))
                            }
                        }
                        for (id, entry) in mcpServers.sorted(by: { $0.key < $1.key }) {
                            let isEnabledInFile = (entry["disabled"] as? Bool) != true
                            if isEnabledInFile
                                && !effectiveGlobalServerIds.contains(id)
                                && !globalBundled.allServerIds.contains(id) {
                                issues.append(DriftIssue(
                                    id: "drift:agy-mcp-extra:\(id)",
                                    scope: "global",
                                    target: "antigravity:mcp_config.json",
                                    detail: "MCP '\(id)' is active in ~/.gemini/config/mcp_config.json but not in Global Core.",
                                    severity: .warning
                                ))
                            }
                        }
                    } else {
                        issues.append(DriftIssue(
                            id: "drift:agy-mcp-corrupt",
                            scope: "global",
                            target: "antigravity:mcp_config.json",
                            detail: "~/.gemini/config/mcp_config.json has a malformed 'mcpServers' structure.",
                            severity: .error
                        ))
                    }
                } else {
                    for id in effectiveGlobalServerIds.sorted() {
                        issues.append(DriftIssue(
                            id: "drift:agy-mcp-missing:\(id)",
                            scope: "global",
                            target: "antigravity:mcp_config.json",
                            detail: "Global MCP '\(id)' is missing from ~/.gemini/config/mcp_config.json.",
                            severity: .warning
                        ))
                    }
                }
            } else {
                issues.append(DriftIssue(
                    id: "drift:agy-mcp-corrupt",
                    scope: "global",
                    target: "antigravity:mcp_config.json",
                    detail: "~/.gemini/config/mcp_config.json is corrupt or contains invalid JSON.",
                    severity: .error
                ))
            }
        } else if !effectiveGlobalServerIds.isEmpty {
            issues.append(DriftIssue(
                id: "drift:agy-mcp-file-missing",
                scope: "global",
                target: "antigravity:mcp_config.json",
                detail: "~/.gemini/config/mcp_config.json does not exist yet despite \(effectiveGlobalServerIds.count) global MCP(s).",
                severity: .warning
            ))
        }

        // 2. Global Claude ~/.claude.json mcpServers vs effectiveGlobalServerIds
        let claudeFile = PathConstants.claudeConfigFile.resolvingSymlinksInPath()
        let claudeFileExists = fm.fileExists(atPath: claudeFile.path)
        if claudeFileExists {
            if let data = try? Data(contentsOf: claudeFile),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let rawClaudeServers = json["mcpServers"], !(rawClaudeServers is [String: Any]) {
                    issues.append(DriftIssue(
                        id: "drift:claude-config-corrupt",
                        scope: "global",
                        target: "claude:.claude.json",
                        detail: "~/.claude.json has a malformed 'mcpServers' structure.",
                        severity: .error
                    ))
                } else {
                    let claudeServers = (json["mcpServers"] as? [String: Any]) ?? [:]
                    for id in effectiveGlobalServerIds.sorted() where claudeServers[id] == nil {
                        issues.append(DriftIssue(
                            id: "drift:claude-mcp-missing:\(id)",
                            scope: "global",
                            target: "claude:.claude.json",
                            detail: "Global MCP '\(id)' is missing from ~/.claude.json mcpServers.",
                            severity: .warning
                        ))
                    }
                }
            } else {
                issues.append(DriftIssue(
                    id: "drift:claude-config-corrupt",
                    scope: "global",
                    target: "claude:.claude.json",
                    detail: "~/.claude.json is corrupt or contains invalid JSON.",
                    severity: .error
                ))
            }
        } else if !effectiveGlobalServerIds.isEmpty {
            issues.append(DriftIssue(
                id: "drift:claude-config-missing",
                scope: "global",
                target: "claude:.claude.json",
                detail: "~/.claude.json does not exist yet despite \(effectiveGlobalServerIds.count) global MCP(s).",
                severity: .warning
            ))
        }

        // 3. Global Skills symlink checks (Antigravity + Claude Code)
        let availableSkillIds = Set(skills.map(\.id))
        let agySkillsDir = PathConstants.globalSkillsDirectory
        let claudeSkillsDir = PathConstants.claudeGlobalSkillsDirectory
        for id in globalSkillIds.sorted() where availableSkillIds.contains(id) {
            let agyLink = agySkillsDir.appendingPathComponent(id)
            if !fm.fileExists(atPath: agyLink.path) {
                let isBrokenSymlink = (try? fm.destinationOfSymbolicLink(atPath: agyLink.path)) != nil
                issues.append(DriftIssue(
                    id: "drift:agy-skill:\(id)",
                    scope: "global",
                    target: "antigravity:skills/\(id)",
                    detail: isBrokenSymlink
                        ? "Broken Antigravity symlink for global skill '\(id)'."
                        : "Global skill '\(id)' is not linked into ~/.gemini/config/skills/.",
                    severity: .warning
                ))
            }

            let claudeLink = claudeSkillsDir.appendingPathComponent(id)
            if !fm.fileExists(atPath: claudeLink.path) {
                let isBrokenSymlink = (try? fm.destinationOfSymbolicLink(atPath: claudeLink.path)) != nil
                issues.append(DriftIssue(
                    id: "drift:claude-skill:\(id)",
                    scope: "global",
                    target: "claude:skills/\(id)",
                    detail: isBrokenSymlink
                        ? "Broken Claude Code symlink for global skill '\(id)'."
                        : "Global skill '\(id)' is not linked into ~/.claude/skills/.",
                    severity: .warning
                ))
            }
        }

        // 4. Project audit drift for scoped projects (excluding plugin-bundled MCPs from agy-manager manifest check)
        let auditService = ProjectAuditService()
        for project in projects where !project.enabledMCPServerIds.isEmpty || !project.enabledSkillIds.isEmpty || !project.enabledPluginIds.isEmpty {
            let audit = auditService.audit(project: project, servers: servers, plugins: plugins)
            let expectedStandaloneMCPs = auditService.expectedStandaloneMCPServerIds(
                for: project,
                servers: servers,
                plugins: plugins
            )
            for item in audit.items {
                if item.status == .failed {
                    issues.append(DriftIssue(
                        id: "drift:proj:\(project.id):\(item.id)",
                        scope: "project:\(project.id)",
                        target: "\(project.name):\(item.title)",
                        detail: item.detail,
                        severity: .error
                    ))
                } else if item.status == .warning {
                    if item.id == "gitignore" && expectedStandaloneMCPs.isEmpty {
                        continue
                    }
                    issues.append(DriftIssue(
                        id: "drift:proj:\(project.id):\(item.id)",
                        scope: "project:\(project.id)",
                        target: "\(project.name):\(item.title)",
                        detail: item.detail,
                        severity: .warning
                    ))
                }
            }
        }

        // 5. Duplicate MCP detection (standalone MCP overlapping an enabled plugin's bundled MCP)
        if !plugins.isEmpty {
            for serverId in globalServerIds.sorted() {
                if let ownerPlugin = globalBundled.conflictingPluginId(for: serverId, server: serverMap[serverId]) {
                    issues.append(DriftIssue(
                        id: "drift:duplicate-mcp:global:\(serverId)",
                        scope: "global",
                        target: "global:\(serverId)",
                        detail: "Standalone MCP '\(serverId)' duplicates MCP bundled in enabled global plugin '\(ownerPlugin)'.",
                        severity: .warning
                    ))
                }
            }

            for project in projects where !project.enabledMCPServerIds.isEmpty && !project.enabledPluginIds.isEmpty {
                let projectBundled = PluginScannerService.bundledMCPIndex(for: plugins, enabledPluginIds: project.enabledPluginIds)
                for serverId in project.enabledMCPServerIds.sorted() {
                    if let ownerPlugin = projectBundled.conflictingPluginId(for: serverId, server: serverMap[serverId]) {
                        issues.append(DriftIssue(
                            id: "drift:duplicate-mcp:proj:\(project.id):\(serverId)",
                            scope: "project:\(project.id)",
                            target: "\(project.name):\(serverId)",
                            detail: "Standalone MCP '\(serverId)' duplicates MCP bundled in enabled plugin '\(ownerPlugin)'.",
                            severity: .warning
                        ))
                    }
                }
            }
        }

        return DriftReport(issues: issues)
    }

    public func runDoctor(
        servers: [MCPServerDefinition],
        globalServerIds: Set<String>,
        skills: [SkillDefinition],
        globalSkillIds: Set<String>,
        projects: [ProjectProfile],
        plugins: [PluginDefinition] = [],
        globalPluginIds: Set<String> = []
    ) -> CLIDoctorResponse {
        let serverMap = inspectAllServers(servers)
        let serverHealth = servers.compactMap { serverMap[$0.id] }.sorted { $0.serverId < $1.serverId }
        let drift = detectDrift(
            servers: servers,
            globalServerIds: globalServerIds,
            skills: skills,
            globalSkillIds: globalSkillIds,
            projects: projects,
            plugins: plugins,
            globalPluginIds: globalPluginIds
        )

        let auditService = ProjectAuditService()
        let projectAudits: [CLIDoctorAuditSummary] = projects.sorted { $0.id < $1.id }.map { project in
            let audit = auditService.audit(project: project, servers: servers, plugins: plugins)
            let expectedStandaloneMCPs = auditService.expectedStandaloneMCPServerIds(
                for: project,
                servers: servers,
                plugins: plugins
            )
            var hasFailed = false
            var hasWarning = false
            let warnings = audit.items.compactMap { item -> String? in
                guard item.status == .warning || item.status == .failed else { return nil }
                if item.id == "gitignore" && expectedStandaloneMCPs.isEmpty && item.status == .warning {
                    return nil
                }
                if item.status == .failed {
                    hasFailed = true
                } else if item.status == .warning {
                    hasWarning = true
                }
                return "\(item.title): \(item.detail)"
            }
            let effectiveStatus: String
            if hasFailed {
                effectiveStatus = ProjectSafetyAudit.AuditStatus.failed.title
            } else if hasWarning {
                effectiveStatus = ProjectSafetyAudit.AuditStatus.warning.title
            } else {
                effectiveStatus = ProjectSafetyAudit.AuditStatus.passed.title
            }
            return CLIDoctorAuditSummary(
                projectId: project.id,
                projectName: project.name,
                status: effectiveStatus,
                warnings: warnings
            )
        }

        let serverErrors = serverHealth.filter { $0.state == .error }.count
        let driftErrors = drift.issues.filter { $0.severity == .error }.count
        let driftErrorProjectIds = Set(
            drift.issues
                .filter { $0.severity == .error && $0.scope.hasPrefix("project:") }
                .map { String($0.scope.dropFirst("project:".count)) }
        )
        let uncountedFailedProjectAudits = projectAudits.filter {
            $0.status == ProjectSafetyAudit.AuditStatus.failed.title
                && !driftErrorProjectIds.contains($0.projectId)
        }.count
        let errorCount = serverErrors + driftErrors + uncountedFailedProjectAudits

        let serverWarnings = serverHealth.filter { $0.state == .warning }.count
        let driftWarnings = drift.issues.filter { $0.severity == .warning }.count
        let warningCount = serverWarnings + driftWarnings

        let status: String
        if errorCount > 0 {
            status = "error"
        } else if warningCount > 0 {
            status = "warning"
        } else {
            status = "healthy"
        }

        return CLIDoctorResponse(
            status: status,
            serverHealth: serverHealth,
            driftIssues: drift.issues,
            projectAudits: projectAudits,
            errorCount: errorCount,
            warningCount: warningCount
        )
    }

    // MARK: - Proactive Guardrails

    public func scanGuardrails(
        servers: [MCPServerDefinition] = [],
        globalServerIds: Set<String> = [],
        skills: [SkillDefinition] = [],
        globalSkillIds: Set<String> = [],
        projects: [ProjectProfile] = [],
        plugins: [PluginDefinition] = [],
        globalPluginIds: Set<String> = [],
        contextSnapshot: ContextUsageSnapshot? = nil,
        referenceDate: Date = Date()
    ) -> [GuardrailIssue] {
        var issues: [GuardrailIssue] = []

        issues.append(contentsOf: scanExpiredOAuthTokenGuardrails(referenceDate: referenceDate))
        issues.append(contentsOf: scanBrokenHookGuardrails(projects: projects))
        issues.append(contentsOf: scanSecretPermissionGuardrails())
        issues.append(contentsOf: scanBrokenSymlinkGuardrails(projects: projects))
        issues.append(contentsOf: scanStaleProjectGuardrails())
        issues.append(contentsOf: scanAntigravityToolCeilingGuardrails(
            servers: servers,
            globalServerIds: globalServerIds,
            globalSkillIds: globalSkillIds,
            projects: projects,
            plugins: plugins,
            globalPluginIds: globalPluginIds,
            contextSnapshot: contextSnapshot
        ))
        issues.append(contentsOf: scanDuplicateMCPGuardrails(
            servers: servers,
            globalServerIds: globalServerIds,
            projects: projects,
            plugins: plugins,
            globalPluginIds: globalPluginIds
        ))

        return issues.sorted { lhs, rhs in
            if lhs.severity.sortPriority != rhs.severity.sortPriority {
                return lhs.severity.sortPriority < rhs.severity.sortPriority
            }
            if lhs.category.rawValue != rhs.category.rawValue {
                return lhs.category.rawValue < rhs.category.rawValue
            }
            return lhs.id < rhs.id
        }
    }

    @discardableResult
    public func applyGuardrailFix(_ issue: GuardrailIssue) -> GuardrailFixResult {
        guard let fixKind = issue.fixKind else {
            return GuardrailFixResult(
                issueId: issue.id,
                succeeded: false,
                message: "Issue '\(issue.title)' requires manual remediation."
            )
        }
        return applyGuardrailFix(fixKind, issueId: issue.id)
    }

    @discardableResult
    public func applyGuardrailFix(_ fixKind: GuardrailFixKind, issueId: String = "") -> GuardrailFixResult {
        let fm = FileManager.default
        switch fixKind {
        case .chmod600(let path):
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else {
                return GuardrailFixResult(
                    issueId: issueId,
                    succeeded: false,
                    message: "Target file does not exist or is a directory: \(path)"
                )
            }
            let rc = Darwin.chmod(path, 0o600)
            guard rc == 0 else {
                return GuardrailFixResult(
                    issueId: issueId,
                    succeeded: false,
                    message: "chmod 0600 failed for \(path) (errno \(errno))."
                )
            }
            return GuardrailFixResult(
                issueId: issueId,
                succeeded: true,
                message: "Restricted permissions to 0600 on \(URL(fileURLWithPath: path).lastPathComponent)."
            )

        case .pruneBrokenSymlink(let path):
            // Safety guard: ONLY delete if it is genuinely a symlink AND its target is missing
            guard (try? fm.destinationOfSymbolicLink(atPath: path)) != nil else {
                return GuardrailFixResult(
                    issueId: issueId,
                    succeeded: false,
                    message: "Refused to remove non-symlink at \(path)."
                )
            }
            guard !fm.fileExists(atPath: path) else {
                return GuardrailFixResult(
                    issueId: issueId,
                    succeeded: false,
                    message: "Symlink at \(path) is no longer broken."
                )
            }
            do {
                try fm.removeItem(atPath: path)
                return GuardrailFixResult(
                    issueId: issueId,
                    succeeded: true,
                    message: "Removed broken symlink \(URL(fileURLWithPath: path).lastPathComponent)."
                )
            } catch {
                return GuardrailFixResult(
                    issueId: issueId,
                    succeeded: false,
                    message: "Failed to remove broken symlink: \(error.localizedDescription)"
                )
            }

        case .pruneStaleClaudeProject(let claudeConfigPath, let projectPath):
            guard !fm.fileExists(atPath: projectPath) else {
                return GuardrailFixResult(
                    issueId: issueId,
                    succeeded: false,
                    message: "Refused to prune '\(projectPath)' because the directory exists on disk."
                )
            }
            let configURL = URL(fileURLWithPath: claudeConfigPath).resolvingSymlinksInPath()
            do {
                return try FileLock.withFileLock(at: configURL) {
                    guard let data = try? Data(contentsOf: configURL),
                          var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          var projectsDict = root["projects"] as? [String: Any],
                          projectsDict[projectPath] != nil else {
                        return GuardrailFixResult(
                            issueId: issueId,
                            succeeded: false,
                            message: "Project entry '\(projectPath)' not found in \(configURL.lastPathComponent)."
                        )
                    }

                    guard let backupURL = createGuardrailBackup(of: configURL, label: "claude-json") else {
                        return GuardrailFixResult(
                            issueId: issueId,
                            succeeded: false,
                            message: "Aborted prune because backup creation failed."
                        )
                    }

                    projectsDict.removeValue(forKey: projectPath)
                    root["projects"] = projectsDict
                    do {
                        let updated = try JSONSerialization.data(
                            withJSONObject: root,
                            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                        )
                        try PathConstants.writeSecureData(updated, to: configURL, permissions: 0o600, preserveExistingPermissions: true)
                        return GuardrailFixResult(
                            issueId: issueId,
                            succeeded: true,
                            message: "Pruned stale project '\(projectPath)' from \(configURL.lastPathComponent).",
                            backupPath: backupURL.path
                        )
                    } catch {
                        return GuardrailFixResult(
                            issueId: issueId,
                            succeeded: false,
                            message: "Failed to write updated \(configURL.lastPathComponent): \(error.localizedDescription)",
                            backupPath: backupURL.path
                        )
                    }
                }
            } catch {
                return GuardrailFixResult(
                    issueId: issueId,
                    succeeded: false,
                    message: "Failed to lock \(configURL.lastPathComponent): \(error.localizedDescription)"
                )
            }

        case .pruneStaleGeminiProject(let projectFilePath):
            let fileURL = URL(fileURLWithPath: projectFilePath)
            guard fm.fileExists(atPath: fileURL.path),
                  fileURL.pathExtension.lowercased() == "json" else {
                return GuardrailFixResult(
                    issueId: issueId,
                    succeeded: false,
                    message: "Antigravity project config file does not exist: \(projectFilePath)"
                )
            }
            // Verify referenced folder(s) are still absent before deleting
            if let data = try? Data(contentsOf: fileURL),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let paths = Self.extractGeminiProjectFolderPaths(from: json)
                if paths.contains(where: { fm.fileExists(atPath: $0) }) {
                    return GuardrailFixResult(
                        issueId: issueId,
                        succeeded: false,
                        message: "Refused to prune \(fileURL.lastPathComponent) because a referenced folder exists on disk."
                    )
                }
            }
            guard let backupURL = createGuardrailBackup(of: fileURL, label: "gemini-project-\(fileURL.deletingPathExtension().lastPathComponent)") else {
                return GuardrailFixResult(
                    issueId: issueId,
                    succeeded: false,
                    message: "Aborted prune because backup creation failed."
                )
            }
            do {
                try fm.removeItem(at: fileURL)
                return GuardrailFixResult(
                    issueId: issueId,
                    succeeded: true,
                    message: "Pruned stale Antigravity project config \(fileURL.lastPathComponent).",
                    backupPath: backupURL.path
                )
            } catch {
                return GuardrailFixResult(
                    issueId: issueId,
                    succeeded: false,
                    message: "Failed to remove \(fileURL.lastPathComponent): \(error.localizedDescription)",
                    backupPath: backupURL.path
                )
            }
        }
    }

    // MARK: - Guardrail Detectors

    private func scanExpiredOAuthTokenGuardrails(referenceDate: Date) -> [GuardrailIssue] {
        let metaByURL = loadOAuthTokenMetadata()
        var issues: [GuardrailIssue] = []

        for (normalizedURL, meta) in metaByURL.sorted(by: { $0.key < $1.key }) {
            guard let expiry = meta.expiry else { continue }
            let safeHost = URL(string: normalizedURL)?.host ?? normalizedURL.components(separatedBy: "?").first ?? normalizedURL
            let hashId = PathConstants.stableShortHash(normalizedURL)

            if expiry <= referenceDate {
                let severity: GuardrailSeverity = meta.hasRefreshToken ? .warning : .critical
                let title = meta.hasRefreshToken
                    ? "Expired MCP OAuth token (refreshable): \(safeHost)"
                    : "Expired MCP OAuth token: \(safeHost)"
                let detail = meta.hasRefreshToken
                    ? "Access token for \(safeHost) expired; refresh token is stored and should re-authenticate on next session."
                    : "Access token for \(safeHost) expired with no refresh token stored; re-authentication required."
                issues.append(GuardrailIssue(
                    id: "guardrail:oauth-expired:\(hashId)",
                    severity: severity,
                    category: .oauthToken,
                    title: title,
                    detail: detail,
                    affectedPath: meta.sourceFilePath,
                    fixKind: nil
                ))
            } else if expiry.timeIntervalSince(referenceDate) < 86_400 {
                issues.append(GuardrailIssue(
                    id: "guardrail:oauth-expiring:\(hashId)",
                    severity: .warning,
                    category: .oauthToken,
                    title: "MCP OAuth token expiring soon: \(safeHost)",
                    detail: "OAuth token for \(safeHost) expires within 24 hours.",
                    affectedPath: meta.sourceFilePath,
                    fixKind: nil
                ))
            }
        }
        return issues
    }

    private func scanBrokenHookGuardrails(projects: [ProjectProfile] = []) -> [GuardrailIssue] {
        let fm = FileManager.default
        var issues: [GuardrailIssue] = []
        let projectPaths = projects.map(\.path).filter { !$0.isEmpty }

        // 1. Claude Code hooks (~/.claude/settings.json)
        let claudeSettingsURL = PathConstants.claudeSettingsFile.resolvingSymlinksInPath()
        if fm.fileExists(atPath: claudeSettingsURL.path),
           let data = try? Data(contentsOf: claudeSettingsURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let hooksObj = json["hooks"] {
            let extracted = Self.extractHookCommands(from: hooksObj)
            for hook in extracted {
                if let missingTarget = validateHookCommand(hook.command, projectPaths: projectPaths) {
                    let keyHash = PathConstants.stableShortHash("claude|\(hook.event)|\(hook.command)")
                    issues.append(GuardrailIssue(
                        id: "guardrail:broken-hook:claude:\(keyHash)",
                        severity: .warning,
                        category: .brokenHook,
                        title: "Broken Claude Code hook (\(hook.event))",
                        detail: "Hook references missing script or executable '\(missingTarget)'.",
                        affectedPath: claudeSettingsURL.path,
                        fixKind: nil
                    ))
                }
            }
        }

        // 2. Antigravity hooks (~/.gemini/config/hooks.json)
        let agyHooksURL = PathConstants.globalConfigDirectory.appendingPathComponent("hooks.json").resolvingSymlinksInPath()
        if fm.fileExists(atPath: agyHooksURL.path),
           let data = try? Data(contentsOf: agyHooksURL),
           let json = try? JSONSerialization.jsonObject(with: data) {
            let rootObj = (json as? [String: Any])?["hooks"] ?? json
            let extracted = Self.extractHookCommands(from: rootObj)
            for hook in extracted {
                if let missingTarget = validateHookCommand(hook.command, projectPaths: projectPaths) {
                    let keyHash = PathConstants.stableShortHash("agy|\(hook.event)|\(hook.command)")
                    issues.append(GuardrailIssue(
                        id: "guardrail:broken-hook:antigravity:\(keyHash)",
                        severity: .warning,
                        category: .brokenHook,
                        title: "Broken Antigravity hook (\(hook.event))",
                        detail: "Hook references missing script or executable '\(missingTarget)'.",
                        affectedPath: agyHooksURL.path,
                        fixKind: nil
                    ))
                }
            }
        }

        return issues
    }

    private func scanSecretPermissionGuardrails() -> [GuardrailIssue] {
        let fm = FileManager.default
        var issues: [GuardrailIssue] = []
        var checkedPaths: Set<String> = []

        func inspectPermissions(of url: URL, label: String) {
            let resolved = url.resolvingSymlinksInPath()
            guard checkedPaths.insert(resolved.path).inserted else { return }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: resolved.path, isDirectory: &isDir), !isDir.boolValue else { return }
            guard let attrs = try? fm.attributesOfItem(atPath: resolved.path),
                  let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue else {
                return
            }
            let permBits = mode & 0o777
            // Flag any group or world access bits (anything looser than 0o600)
            guard (permBits & 0o077) != 0 else { return }

            let isWorldAccessible = (permBits & 0o007) != 0
            let octalString = String(format: "0%03o", permBits)
            issues.append(GuardrailIssue(
                id: "guardrail:secret-perms:\(PathConstants.stableShortHash(resolved.path))",
                severity: isWorldAccessible ? .critical : .warning,
                category: .secretPermissions,
                title: "Overly permissive \(label): \(resolved.lastPathComponent)",
                detail: "File permissions are \(octalString) (expected 0600); embedded MCP tokens may be readable by other local users.",
                affectedPath: resolved.path,
                fixKind: .chmod600(path: resolved.path)
            ))
        }

        let configDir = PathConstants.globalConfigDirectory
        if let entries = try? fm.contentsOfDirectory(at: configDir, includingPropertiesForKeys: nil, options: []) {
            for fileURL in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = fileURL.lastPathComponent.lowercased()
                let isMCPBackup = name.hasPrefix("mcp_config") && (name.contains(".bak") || name.contains(".backup"))
                let isPrimaryMCP = name == "mcp_config.json"
                if isMCPBackup {
                    inspectPermissions(of: fileURL, label: "MCP backup file")
                } else if isPrimaryMCP {
                    inspectPermissions(of: fileURL, label: "MCP config")
                }
            }
        }

        inspectPermissions(of: PathConstants.engineMCPOAuthTokensFile, label: "OAuth token store")
        return issues
    }

    private func scanBrokenSymlinkGuardrails(projects: [ProjectProfile]) -> [GuardrailIssue] {
        let fm = FileManager.default
        var issues: [GuardrailIssue] = []
        var seenPaths: Set<String> = []

        var directoriesToScan: [(url: URL, label: String)] = [
            (PathConstants.globalSkillsDirectory, "~/.gemini/config/skills"),
            (PathConstants.claudeGlobalSkillsDirectory, "~/.claude/skills"),
            (PathConstants.effectiveHomeDirectory.appendingPathComponent(".agents/skills", isDirectory: true), "~/.agents/skills")
        ]

        for project in projects where !project.path.isEmpty {
            let projURL = URL(fileURLWithPath: project.path)
            directoriesToScan.append((projURL.appendingPathComponent(".agents/skills", isDirectory: true), "\(project.name)/.agents/skills"))
            directoriesToScan.append((projURL.appendingPathComponent(".claude/skills", isDirectory: true), "\(project.name)/.claude/skills"))
        }

        for entry in directoriesToScan {
            guard let items = try? fm.contentsOfDirectory(at: entry.url, includingPropertiesForKeys: nil, options: []) else {
                continue
            }
            for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard seenPaths.insert(item.path).inserted else { continue }
                guard let dest = try? fm.destinationOfSymbolicLink(atPath: item.path),
                      !fm.fileExists(atPath: item.path) else {
                    continue
                }
                issues.append(GuardrailIssue(
                    id: "guardrail:broken-symlink:\(PathConstants.stableShortHash(item.path))",
                    severity: .warning,
                    category: .brokenSymlink,
                    title: "Broken skill symlink: \(item.lastPathComponent)",
                    detail: "Symlink in \(entry.label) points to missing target '\(dest)'.",
                    affectedPath: item.path,
                    fixKind: .pruneBrokenSymlink(path: item.path)
                ))
            }
        }

        return issues
    }

    private func scanStaleProjectGuardrails() -> [GuardrailIssue] {
        let fm = FileManager.default
        var issues: [GuardrailIssue] = []

        // 1. Stale project paths inside ~/.claude.json
        let claudeConfigURL = PathConstants.claudeConfigFile.resolvingSymlinksInPath()
        if fm.fileExists(atPath: claudeConfigURL.path),
           let data = try? Data(contentsOf: claudeConfigURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let projectsDict = json["projects"] as? [String: Any] {
            for projectPath in projectsDict.keys.sorted() {
                guard projectPath.hasPrefix("/") else { continue }
                if !fm.fileExists(atPath: projectPath) {
                    let folderName = URL(fileURLWithPath: projectPath).lastPathComponent
                    issues.append(GuardrailIssue(
                        id: "guardrail:stale-claude-project:\(PathConstants.stableShortHash(projectPath))",
                        severity: .warning,
                        category: .staleProject,
                        title: "Stale Claude Code project: \(folderName)",
                        detail: "Directory '\(projectPath)' no longer exists on disk but remains in ~/.claude.json.",
                        affectedPath: claudeConfigURL.path,
                        fixKind: .pruneStaleClaudeProject(
                            claudeConfigPath: claudeConfigURL.path,
                            projectPath: projectPath
                        )
                    ))
                }
            }
        }

        // 2. Stale project JSON configs inside ~/.gemini/config/projects/
        let geminiProjectsDir = PathConstants.globalProjectsDirectory
        if let entries = try? fm.contentsOfDirectory(at: geminiProjectsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for fileURL in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where fileURL.pathExtension.lowercased() == "json" {
                guard let data = try? Data(contentsOf: fileURL),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    continue
                }
                let referencedPaths = Self.extractGeminiProjectFolderPaths(from: json)
                guard !referencedPaths.isEmpty else { continue }
                let existingAny = referencedPaths.contains { fm.fileExists(atPath: $0) }
                if !existingAny {
                    let projectName = (json["name"] as? String) ?? fileURL.deletingPathExtension().lastPathComponent
                    issues.append(GuardrailIssue(
                        id: "guardrail:stale-gemini-project:\(fileURL.lastPathComponent)",
                        severity: .warning,
                        category: .staleProject,
                        title: "Stale Antigravity project config: \(projectName)",
                        detail: "Referenced folder(s) (\(referencedPaths.joined(separator: ", "))) no longer exist on disk.",
                        affectedPath: fileURL.path,
                        fixKind: .pruneStaleGeminiProject(projectFilePath: fileURL.path)
                    ))
                }
            }
        }

        return issues
    }

    private func scanAntigravityToolCeilingGuardrails(
        servers: [MCPServerDefinition],
        globalServerIds: Set<String>,
        globalSkillIds: Set<String>,
        projects: [ProjectProfile],
        plugins: [PluginDefinition],
        globalPluginIds: Set<String>,
        contextSnapshot: ContextUsageSnapshot?
    ) -> [GuardrailIssue] {
        var issues: [GuardrailIssue] = []

        func toolCount(for project: ProjectProfile?) -> Int {
            if let snapshot = contextSnapshot {
                return snapshot.summary(
                    for: project,
                    globalServerIds: globalServerIds,
                    globalSkillIds: globalSkillIds,
                    globalPluginIds: globalPluginIds
                ).antigravityToolCount
            }
            // Fast schema directory count fallback when no precomputed snapshot is supplied
            let activeServerIds = globalServerIds.union(project?.enabledMCPServerIds ?? [])
            let activePluginIds = globalPluginIds.union(project?.enabledPluginIds ?? [])
            return countCachedToolsOnDisk(
                activeServerIds: activeServerIds,
                activePluginIds: activePluginIds,
                plugins: plugins
            )
        }

        let globalTools = toolCount(for: nil)
        if globalTools >= WorkspaceContextSummary.defaultAntigravityToolLimit {
            issues.append(GuardrailIssue(
                id: "guardrail:tool-ceiling:global",
                severity: .critical,
                category: .toolCeiling,
                title: "Antigravity 100-tool hard ceiling exceeded (Global Core)",
                detail: "Global Core exposes \(globalTools) MCP tools (limit: \(WorkspaceContextSummary.defaultAntigravityToolLimit)). Antigravity will drop excess tools.",
                affectedPath: PathConstants.globalMCPConfigFile.path,
                fixKind: nil
            ))
        } else if globalTools >= WorkspaceContextSummary.antigravityToolWarningThreshold {
            issues.append(GuardrailIssue(
                id: "guardrail:tool-ceiling:global",
                severity: .warning,
                category: .toolCeiling,
                title: "Approaching Antigravity 100-tool ceiling (Global Core)",
                detail: "Global Core exposes \(globalTools)/\(WorkspaceContextSummary.defaultAntigravityToolLimit) MCP tools.",
                affectedPath: PathConstants.globalMCPConfigFile.path,
                fixKind: nil
            ))
        }

        for project in projects.sorted(by: { $0.id < $1.id }) {
            let projTools = toolCount(for: project)
            // Skip repeating the exact same count if project adds 0 tools on top of an already-reported global issue
            if projTools == globalTools && globalTools >= WorkspaceContextSummary.antigravityToolWarningThreshold {
                continue
            }
            if projTools >= WorkspaceContextSummary.defaultAntigravityToolLimit {
                issues.append(GuardrailIssue(
                    id: "guardrail:tool-ceiling:project:\(project.id)",
                    severity: .critical,
                    category: .toolCeiling,
                    title: "Antigravity 100-tool hard ceiling exceeded in \(project.name)",
                    detail: "Effective Set in '\(project.name)' exposes \(projTools) MCP tools (limit: \(WorkspaceContextSummary.defaultAntigravityToolLimit)).",
                    affectedPath: project.path,
                    fixKind: nil
                ))
            } else if projTools >= WorkspaceContextSummary.antigravityToolWarningThreshold {
                issues.append(GuardrailIssue(
                    id: "guardrail:tool-ceiling:project:\(project.id)",
                    severity: .warning,
                    category: .toolCeiling,
                    title: "Approaching Antigravity 100-tool ceiling in \(project.name)",
                    detail: "Effective Set in '\(project.name)' exposes \(projTools)/\(WorkspaceContextSummary.defaultAntigravityToolLimit) MCP tools.",
                    affectedPath: project.path,
                    fixKind: nil
                ))
            }
        }

        return issues
    }

    private func scanDuplicateMCPGuardrails(
        servers: [MCPServerDefinition],
        globalServerIds: Set<String>,
        projects: [ProjectProfile],
        plugins: [PluginDefinition],
        globalPluginIds: Set<String>
    ) -> [GuardrailIssue] {
        let fm = FileManager.default
        var issues: [GuardrailIssue] = []
        var emittedIds: Set<String> = []

        func emit(_ issue: GuardrailIssue) {
            if emittedIds.insert(issue.id).inserted {
                issues.append(issue)
            }
        }

        let serverMap = Dictionary(uniqueKeysWithValues: servers.map { ($0.id, $0) })
        let globalBundled = PluginScannerService.bundledMCPIndex(for: plugins, enabledPluginIds: globalPluginIds)

        // Load ~/.claude.json global + per-project MCP maps
        let claudeConfigURL = PathConstants.claudeConfigFile.resolvingSymlinksInPath()
        var claudeGlobalServers: [String: String?] = [:] // id -> normalized lowercase URL (if remote)
        var claudeGlobalURLs: [String: String] = [:] // normalized URL -> serverId
        var claudeProjectServersByPath: [String: [String: String?]] = [:]

        if let data = try? Data(contentsOf: claudeConfigURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let globalDict = json["mcpServers"] as? [String: Any] {
                for (id, raw) in globalDict {
                    let normURL = Self.extractNormalizedURL(fromRawMCPConfig: raw)
                    claudeGlobalServers[id] = normURL
                    if let normURL { claudeGlobalURLs[normURL] = id }
                }
            }
            if let projectsDict = json["projects"] as? [String: [String: Any]] {
                for (path, projObj) in projectsDict {
                    if let pServers = projObj["mcpServers"] as? [String: Any] {
                        var map: [String: String?] = [:]
                        for (id, raw) in pServers {
                            map[id] = Self.extractNormalizedURL(fromRawMCPConfig: raw)
                        }
                        claudeProjectServersByPath[path] = map
                    }
                }
            }
        }

        // 1. Global standalone MCPs vs global enabled plugins
        for serverId in globalServerIds.sorted() {
            if let ownerPlugin = globalBundled.conflictingPluginId(for: serverId, server: serverMap[serverId]) {
                emit(GuardrailIssue(
                    id: "guardrail:dup-mcp:global-plugin:\(serverId)",
                    severity: .warning,
                    category: .duplicateMCP,
                    title: "Duplicate global MCP: \(serverId)",
                    detail: "Standalone global MCP '\(serverId)' duplicates MCP bundled in enabled global plugin '\(ownerPlugin)'.",
                    affectedPath: PathConstants.globalMCPConfigFile.path,
                    fixKind: nil
                ))
            }
        }

        // 2. Per-project checks: .mcp.json, ~/.claude.json, and plugins
        for project in projects.sorted(by: { $0.id < $1.id }) {
            let projectBundled = PluginScannerService.bundledMCPIndex(for: plugins, enabledPluginIds: project.enabledPluginIds)

            // 2a. Standalone project MCP vs project/global plugins
            for serverId in project.enabledMCPServerIds.sorted() {
                if let ownerPlugin = projectBundled.conflictingPluginId(for: serverId, server: serverMap[serverId])
                    ?? globalBundled.conflictingPluginId(for: serverId, server: serverMap[serverId]) {
                    emit(GuardrailIssue(
                        id: "guardrail:dup-mcp:proj-plugin:\(project.id):\(serverId)",
                        severity: .warning,
                        category: .duplicateMCP,
                        title: "Duplicate MCP in \(project.name): \(serverId)",
                        detail: "Project MCP '\(serverId)' duplicates MCP bundled in enabled plugin '\(ownerPlugin)'.",
                        affectedPath: project.path,
                        fixKind: nil
                    ))
                }
            }

            // 2b. Repo-root <project>/.mcp.json vs ~/.claude.json and plugins
            let dotMCPURL = URL(fileURLWithPath: project.path).appendingPathComponent(".mcp.json")
            if fm.fileExists(atPath: dotMCPURL.path),
               let data = try? Data(contentsOf: dotMCPURL),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let dotServers = json["mcpServers"] as? [String: Any] {
                let claudeProjMap = claudeProjectServersByPath[project.path] ?? [:]

                for (serverId, rawConfig) in dotServers.sorted(by: { $0.key < $1.key }) {
                    let normURL = Self.extractNormalizedURL(fromRawMCPConfig: rawConfig)
                    var conflictSources: [String] = []

                    if claudeGlobalServers[serverId] != nil
                        || (normURL != nil && claudeGlobalURLs[normURL!] != nil) {
                        conflictSources.append("~/.claude.json (global)")
                    }
                    if claudeProjMap[serverId] != nil
                        || (normURL != nil && claudeProjMap.values.contains(where: { $0 == normURL })) {
                        conflictSources.append("~/.claude.json (project)")
                    }
                    let tempDef = normURL.map { MCPServerDefinition(id: serverId, config: ["serverUrl": .string($0)]) }
                    if let ownerPlugin = projectBundled.conflictingPluginId(for: serverId, server: tempDef)
                        ?? globalBundled.conflictingPluginId(for: serverId, server: tempDef) {
                        conflictSources.append("plugin '\(ownerPlugin)'")
                    }

                    if !conflictSources.isEmpty {
                        emit(GuardrailIssue(
                            id: "guardrail:dup-mcp:dotmcp:\(project.id):\(serverId)",
                            severity: .warning,
                            category: .duplicateMCP,
                            title: "Duplicate MCP in \(project.name)/.mcp.json: \(serverId)",
                            detail: "MCP '\(serverId)' in .mcp.json overlaps with \(conflictSources.joined(separator: ", ")).",
                            affectedPath: dotMCPURL.path,
                            fixKind: nil
                        ))
                    }
                }
            }

            // 2c. ~/.claude.json project scope vs ~/.claude.json global scope
            if let claudeProjMap = claudeProjectServersByPath[project.path] {
                for (serverId, normURL) in claudeProjMap.sorted(by: { $0.key < $1.key }) {
                    if claudeGlobalServers[serverId] != nil
                        || (normURL != nil && claudeGlobalURLs[normURL!] != nil) {
                        emit(GuardrailIssue(
                            id: "guardrail:dup-mcp:claude-scope:\(project.id):\(serverId)",
                            severity: .warning,
                            category: .duplicateMCP,
                            title: "Duplicate MCP in ~/.claude.json (\(project.name)): \(serverId)",
                            detail: "MCP '\(serverId)' is configured in both global and project scopes inside ~/.claude.json.",
                            affectedPath: claudeConfigURL.path,
                            fixKind: nil
                        ))
                    }
                }
            }
        }

        return issues
    }

    // MARK: - Helpers

    private func createGuardrailBackup(of sourceURL: URL, label: String) -> URL? {
        let fm = FileManager.default
        let backupsDir = PathConstants.vaultBackupsDirectory.appendingPathComponent("guardrail-fixes", isDirectory: true)
        do {
            try fm.createDirectory(at: backupsDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            _ = Darwin.chmod(backupsDir.path, 0o700)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
            let safeLabel = label.replacingOccurrences(of: "/", with: "-")
            let dst = backupsDir.appendingPathComponent("\(safeLabel)-\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(6)).bak")
            let rawData = try Data(contentsOf: sourceURL)
            try PathConstants.writeSecureData(rawData, to: dst, permissions: 0o600)
            return dst
        } catch {
            return nil
        }
    }

    private func countCachedToolsOnDisk(
        activeServerIds: Set<String>,
        activePluginIds: Set<String>,
        plugins: [PluginDefinition]
    ) -> Int {
        let fm = FileManager.default
        var schemaRoots: [URL] = [PathConstants.engineMCPDirectory]
        for profHome in PathConstants.antigravityProfileHomes {
            schemaRoots.append(profHome.appendingPathComponent(".gemini/antigravity/mcp", isDirectory: true))
        }

        let bundledIndex = PluginScannerService.bundledMCPIndex(for: plugins, enabledPluginIds: activePluginIds)
        var effectiveIds = Set<String>()
        var candidateDirsById: [String: [String]] = [:]

        for serverId in activeServerIds where !bundledIndex.allServerIds.contains(serverId) {
            effectiveIds.insert(serverId)
            candidateDirsById[serverId] = [serverId, "agy-manager_\(serverId)"]
        }
        for (serverId, pluginId) in bundledIndex.pluginIdByServerId {
            effectiveIds.insert(serverId)
            candidateDirsById[serverId] = ["\(pluginId)_\(serverId)", serverId, "agy-manager_\(serverId)"]
        }

        var totalTools = 0
        for id in effectiveIds {
            let candidates = candidateDirsById[id] ?? [id]
            var bestCount = 0
            for root in schemaRoots {
                for dirName in candidates {
                    let dir = root.appendingPathComponent(dirName, isDirectory: true)
                    guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                        continue
                    }
                    let count = files.filter { $0.pathExtension.lowercased() == "json" }.count
                    if count > bestCount { bestCount = count }
                }
            }
            totalTools += bestCount
        }
        return totalTools
    }

    private static func extractNormalizedURL(fromRawMCPConfig raw: Any) -> String? {
        guard let dict = raw as? [String: Any],
              let rawURL = (dict["serverUrl"] as? String) ?? (dict["url"] as? String) else {
            return nil
        }
        let normalized = SyncEngine.normalizeServerURL(rawURL).lowercased()
        return normalized.isEmpty ? nil : normalized
    }

    private static func extractGeminiProjectFolderPaths(from json: [String: Any]) -> [String] {
        var paths: [String] = []
        if let projectResources = json["projectResources"] as? [String: Any],
           let resources = projectResources["resources"] as? [[String: Any]] {
            for res in resources {
                if let uri = res["folderUri"] as? String,
                   let path = ActiveWorkspaceMonitor.pathFromFileURI(uri) {
                    paths.append(path)
                }
                if let gitFolder = res["gitFolder"] as? [String: Any],
                   let uri = gitFolder["folderUri"] as? String,
                   let path = ActiveWorkspaceMonitor.pathFromFileURI(uri) {
                    paths.append(path)
                }
            }
        }
        for key in ["folderUri", "path", "folderPath", "workspacePath"] {
            if let raw = json[key] as? String,
               let path = ActiveWorkspaceMonitor.pathFromFileURI(raw),
               !paths.contains(path) {
                paths.append(path)
            }
        }
        return paths
    }

    private struct ExtractedHookCommand {
        let event: String
        let command: String
    }

    private static func extractHookCommands(from root: Any) -> [ExtractedHookCommand] {
        var results: [ExtractedHookCommand] = []

        func inspectEntry(_ value: Any, event: String) {
            if let str = value as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    results.append(ExtractedHookCommand(event: event, command: trimmed))
                }
                return
            }
            if let arr = value as? [Any] {
                for item in arr {
                    inspectEntry(item, event: event)
                }
                return
            }
            if let dict = value as? [String: Any] {
                if let cmd = dict["command"] as? String {
                    let trimmed = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        results.append(ExtractedHookCommand(event: event, command: trimmed))
                    }
                }
                if let nested = dict["hooks"] {
                    inspectEntry(nested, event: event)
                }
            }
        }

        if let dict = root as? [String: Any] {
            for (event, val) in dict.sorted(by: { $0.key < $1.key }) {
                inspectEntry(val, event: event)
            }
        } else if let arr = root as? [Any] {
            for item in arr {
                inspectEntry(item, event: "hook")
            }
        }

        return results
    }

    private static let interpreterNames: Set<String> = [
        "sh", "bash", "zsh", "dash", "fish",
        "python", "python3", "node", "ruby", "perl", "bun", "deno", "osascript"
    ]

    private static let shellKeywordsAndBuiltins: Set<String> = [
        "if", "then", "else", "elif", "fi",
        "for", "while", "until", "do", "done",
        "case", "esac", "in", "select", "function",
        "{", "}", "[[", "]]", "[", "test", "!",
        "export", "unset", "local", "readonly", "declare", "typeset",
        "set", "shopt", "setopt", "unsetopt",
        "cd", "pwd", "pushd", "popd", "dirs",
        "echo", "printf", "read", "shift",
        "true", "false", ":", "exit", "return", "break", "continue",
        "eval", "exec", "command", "builtin", "type", "hash",
        "trap", "wait", "kill", "umask", "ulimit",
        "alias", "unalias", "bg", "fg", "jobs", "nohup", "time"
    ]

    private static let sourceBuiltins: Set<String> = ["source", "."]

    internal func validateHookCommand(_ rawCommand: String, projectPaths: [String] = []) -> String? {
        let tokens = Self.shellTokenize(rawCommand)
        guard !tokens.isEmpty else { return nil }
        let fm = FileManager.default
        let homePath = PathConstants.effectiveHomeDirectory.path
        let envProjectDir = ProcessInfo.processInfo.environment["CLAUDE_PROJECT_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        func expandKnownVars(_ token: String) -> String {
            var expanded = token
            if expanded == "~" {
                expanded = homePath
            } else if expanded.hasPrefix("~/") {
                expanded = PathConstants.effectiveHomeDirectory
                    .appendingPathComponent(String(expanded.dropFirst(2))).path
            }
            if expanded == "$HOME" || expanded == "${HOME}" {
                expanded = homePath
            } else {
                expanded = expanded.replacingOccurrences(of: "${HOME}/", with: homePath + "/")
                expanded = expanded.replacingOccurrences(of: "$HOME/", with: homePath + "/")
            }
            return expanded
        }

        func containsDynamicShellExpansion(_ token: String) -> Bool {
            token.contains("$(") || token.contains("`") || token.contains("$")
        }

        func resolveProjectRelative(_ token: String) -> (isProjectScoped: Bool, candidates: [String], displayTarget: String) {
            let expanded = expandKnownVars(token)
            let projectDirTokens = ["${CLAUDE_PROJECT_DIR}", "$CLAUDE_PROJECT_DIR"]
            for marker in projectDirTokens where expanded.contains(marker) {
                var baseDirs = projectPaths
                if let envProjectDir, !envProjectDir.isEmpty, !baseDirs.contains(envProjectDir) {
                    baseDirs.insert(envProjectDir, at: 0)
                }
                let candidates = baseDirs.map { baseDir in
                    let cleanBase = baseDir.hasSuffix("/") ? String(baseDir.dropLast()) : baseDir
                    return expanded.replacingOccurrences(of: marker, with: cleanBase)
                }
                return (true, candidates, expanded)
            }
            if expanded.hasPrefix("./") || expanded.hasPrefix("../") {
                var baseDirs = projectPaths
                if let envProjectDir, !envProjectDir.isEmpty, !baseDirs.contains(envProjectDir) {
                    baseDirs.insert(envProjectDir, at: 0)
                }
                let candidates = baseDirs.map { baseDir in
                    URL(fileURLWithPath: baseDir, isDirectory: true)
                        .appendingPathComponent(expanded)
                        .standardizedFileURL.path
                }
                return (true, candidates, expanded)
            }
            return (false, [expanded], expanded)
        }

        func checkPathToken(_ rawToken: String) -> String? {
            let resolved = resolveProjectRelative(rawToken)
            if resolved.isProjectScoped {
                // Global hooks using $CLAUDE_PROJECT_DIR or ./ cannot be verified without project paths
                // (never stat against agymg's own process CWD).
                guard !resolved.candidates.isEmpty else { return nil }
                if resolved.candidates.contains(where: { fm.fileExists(atPath: $0) }) {
                    return nil
                }
                return resolved.candidates.count == 1 ? resolved.candidates[0] : resolved.displayTarget
            }
            let expanded = resolved.candidates[0]
            if containsDynamicShellExpansion(expanded) {
                return nil
            }
            if !fm.fileExists(atPath: expanded) {
                return expanded
            }
            return nil
        }

        // Skip leading env assignments (KEY=VALUE) and `env` / `/usr/bin/env`
        var idx = 0
        while idx < tokens.count {
            let tok = tokens[idx]
            if tok.contains("=") && !tok.hasPrefix("/") && !tok.hasPrefix(".") && !tok.hasPrefix("~") && !tok.hasPrefix("$") {
                idx += 1
                continue
            }
            if tok == "env" || tok == "/usr/bin/env" {
                idx += 1
                while idx < tokens.count && tokens[idx].hasPrefix("-") {
                    idx += 1
                }
                continue
            }
            break
        }
        guard idx < tokens.count else { return nil }

        let rawPrimary = tokens[idx]
        if Self.sourceBuiltins.contains(rawPrimary) {
            if idx + 1 < tokens.count {
                let target = tokens[idx + 1]
                let expandedTarget = expandKnownVars(target)
                if expandedTarget.contains("/") || expandedTarget.contains("$CLAUDE_PROJECT_DIR") || expandedTarget.contains("${CLAUDE_PROJECT_DIR}") {
                    return checkPathToken(target)
                }
            }
            return nil
        }
        if Self.shellKeywordsAndBuiltins.contains(rawPrimary) {
            return nil
        }

        let primaryResolved = resolveProjectRelative(rawPrimary)
        let primary = primaryResolved.candidates.first ?? expandKnownVars(rawPrimary)
        let primaryBase = URL(fileURLWithPath: primary).lastPathComponent.lowercased()

        // Check primary executable
        if primaryResolved.isProjectScoped {
            if let missing = checkPathToken(rawPrimary) {
                return missing
            }
        } else if containsDynamicShellExpansion(primary) {
            return nil
        } else if primary.contains("/") {
            if !fm.fileExists(atPath: primary) {
                return primary
            }
        } else if resolveExecutablePath(for: primary) == nil {
            return primary
        }

        // If invoking an interpreter with a script path argument (e.g., `python3 /path/to/hook.py` or `bash ~/script.sh`)
        if Self.interpreterNames.contains(primaryBase) {
            var argIdx = idx + 1
            while argIdx < tokens.count {
                let arg = tokens[argIdx]
                if arg == "-c" || arg == "-e" || arg == "-m" {
                    // Inline script code or module name, not a script file path
                    return nil
                }
                if arg.hasPrefix("-") {
                    argIdx += 1
                    continue
                }
                let expandedArg = expandKnownVars(arg)
                let argResolved = resolveProjectRelative(arg)
                if argResolved.isProjectScoped
                    || expandedArg.hasPrefix("/")
                    || expandedArg.hasPrefix("./")
                    || expandedArg.hasPrefix("../") {
                    if let missing = checkPathToken(arg) {
                        return missing
                    }
                }
                break
            }
        }

        return nil
    }

    private static func shellTokenize(_ command: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false

        for ch in command {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && quote != "'" {
                escaped = true
                continue
            }
            if let q = quote {
                if ch == q {
                    quote = nil
                } else {
                    current.append(ch)
                }
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                continue
            }
            if ch == " " || ch == "\t" {
                if !current.isEmpty {
                    tokens.append(current)
                    current.removeAll(keepingCapacity: true)
                }
                continue
            }
            current.append(ch)
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    private func resolveExecutablePath(for command: String) -> String? {
        let fm = FileManager.default
        let expanded: String
        if command.hasPrefix("~/") {
            expanded = PathConstants.effectiveHomeDirectory.appendingPathComponent(String(command.dropFirst(2))).path
        } else {
            expanded = (command as NSString).expandingTildeInPath
        }
        if expanded.contains("/") {
            return fm.isExecutableFile(atPath: expanded) ? expanded : nil
        }

        let home = PathConstants.homeDirectory.path
        var searchDirs: [String] = []
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            searchDirs.append(contentsOf: envPath.split(separator: ":").map(String.init))
        }
        searchDirs.append(contentsOf: [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.cargo/bin",
            "/usr/bin",
            "/bin"
        ])

        var seen: Set<String> = []
        for dir in searchDirs where !dir.isEmpty && seen.insert(dir).inserted {
            let candidate = (dir as NSString).appendingPathComponent(command)
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    private func loadOAuthTokenMetadata() -> [String: OAuthTokenMeta] {
        var files: [URL] = [PathConstants.engineMCPOAuthTokensFile.resolvingSymlinksInPath()]
        for profHome in PathConstants.antigravityProfileHomes {
            files.append(profHome.appendingPathComponent(".gemini/antigravity/mcp_oauth_tokens.json").resolvingSymlinksInPath())
        }

        var result: [String: OAuthTokenMeta] = [:]
        for fileURL in files {
            guard let data = try? Data(contentsOf: fileURL),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else {
                continue
            }
            for (rawURL, entry) in dict {
                let normalized = SyncEngine.normalizeServerURL(rawURL)
                guard !normalized.isEmpty,
                      let tokenObj = entry["token"] as? [String: Any] else { continue }
                let hasAccess = !((tokenObj["access_token"] as? String) ?? "").isEmpty
                let hasRefresh = !((tokenObj["refresh_token"] as? String) ?? "").isEmpty
                let expiryDate = (tokenObj["expiry"] as? String).flatMap { Self.parseISO8601($0) }

                if let existing = result[normalized] {
                    let betterExpiry: Date?
                    let betterSource: String
                    switch (existing.expiry, expiryDate) {
                    case (.some(let a), .some(let b)):
                        if b > a {
                            betterExpiry = b
                            betterSource = fileURL.path
                        } else {
                            betterExpiry = a
                            betterSource = existing.sourceFilePath
                        }
                    case (.none, .some(let b)):
                        betterExpiry = b
                        betterSource = fileURL.path
                    default:
                        betterExpiry = existing.expiry
                        betterSource = existing.sourceFilePath
                    }
                    result[normalized] = OAuthTokenMeta(
                        hasAccessToken: existing.hasAccessToken || hasAccess,
                        hasRefreshToken: existing.hasRefreshToken || hasRefresh,
                        expiry: betterExpiry,
                        sourceFilePath: betterSource
                    )
                } else {
                    result[normalized] = OAuthTokenMeta(
                        hasAccessToken: hasAccess,
                        hasRefreshToken: hasRefresh,
                        expiry: expiryDate,
                        sourceFilePath: fileURL.path
                    )
                }
            }
        }
        return result
    }

    private func loadNeedsAuthServerIds() -> Set<String> {
        var ids: Set<String> = []
        for cacheFile in PathConstants.allClaudeNeedsAuthCacheFiles {
            guard FileManager.default.fileExists(atPath: cacheFile.path),
                  let data = try? Data(contentsOf: cacheFile),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            ids.formUnion(dict.keys)
        }
        return ids
    }

    private static func isPlaceholderValue(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        let upper = trimmed.uppercased()
        if upper.hasPrefix("YOUR_") || upper.contains("REPLACE_ME") || upper.contains("CHANGEME") {
            return true
        }
        if trimmed.hasPrefix("<") && trimmed.hasSuffix(">") && trimmed.count > 2 {
            return true
        }
        return false
    }

    private static func parseISO8601(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = frac.date(from: trimmed) { return d }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: trimmed)
    }
}
