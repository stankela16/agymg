import Foundation

public struct ProjectAuditService: Sendable {
    private var fileManager: FileManager { .default }

    public init() {}

    public init(fileManager: FileManager) {
        self.init()
    }

    public func audit(
        project: ProjectProfile,
        servers: [MCPServerDefinition] = [],
        plugins: [PluginDefinition] = []
    ) -> ProjectSafetyAudit {
        let pathItem = auditPath(project: project)
        guard pathItem.status != .failed else {
            return ProjectSafetyAudit(
                pathCheck: pathItem,
                gitignoreCheck: ProjectSafetyAudit.AuditItem(
                    id: "gitignore",
                    title: ".gitignore Protection",
                    detail: "Project directory unavailable",
                    status: .failed
                ),
                manifestCheck: ProjectSafetyAudit.AuditItem(
                    id: "manifest",
                    title: "Runtime Manifest",
                    detail: "Project directory unavailable",
                    status: .failed
                ),
                symlinkCheck: ProjectSafetyAudit.AuditItem(
                    id: "symlinks",
                    title: "Asset Symlinks",
                    detail: "Project directory unavailable",
                    status: .failed
                )
            )
        }

        let gitignoreItem = auditGitignore(project: project)
        let manifestItem = auditManifest(project: project, servers: servers, plugins: plugins)
        let symlinkItem = auditSymlinks(project: project)

        return ProjectSafetyAudit(
            pathCheck: pathItem,
            gitignoreCheck: gitignoreItem,
            manifestCheck: manifestItem,
            symlinkCheck: symlinkItem
        )
    }

    public func auditPath(project: ProjectProfile) -> ProjectSafetyAudit.AuditItem {
        var isDir: ObjCBool = false
        let exists = fileManager.fileExists(atPath: project.path, isDirectory: &isDir)
        guard exists else {
            return ProjectSafetyAudit.AuditItem(
                id: "path",
                title: "Project Directory",
                detail: "Path does not exist on disk: \(project.path)",
                status: .failed
            )
        }
        guard isDir.boolValue else {
            return ProjectSafetyAudit.AuditItem(
                id: "path",
                title: "Project Directory",
                detail: "Path is not a directory",
                status: .failed
            )
        }
        return ProjectSafetyAudit.AuditItem(
            id: "path",
            title: "Project Directory",
            detail: "Path verified on disk",
            status: .passed
        )
    }

    public func auditGitignore(project: ProjectProfile) -> ProjectSafetyAudit.AuditItem {
        let projectURL = URL(fileURLWithPath: project.path)
        let gitignoreURL = projectURL.appendingPathComponent(".gitignore")
        let gitDirURL = projectURL.appendingPathComponent(".git")
        let hasGit = fileManager.fileExists(atPath: gitDirURL.path)

        guard fileManager.fileExists(atPath: gitignoreURL.path) else {
            if hasGit {
                return ProjectSafetyAudit.AuditItem(
                    id: "gitignore",
                    title: ".gitignore Protection",
                    detail: "Git repository has no .gitignore (secrets are not protected)",
                    status: .warning
                )
            } else {
                return ProjectSafetyAudit.AuditItem(
                    id: "gitignore",
                    title: ".gitignore Protection",
                    detail: "No .gitignore file found (recommended before committing)",
                    status: .warning
                )
            }
        }

        guard let content = try? String(contentsOf: gitignoreURL, encoding: .utf8) else {
            return ProjectSafetyAudit.AuditItem(
                id: "gitignore",
                title: ".gitignore Protection",
                detail: "Failed to read .gitignore file",
                status: .warning
            )
        }

        let lines = content.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        let isProtected = lines.contains { rawLine in
            let line = rawLine.hasPrefix("/") ? String(rawLine.dropFirst()) : rawLine
            return line == ".agents" || line == ".agents/" || line == ".agents/*"
                || line == ".agents/plugins" || line == ".agents/plugins/" || line == ".agents/plugins/*"
                || line == ".agents/plugins/agy-manager" || line == ".agents/plugins/agy-manager/" || line == ".agents/plugins/agy-manager/*"
        }

        if isProtected {
            return ProjectSafetyAudit.AuditItem(
                id: "gitignore",
                title: ".gitignore Protection",
                detail: ".gitignore protects .agents/plugins/agy-manager and MCP tokens",
                status: .passed
            )
        } else {
            return ProjectSafetyAudit.AuditItem(
                id: "gitignore",
                title: ".gitignore Protection",
                detail: "Missing rule for .agents/plugins/agy-manager (secret leak risk)",
                status: .warning
            )
        }
    }

    public func expectedStandaloneMCPServerIds(
        for project: ProjectProfile,
        servers: [MCPServerDefinition] = [],
        plugins: [PluginDefinition] = []
    ) -> Set<String> {
        let projectURL = URL(fileURLWithPath: project.path)
        let bundledIndex = resolveProjectBundledMCPIndex(
            project: project,
            projectURL: projectURL,
            plugins: plugins
        )
        let serverMap = Dictionary(uniqueKeysWithValues: servers.map { ($0.id, $0) })
        return project.enabledMCPServerIds.filter { serverId in
            guard PathConstants.isSafeResourceId(serverId) else { return false }
            return bundledIndex.conflictingPluginId(for: serverId, server: serverMap[serverId]) == nil
        }
    }

    public func auditManifest(
        project: ProjectProfile,
        servers: [MCPServerDefinition] = [],
        plugins: [PluginDefinition] = []
    ) -> ProjectSafetyAudit.AuditItem {
        let projectURL = URL(fileURLWithPath: project.path)
        let pluginDir = projectURL.appendingPathComponent(".agents/plugins/agy-manager", isDirectory: true)
        let manifestURL = pluginDir.appendingPathComponent("mcp_config.json")

        let expectedServerIds = expectedStandaloneMCPServerIds(
            for: project,
            servers: servers,
            plugins: plugins
        )

        if expectedServerIds.isEmpty {
            if fileManager.fileExists(atPath: manifestURL.path) {
                if let data = try? Data(contentsOf: manifestURL),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let diskServers = json["mcpServers"] as? [String: Any],
                   !diskServers.isEmpty {
                    return ProjectSafetyAudit.AuditItem(
                        id: "manifest",
                        title: "Runtime Manifest",
                        detail: "Stale manifest contains \(diskServers.count) servers while profile is empty",
                        status: .warning
                    )
                }
            }
            return ProjectSafetyAudit.AuditItem(
                id: "manifest",
                title: "Runtime Manifest",
                detail: "Synchronized (0 project servers)",
                status: .passed
            )
        }

        guard fileManager.fileExists(atPath: manifestURL.path) else {
            return ProjectSafetyAudit.AuditItem(
                id: "manifest",
                title: "Runtime Manifest",
                detail: "mcp_config.json does not exist on disk (sync required)",
                status: .warning
            )
        }

        guard let data = try? Data(contentsOf: manifestURL) else {
            return ProjectSafetyAudit.AuditItem(
                id: "manifest",
                title: "Runtime Manifest",
                detail: "Failed to read mcp_config.json",
                status: .failed
            )
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let diskServers = json["mcpServers"] as? [String: Any] else {
            return ProjectSafetyAudit.AuditItem(
                id: "manifest",
                title: "Runtime Manifest",
                detail: "mcp_config.json contains invalid JSON",
                status: .failed
            )
        }

        let diskServerKeys = Set(diskServers.keys)
        if diskServerKeys == expectedServerIds {
            return ProjectSafetyAudit.AuditItem(
                id: "manifest",
                title: "Runtime Manifest",
                detail: "Synchronized (\(diskServerKeys.count) servers valid)",
                status: .passed
            )
        } else {
            let missing = expectedServerIds.subtracting(diskServerKeys).sorted()
            let extra = diskServerKeys.subtracting(expectedServerIds).sorted()
            var diff: [String] = []
            if !missing.isEmpty { diff.append("missing: \(missing.joined(separator: ", "))") }
            if !extra.isEmpty { diff.append("extra: \(extra.joined(separator: ", "))") }
            return ProjectSafetyAudit.AuditItem(
                id: "manifest",
                title: "Runtime Manifest",
                detail: "Out of sync (\(diff.joined(separator: "; ")))",
                status: .warning
            )
        }
    }

    public func auditSymlinks(project: ProjectProfile) -> ProjectSafetyAudit.AuditItem {
        let projectURL = URL(fileURLWithPath: project.path)

        var brokenLinks: [String] = []
        for relDir in [".agents/skills", ".agents/plugins", ".claude/skills"] {
            let dir = projectURL.appendingPathComponent(relDir, isDirectory: true)
            if fileManager.fileExists(atPath: dir.path),
               let files = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    if (try? fileManager.destinationOfSymbolicLink(atPath: file.path)) != nil,
                       !fileManager.fileExists(atPath: file.path) {
                        brokenLinks.append("\(relDir)/\(file.lastPathComponent)")
                    }
                }
            }
        }

        var staleManifestWarnings: [String] = []
        for relManifest in [".agents/skills.json", ".agents/plugins.json"] {
            let manifestURL = projectURL.appendingPathComponent(relManifest)
            if fileManager.fileExists(atPath: manifestURL.path) {
                guard let data = try? Data(contentsOf: manifestURL),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    return ProjectSafetyAudit.AuditItem(
                        id: "symlinks",
                        title: "Asset Symlinks",
                        detail: "\(relManifest) contains invalid JSON",
                        status: .failed
                    )
                }
                if let entries = json["entries"] as? [[String: Any]] {
                    let hasVaultEscape = entries.contains { entry in
                        guard let rawPath = entry["path"] as? String else { return false }
                        let resolved = SyncEngine.canonicalPathString(rawPath, relativeTo: projectURL)
                        return SyncEngine.isPathInsideVault(resolved)
                            || (rawPath.hasPrefix("/") && SyncEngine.isPathInsideVault(rawPath))
                    }
                    if hasVaultEscape {
                        staleManifestWarnings.append(relManifest)
                    }
                }
            }
        }

        if !brokenLinks.isEmpty {
            return ProjectSafetyAudit.AuditItem(
                id: "symlinks",
                title: "Asset Symlinks",
                detail: "Broken symlinks found: \(brokenLinks.joined(separator: ", "))",
                status: .warning
            )
        }

        if !staleManifestWarnings.isEmpty {
            return ProjectSafetyAudit.AuditItem(
                id: "symlinks",
                title: "Asset Symlinks",
                detail: "Out-of-workspace Vault paths in \(staleManifestWarnings.joined(separator: ", ")) (sync required)",
                status: .warning
            )
        }

        return ProjectSafetyAudit.AuditItem(
            id: "symlinks",
            title: "Asset Symlinks",
            detail: "All workspace assets and manifests valid",
            status: .passed
        )
    }

    // MARK: - Helpers

    private func resolveProjectBundledMCPIndex(
        project: ProjectProfile,
        projectURL: URL,
        plugins: [PluginDefinition]
    ) -> PluginBundledMCPIndex {
        guard !project.enabledPluginIds.isEmpty else {
            return .empty
        }

        var byServerId: [String: String] = [:]
        var byURL: [String: String] = [:]

        if !plugins.isEmpty {
            let base = PluginScannerService.bundledMCPIndex(
                for: plugins,
                enabledPluginIds: project.enabledPluginIds
            )
            byServerId = base.pluginIdByServerId
            byURL = base.pluginIdByNormalizedURL
        }

        // Fallback/supplement directly from disk so 1-argument `audit(project:)` callers also exclude
        // MCPs bundled inside enabled plugins in the Vault or `<project>/.agents/plugins/`.
        let vaultPluginsDir = PathConstants.vaultPluginsDirectory
        let projectPluginsDir = projectURL.appendingPathComponent(".agents/plugins", isDirectory: true)
        let globalPluginsDir = PathConstants.globalPluginsDirectory

        for pluginId in project.enabledPluginIds.sorted()
        where PathConstants.isSafeResourceId(pluginId) && pluginId != "agy-manager" {
            let candidateDirs = [
                vaultPluginsDir.appendingPathComponent(pluginId, isDirectory: true),
                projectPluginsDir.appendingPathComponent(pluginId, isDirectory: true),
                globalPluginsDir.appendingPathComponent(pluginId, isDirectory: true)
            ]
            for dir in candidateDirs {
                let mcpFile = dir.appendingPathComponent("mcp_config.json")
                guard let data = try? Data(contentsOf: mcpFile),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let servers = json["mcpServers"] as? [String: Any] else {
                    continue
                }
                for (serverId, rawValue) in servers.sorted(by: { $0.key < $1.key }) {
                    guard PathConstants.isSafeResourceId(serverId) else { continue }
                    if byServerId[serverId] == nil {
                        byServerId[serverId] = pluginId
                    }
                    if let rawDict = rawValue as? [String: Any],
                       let rawURL = (rawDict["serverUrl"] as? String) ?? (rawDict["url"] as? String) {
                        let normalized = SyncEngine.normalizeServerURL(rawURL).lowercased()
                        if !normalized.isEmpty && byURL[normalized] == nil {
                            byURL[normalized] = pluginId
                        }
                    }
                }
                break
            }
        }

        return PluginBundledMCPIndex(
            pluginIdByServerId: byServerId,
            pluginIdByNormalizedURL: byURL
        )
    }
}
