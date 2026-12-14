import Foundation

public struct UninstallRestoreSummary: Codable, Sendable {
    public var restoredGlobalSkills: [String]
    public var restoredGlobalPlugins: [String]
    public var removedProjectWrappers: [String]
    public var removedProjectSymlinks: [String]
    public var removedHelperScript: Bool
    public var cleanedClaudeConfigs: [String]
    public var cleanedClaudeHooks: Bool
    public var purgedVault: Bool
    public var vaultPath: String

    public init(
        restoredGlobalSkills: [String] = [],
        restoredGlobalPlugins: [String] = [],
        removedProjectWrappers: [String] = [],
        removedProjectSymlinks: [String] = [],
        removedHelperScript: Bool = false,
        cleanedClaudeConfigs: [String] = [],
        cleanedClaudeHooks: Bool = false,
        purgedVault: Bool = false,
        vaultPath: String
    ) {
        self.restoredGlobalSkills = restoredGlobalSkills
        self.restoredGlobalPlugins = restoredGlobalPlugins
        self.removedProjectWrappers = removedProjectWrappers
        self.removedProjectSymlinks = removedProjectSymlinks
        self.removedHelperScript = removedHelperScript
        self.cleanedClaudeConfigs = cleanedClaudeConfigs
        self.cleanedClaudeHooks = cleanedClaudeHooks
        self.purgedVault = purgedVault
        self.vaultPath = vaultPath
    }
}

extension SyncEngine {
    // MARK: - Permanent Deletion / Purge
    public func purgeServerCompletely(id: String, allProjects: [ProjectProfile]) throws {
        guard PathConstants.isSafeResourceId(id) else { return }

        let globalFile = PathConstants.globalMCPConfigFile
        let canonicalGlobalFile = globalFile.resolvingSymlinksInPath()
        if FileManager.default.fileExists(atPath: canonicalGlobalFile.path) {
            try FileLock.withFileLock(at: canonicalGlobalFile) {
                if let data = try? Data(contentsOf: canonicalGlobalFile),
                   var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   var servers = json["mcpServers"] as? [String: Any] {
                    servers.removeValue(forKey: id)
                    json["mcpServers"] = servers
                    let updatedData = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                    try PathConstants.writeSecureData(updatedData, to: canonicalGlobalFile, permissions: 0o600)
                }
            }
        }

        let fm = FileManager.default
        for project in allProjects {
            let mcpFile = URL(fileURLWithPath: project.path).appendingPathComponent(".agents/plugins/agy-manager/mcp_config.json")
            if fm.fileExists(atPath: mcpFile.path) {
                try FileLock.withFileLock(at: mcpFile) {
                    if let data = try? Data(contentsOf: mcpFile),
                       var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       var servers = json["mcpServers"] as? [String: Any] {
                        servers.removeValue(forKey: id)
                        if servers.isEmpty {
                            let pluginDir = URL(fileURLWithPath: project.path).appendingPathComponent(".agents/plugins/agy-manager")
                            try? fm.removeItem(at: pluginDir)
                        } else {
                            json["mcpServers"] = servers
                            let updatedData = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                            try PathConstants.writeSecureData(updatedData, to: mcpFile, permissions: 0o600)
                        }
                    }
                }
            }
        }

        // Purge from Claude ~/.claude.json across primary home and all AntigravityProfiles (never deleting ~/.local/share directories)
        for configFile in PathConstants.allClaudeConfigFiles {
            let claudeConfigURL = configFile.resolvingSymlinksInPath()
            guard fm.fileExists(atPath: claudeConfigURL.path) else { continue }
            try FileLock.withFileLock(at: claudeConfigURL) {
                if let data = try? Data(contentsOf: claudeConfigURL),
                   var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    var changed = false
                    if var globalServers = json["mcpServers"] as? [String: Any],
                       globalServers.removeValue(forKey: id) != nil {
                        json["mcpServers"] = globalServers
                        changed = true
                    }
                    if var projectsDict = json["projects"] as? [String: Any] {
                        for project in allProjects {
                            if var projEntry = projectsDict[project.path] as? [String: Any],
                               var projServers = projEntry["mcpServers"] as? [String: Any],
                               projServers.removeValue(forKey: id) != nil {
                                projEntry["mcpServers"] = projServers
                                projectsDict[project.path] = projEntry
                                changed = true
                            }
                        }
                        if changed {
                            json["projects"] = projectsDict
                        }
                    }
                    if changed {
                        let updatedData = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                        try PathConstants.writeSecureData(updatedData, to: claudeConfigURL, permissions: 0o600, preserveExistingPermissions: true)
                    }
                }
            }
        }

        // Purge from OpenCode if installed
        try? removeFromOpenCodeConfig(serverIds: [id])
    }

    public func purgeSkillCompletely(id: String, allProjects: [ProjectProfile]) {
        guard PathConstants.isSafeResourceId(id) else { return }
        let fm = FileManager.default

        func shouldPurgeSymlink(at url: URL) -> Bool {
            guard isSymlink(at: url) else { return false }
            // Remove Vault-pointing symlinks and dead/orphaned symlinks matching this purged ID,
            // while preserving live user/repo-owned non-Vault symlinks.
            return Self.isSymlinkPointingToVault(url) || !fm.fileExists(atPath: url.path)
        }

        let globalSkillURL = PathConstants.globalSkillsDirectory.appendingPathComponent(id)
        if shouldPurgeSymlink(at: globalSkillURL) {
            try? fm.removeItem(at: globalSkillURL)
        }

        let claudeGlobalSkillURL = PathConstants.claudeGlobalSkillsDirectory.appendingPathComponent(id)
        if shouldPurgeSymlink(at: claudeGlobalSkillURL) {
            try? fm.removeItem(at: claudeGlobalSkillURL)
        }

        let agentsGlobalSkillURL = PathConstants.agentsGlobalSkillsDirectory.appendingPathComponent(id)
        if shouldPurgeSymlink(at: agentsGlobalSkillURL) {
            try? fm.removeItem(at: agentsGlobalSkillURL)
        }

        for project in allProjects {
            let projectURL = URL(fileURLWithPath: project.path)
            let projectSkillURL = projectURL.appendingPathComponent(".agents/skills/\(id)")
            var removedExcludes: Set<String> = []
            if shouldPurgeSymlink(at: projectSkillURL) || Self.isManagedCopy(at: projectSkillURL) {
                try? fm.removeItem(at: projectSkillURL)
                removedExcludes.insert(".agents/skills/\(id)")
            }
            removeResourceFromManifest(
                id: id,
                manifestURL: projectURL.appendingPathComponent(".agents/skills.json"),
                relativeManifestPath: ".agents/skills.json",
                projectURL: projectURL
            )
            let claudeProjectSkillURL = projectURL.appendingPathComponent(".claude/skills/\(id)")
            if shouldPurgeSymlink(at: claudeProjectSkillURL) {
                try? fm.removeItem(at: claudeProjectSkillURL)
                removedExcludes.insert(".claude/skills/\(id)")
            }
            removeGitExcludeEntries(at: projectURL, entries: removedExcludes)
        }
    }

    public func purgePluginCompletely(id: String, allProjects: [ProjectProfile]) {
        guard PathConstants.isSafeResourceId(id), id != "agy-manager" else { return }
        let fm = FileManager.default

        // Collect bundled MCP server IDs BEFORE deleting any plugin files so we can purge them from ~/.claude.json & opencode.json.
        let vaultPluginURL = PathConstants.vaultPluginsDirectory.appendingPathComponent(id, isDirectory: true)
        let globalPluginURL = PathConstants.globalPluginsDirectory.appendingPathComponent(id)
        var bundledMCPServerIds = PluginScannerService.bundledMCPServerIds(inPluginDirectory: vaultPluginURL)
        bundledMCPServerIds.formUnion(PluginScannerService.bundledMCPServerIds(inPluginDirectory: globalPluginURL))
        for project in allProjects {
            let projPluginDir = URL(fileURLWithPath: project.path).appendingPathComponent(".agents/plugins/\(id)", isDirectory: true)
            bundledMCPServerIds.formUnion(PluginScannerService.bundledMCPServerIds(inPluginDirectory: projPluginDir))
        }

        let marketplacePluginIds = PluginScannerService.marketplaceInstalledPluginIds()
        if isSymlink(at: globalPluginURL) {
            if Self.isSymlinkPointingToVault(globalPluginURL) || !fm.fileExists(atPath: globalPluginURL.path) {
                try? fm.removeItem(at: globalPluginURL)
            }
        } else if !marketplacePluginIds.contains(id) && fm.fileExists(atPath: globalPluginURL.path) {
            // Remove physical custom (non-Marketplace) global plugin directory so autoIngestPlugins cannot resurrect it.
            try? fm.removeItem(at: globalPluginURL)
        }

        // Disable in Antigravity config.json if registered as a Marketplace plugin
        for configFile in PathConstants.allAntigravityConfigFiles {
            let canonicalURL = configFile.resolvingSymlinksInPath()
            guard fm.fileExists(atPath: canonicalURL.path) else { continue }
            try? FileLock.withFileLock(at: canonicalURL) {
                guard let data = try? Data(contentsOf: canonicalURL),
                      var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      var pluginsDict = root["plugins"] as? [String: Any],
                      var metadata = pluginsDict[id] as? [String: Any] else {
                    return
                }
                if metadata["enabled"] as? Bool != false {
                    metadata["enabled"] = false
                    pluginsDict[id] = metadata
                    root["plugins"] = pluginsDict
                    let updated = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                    try PathConstants.writeSecureData(updated, to: canonicalURL, permissions: 0o600, preserveExistingPermissions: true)
                }
            }
        }

        let vaultPluginStdPrefix = vaultPluginURL.standardizedFileURL.path + "/"
        let vaultPluginResolvedPrefix = Self.resolveEvenIfMissing(vaultPluginURL) + "/"
        func isInsidePurgedVaultPlugin(_ absDest: String) -> Bool {
            if absDest.hasPrefix(vaultPluginStdPrefix) || absDest.hasPrefix(vaultPluginResolvedPrefix) {
                return true
            }
            let resolvedDest = Self.resolveEvenIfMissing(URL(fileURLWithPath: absDest))
            return resolvedDest.hasPrefix(vaultPluginResolvedPrefix)
        }

        if let items = try? fm.contentsOfDirectory(at: PathConstants.claudeGlobalSkillsDirectory, includingPropertiesForKeys: nil) {
            for item in items where isSymlink(at: item) {
                if let dest = try? fm.destinationOfSymbolicLink(atPath: item.path) {
                    let absDest = URL(fileURLWithPath: dest, relativeTo: item.deletingLastPathComponent()).standardizedFileURL.path
                    if isInsidePurgedVaultPlugin(absDest) {
                        try? fm.removeItem(at: item)
                    }
                }
            }
        }

        for project in allProjects {
            let projectURL = URL(fileURLWithPath: project.path)
            let projectPluginURL = projectURL.appendingPathComponent(".agents/plugins/\(id)")
            var removedExcludes: Set<String> = []
            if (isSymlink(at: projectPluginURL) && (Self.isSymlinkPointingToVault(projectPluginURL) || !fm.fileExists(atPath: projectPluginURL.path)))
                || Self.isManagedCopy(at: projectPluginURL) {
                try? fm.removeItem(at: projectPluginURL)
                removedExcludes.insert(".agents/plugins/\(id)")
            }
            removeResourceFromManifest(
                id: id,
                manifestURL: projectURL.appendingPathComponent(".agents/plugins.json"),
                relativeManifestPath: ".agents/plugins.json",
                projectURL: projectURL
            )

            let claudeProjSkills = projectURL.appendingPathComponent(".claude/skills", isDirectory: true)
            if let items = try? fm.contentsOfDirectory(at: claudeProjSkills, includingPropertiesForKeys: nil) {
                for item in items where isSymlink(at: item) {
                    if let dest = try? fm.destinationOfSymbolicLink(atPath: item.path) {
                        let absDest = URL(fileURLWithPath: dest, relativeTo: item.deletingLastPathComponent()).standardizedFileURL.path
                        if isInsidePurgedVaultPlugin(absDest) {
                            try? fm.removeItem(at: item)
                            removedExcludes.insert(".claude/skills/\(item.lastPathComponent)")
                        }
                    }
                }
            }
            removeGitExcludeEntries(at: projectURL, entries: removedExcludes)
        }

        // Purge plugin-bundled MCP servers from ~/.claude.json (both global and project scopes) and OpenCode.
        if !bundledMCPServerIds.isEmpty {
            let standaloneGlobalActive = enabledStandaloneGlobalMCPServerIds()
            let globalIdsToRemove = bundledMCPServerIds.subtracting(standaloneGlobalActive)

            var standaloneProjectActiveByPath: [String: Set<String>] = [:]
            for project in allProjects {
                let agyMCPFile = URL(fileURLWithPath: project.path)
                    .appendingPathComponent(".agents/plugins/agy-manager/mcp_config.json")
                if let data = try? Data(contentsOf: agyMCPFile),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let servers = json["mcpServers"] as? [String: Any] {
                    standaloneProjectActiveByPath[project.path] = Set(servers.keys)
                }
            }

            for configFile in PathConstants.allClaudeConfigFiles {
                let claudeConfigURL = configFile.resolvingSymlinksInPath()
                guard fm.fileExists(atPath: claudeConfigURL.path) else { continue }
                do {
                    try FileLock.withFileLock(at: claudeConfigURL) {
                        guard let data = try? Data(contentsOf: claudeConfigURL),
                              var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                            return
                        }
                        var changed = false
                        if var globalServers = root["mcpServers"] as? [String: Any] {
                            for serverId in globalIdsToRemove where globalServers.removeValue(forKey: serverId) != nil {
                                changed = true
                            }
                            if changed {
                                root["mcpServers"] = globalServers
                            }
                        }
                        if var projectsDict = root["projects"] as? [String: Any] {
                            var projectsChanged = false
                            for project in allProjects {
                                guard var projEntry = projectsDict[project.path] as? [String: Any],
                                      var projServers = projEntry["mcpServers"] as? [String: Any] else {
                                    continue
                                }
                                let keepStandalone = standaloneProjectActiveByPath[project.path] ?? []
                                let projIdsToRemove = bundledMCPServerIds.subtracting(keepStandalone)
                                var entryChanged = false
                                for serverId in projIdsToRemove where projServers.removeValue(forKey: serverId) != nil {
                                    entryChanged = true
                                }
                                if entryChanged {
                                    projEntry["mcpServers"] = projServers
                                    projectsDict[project.path] = projEntry
                                    projectsChanged = true
                                }
                            }
                            if projectsChanged {
                                root["projects"] = projectsDict
                                changed = true
                            }
                        }
                        guard changed else { return }
                        let updatedData = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                        try PathConstants.writeSecureData(updatedData, to: claudeConfigURL, permissions: 0o600, preserveExistingPermissions: true)
                    }
                } catch {
                    recordSyncError("purgePluginCompletely('\(id)') Claude cleanup failed: \(error.localizedDescription)")
                }
            }

            if !globalIdsToRemove.isEmpty {
                try? removeFromOpenCodeConfig(serverIds: globalIdsToRemove)
            }
        }
    }

    private func removeResourceFromManifest(
        id: String,
        manifestURL: URL,
        relativeManifestPath: String,
        projectURL: URL
    ) {
        let fm = FileManager.default
        guard let data = try? Data(contentsOf: manifestURL),
              var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["entries"] as? [[String: Any]] else {
            return
        }

        var modified = false
        var updatedEntries: [[String: Any]] = []

        for var entry in entries {
            if let includeOnly = entry["include_only"] as? [String] {
                let rawPath = entry["path"] as? String
                let pointsToVault: Bool
                if let rawPath {
                    let resolvedPath = Self.canonicalPathString(rawPath, relativeTo: projectURL)
                    pointsToVault = Self.isPathInsideVault(resolvedPath)
                        || (rawPath.hasPrefix("/") && Self.isPathInsideVault(rawPath))
                } else {
                    pointsToVault = false
                }
                guard pointsToVault else {
                    updatedEntries.append(entry)
                    continue
                }
                let filtered = includeOnly.filter { rawItem in
                    let trimmed = rawItem.trimmingCharacters(in: .whitespacesAndNewlines)
                    let candidate = trimmed.contains("/")
                        ? URL(fileURLWithPath: trimmed).lastPathComponent
                        : trimmed
                    return candidate != id
                }
                if filtered.count != includeOnly.count {
                    modified = true
                }
                if filtered.isEmpty {
                    modified = true
                    continue
                }
                entry["include_only"] = filtered
                updatedEntries.append(entry)
            } else if let rawPath = entry["path"] as? String {
                let resolvedPath = Self.canonicalPathString(rawPath, relativeTo: projectURL)
                let pointsToVault = Self.isPathInsideVault(resolvedPath)
                    || (rawPath.hasPrefix("/") && Self.isPathInsideVault(rawPath))
                if pointsToVault && URL(fileURLWithPath: resolvedPath).lastPathComponent == id {
                    modified = true
                    continue
                }
                updatedEntries.append(entry)
            } else {
                updatedEntries.append(entry)
            }
        }

        guard modified else { return }

        if updatedEntries.isEmpty {
            root.removeValue(forKey: "entries")
        } else {
            root["entries"] = updatedEntries
        }

        if root.isEmpty {
            try? fm.removeItem(at: manifestURL)
            removeGitExcludeEntries(at: projectURL, entries: [relativeManifestPath])
        } else if let updatedData = try? JSONSerialization.data(
            withJSONObject: root,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ) {
            try? updatedData.write(to: manifestURL, options: .atomic)
        }
    }

    // MARK: - Uninstall & Restore
    public func uninstallAndRestore(
        projects: [ProjectProfile],
        purgeVault: Bool = false
    ) throws -> UninstallRestoreSummary {
        let fm = FileManager.default
        let vaultDir = PathConstants.vaultDirectory
        let vaultStdPath = vaultDir.standardizedFileURL.path
        let vaultResolvedPath = Self.resolveEvenIfMissing(vaultDir)
        let vaultSkillsStdPath = PathConstants.vaultSkillsDirectory.standardizedFileURL.path
        let vaultSkillsResolvedPath = Self.resolveEvenIfMissing(PathConstants.vaultSkillsDirectory)

        var summary = UninstallRestoreSummary(vaultPath: vaultDir.path)

        func vaultDestination(for symlinkURL: URL) -> URL? {
            guard isSymlink(at: symlinkURL),
                  let rawDest = try? fm.destinationOfSymbolicLink(atPath: symlinkURL.path) else {
                return nil
            }
            let absDest = URL(fileURLWithPath: rawDest, relativeTo: symlinkURL.deletingLastPathComponent()).standardizedFileURL
            let resolvedDestPath = Self.resolveEvenIfMissing(absDest)
            if absDest.path == vaultStdPath
                || absDest.path.hasPrefix(vaultStdPath + "/")
                || resolvedDestPath == vaultResolvedPath
                || resolvedDestPath.hasPrefix(vaultResolvedPath + "/") {
                return URL(fileURLWithPath: resolvedDestPath)
            }
            return nil
        }

        // 1. Restore global skills in ~/.gemini/config/skills, ~/.claude/skills, and ~/.agents/skills back to standalone directories
        for skillsDir in [PathConstants.globalSkillsDirectory, PathConstants.claudeGlobalSkillsDirectory, PathConstants.agentsGlobalSkillsDirectory] {
            guard let items = try? fm.contentsOfDirectory(at: skillsDir, includingPropertiesForKeys: nil) else { continue }
            for item in items {
                guard let vaultTarget = vaultDestination(for: item) else { continue }
                let parentStd = vaultTarget.deletingLastPathComponent().standardizedFileURL.path
                let parentResolved = Self.resolveEvenIfMissing(vaultTarget.deletingLastPathComponent())
                let isTopLevelVaultSkill = (parentStd == vaultSkillsStdPath || parentResolved == vaultSkillsResolvedPath)

                if isTopLevelVaultSkill && fm.fileExists(atPath: vaultTarget.path) {
                    let stagingURL = skillsDir.appendingPathComponent(".agymg_restore_\(UUID().uuidString)")
                    do {
                        try fm.copyItem(at: vaultTarget, to: stagingURL)
                        try fm.removeItem(at: item)
                        try fm.moveItem(at: stagingURL, to: item)
                        summary.restoredGlobalSkills.append(item.path)
                    } catch {
                        try? fm.removeItem(at: stagingURL)
                    }
                } else {
                    try? fm.removeItem(at: item)
                }
            }
        }

        // 2. Restore global plugins in ~/.gemini/config/plugins back to standalone directories
        let globalPluginsDir = PathConstants.globalPluginsDirectory
        if let pluginItems = try? fm.contentsOfDirectory(at: globalPluginsDir, includingPropertiesForKeys: nil) {
            for item in pluginItems {
                guard let vaultTarget = vaultDestination(for: item) else { continue }
                if fm.fileExists(atPath: vaultTarget.path) {
                    let stagingURL = globalPluginsDir.appendingPathComponent(".agymg_restore_\(UUID().uuidString)")
                    do {
                        try fm.copyItem(at: vaultTarget, to: stagingURL)
                        try fm.removeItem(at: item)
                        try fm.moveItem(at: stagingURL, to: item)
                        summary.restoredGlobalPlugins.append(item.path)
                    } catch {
                        try? fm.removeItem(at: stagingURL)
                    }
                } else {
                    try? fm.removeItem(at: item)
                }
            }
        }

        // 3. Gather registered project paths (plus any non-TCC project keys from ~/.claude.json)
        var projectPaths: [String] = []
        var seenPaths: Set<String> = []
        for proj in projects {
            let std = URL(fileURLWithPath: proj.path).standardizedFileURL.path
            if seenPaths.insert(std).inserted {
                projectPaths.append(proj.path)
            }
        }
        for configFile in PathConstants.allClaudeConfigFiles {
            if let data = try? Data(contentsOf: configFile.resolvingSymlinksInPath()),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let claudeProjects = json["projects"] as? [String: Any] {
                for rawPath in claudeProjects.keys where !PathConstants.isTCCProtectedPath(rawPath) {
                    let std = URL(fileURLWithPath: rawPath).standardizedFileURL.path
                    if seenPaths.insert(std).inserted {
                        projectPaths.append(rawPath)
                    }
                }
            }
        }

        // 4. Remove per-project agy-manager wrappers, Vault symlinks, and Vault discovery manifest entries
        for projPath in projectPaths {
            let projURL = URL(fileURLWithPath: projPath)
            guard fm.fileExists(atPath: projURL.path) else { continue }

            let wrapperDir = projURL.appendingPathComponent(".agents/plugins/agy-manager", isDirectory: true)
            if fm.fileExists(atPath: wrapperDir.path) || isSymlink(at: wrapperDir) {
                if (try? fm.removeItem(at: wrapperDir)) != nil {
                    summary.removedProjectWrappers.append(wrapperDir.path)
                }
            }

            var removedExcludeEntries: Set<String> = []
            for relDir in [".agents/skills", ".claude/skills", ".agents/plugins"] {
                let targetDir = projURL.appendingPathComponent(relDir, isDirectory: true)
                guard let entries = try? fm.contentsOfDirectory(at: targetDir, includingPropertiesForKeys: nil) else { continue }
                for entry in entries {
                    let isManagedClaudeSkillLink = (relDir == ".claude/skills")
                        && isSymlink(at: entry)
                        && Self.isAgymgManagedClaudeProjectSkillSymlink(entry, in: projURL)
                    if vaultDestination(for: entry) != nil || isManagedClaudeSkillLink {
                        if (try? fm.removeItem(at: entry)) != nil {
                            summary.removedProjectSymlinks.append(entry.path)
                            removedExcludeEntries.insert("\(relDir)/\(entry.lastPathComponent)")
                        }
                    } else if Self.isManagedCopy(at: entry) {
                        if (try? fm.removeItem(at: entry)) != nil {
                            summary.removedProjectWrappers.append(entry.path)
                            removedExcludeEntries.insert("\(relDir)/\(entry.lastPathComponent)")
                        }
                    }
                }
            }

            for manifestRelPath in [".agents/skills.json", ".agents/plugins.json"] {
                let manifestURL = projURL.appendingPathComponent(manifestRelPath)
                guard let data = try? Data(contentsOf: manifestURL),
                      var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let entries = root["entries"] as? [[String: Any]] else {
                    continue
                }
                var changed = false
                let keptEntries = entries.filter { entry in
                    guard let rawPath = entry["path"] as? String else { return true }
                    let resolvedPath = Self.canonicalPathString(rawPath, relativeTo: projURL)
                    let pointsToVault = Self.isPathInsideVault(resolvedPath)
                        || (rawPath.hasPrefix("/") && Self.isPathInsideVault(rawPath))
                    if pointsToVault {
                        changed = true
                        return false
                    }
                    return true
                }
                guard changed else { continue }

                if keptEntries.isEmpty {
                    root.removeValue(forKey: "entries")
                } else {
                    root["entries"] = keptEntries
                }

                if root.isEmpty {
                    if (try? fm.removeItem(at: manifestURL)) != nil {
                        summary.removedProjectWrappers.append(manifestURL.path)
                        removedExcludeEntries.insert(manifestRelPath)
                    }
                } else if let updatedData = try? JSONSerialization.data(
                    withJSONObject: root,
                    options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                ) {
                    try? updatedData.write(to: manifestURL, options: .atomic)
                }
            }

            removeGitExcludeEntries(at: projURL, entries: removedExcludeEntries)
        }

        // 5. Remove Claude OAuth helper script and strip its headersHelper references from ~/.claude.json
        let helperScript = PathConstants.claudeMCPOAuthHelperScript
        let helperPath = helperScript.path
        let helperResolvedPath = Self.resolveEvenIfMissing(helperScript)
        if fm.fileExists(atPath: helperPath) || isSymlink(at: helperScript) {
            if (try? fm.removeItem(at: helperScript)) != nil {
                summary.removedHelperScript = true
            }
        }

        func stripHelperReference(in servers: inout [String: Any]) -> Bool {
            var modified = false
            for (serverId, rawVal) in servers {
                guard var serverDict = rawVal as? [String: Any] else { continue }
                if let ref = serverDict["headersHelper"] as? String,
                   (ref == helperPath || ref == helperResolvedPath) {
                    serverDict.removeValue(forKey: "headersHelper")
                    servers[serverId] = serverDict
                    modified = true
                }
            }
            return modified
        }

        for configFile in PathConstants.allClaudeConfigFiles {
            let claudeConfigURL = configFile.resolvingSymlinksInPath()
            guard fm.fileExists(atPath: claudeConfigURL.path) else { continue }
            try? FileLock.withFileLock(at: claudeConfigURL) {
                guard let data = try? Data(contentsOf: claudeConfigURL),
                      var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    return
                }
                var changed = false
                if var globalServers = root["mcpServers"] as? [String: Any],
                   stripHelperReference(in: &globalServers) {
                    root["mcpServers"] = globalServers
                    changed = true
                }
                if var projectsDict = root["projects"] as? [String: Any] {
                    var projectsChanged = false
                    for (projKey, rawEntry) in projectsDict {
                        guard var projEntry = rawEntry as? [String: Any],
                              var projServers = projEntry["mcpServers"] as? [String: Any],
                              stripHelperReference(in: &projServers) else {
                            continue
                        }
                        projEntry["mcpServers"] = projServers
                        projectsDict[projKey] = projEntry
                        projectsChanged = true
                    }
                    if projectsChanged {
                        root["projects"] = projectsDict
                        changed = true
                    }
                }
                if changed,
                   let updatedData = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
                    if (try? PathConstants.writeSecureData(updatedData, to: claudeConfigURL, permissions: 0o600, preserveExistingPermissions: true)) != nil {
                        summary.cleanedClaudeConfigs.append(claudeConfigURL.path)
                    }
                }
            }
        }

        // 6. Clean agymg SessionStart hook entries from Claude & Antigravity settings.json files if present
        var candidateSettingsFiles: [URL] = [
            PathConstants.claudeSettingsFile,
            PathConstants.geminiSettingsFile,
            PathConstants.globalConfigSettingsFile
        ]
        for profHome in PathConstants.antigravityProfileHomes {
            let profClaudeDir = profHome.appendingPathComponent(".claude", isDirectory: true)
            if !isSymlink(at: profClaudeDir) {
                candidateSettingsFiles.append(profClaudeDir.appendingPathComponent("settings.json"))
            }
        }

        var seenSettingsPaths: Set<String> = []
        for candidate in candidateSettingsFiles {
            let settingsFile = candidate.resolvingSymlinksInPath()
            guard seenSettingsPaths.insert(settingsFile.path).inserted,
                  fm.fileExists(atPath: settingsFile.path) else {
                continue
            }
            try? FileLock.withFileLock(at: settingsFile) {
                guard let settingsData = try? Data(contentsOf: settingsFile),
                      var settingsRoot = try? JSONSerialization.jsonObject(with: settingsData) as? [String: Any],
                      var hooksDict = settingsRoot["hooks"] as? [String: Any],
                      let sessionStartList = hooksDict["SessionStart"] as? [[String: Any]] else {
                    return
                }
                var hooksModified = false
                var filteredGroups: [[String: Any]] = []
                for var group in sessionStartList {
                    if let innerHooks = group["hooks"] as? [[String: Any]] {
                        let kept = innerHooks.filter { hook in
                            let cmd = (hook["command"] as? String) ?? ""
                            return !cmd.contains("hook-session-start")
                        }
                        if kept.count != innerHooks.count {
                            hooksModified = true
                        }
                        if !kept.isEmpty {
                            group["hooks"] = kept
                            filteredGroups.append(group)
                        }
                    } else {
                        let directCmd = (group["command"] as? String) ?? ""
                        if directCmd.contains("hook-session-start") {
                            hooksModified = true
                        } else {
                            filteredGroups.append(group)
                        }
                    }
                }
                if hooksModified {
                    if filteredGroups.isEmpty {
                        hooksDict.removeValue(forKey: "SessionStart")
                    } else {
                        hooksDict["SessionStart"] = filteredGroups
                    }
                    if hooksDict.isEmpty {
                        settingsRoot.removeValue(forKey: "hooks")
                    } else {
                        settingsRoot["hooks"] = hooksDict
                    }
                    if let updatedSettings = try? JSONSerialization.data(withJSONObject: settingsRoot, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
                        if (try? PathConstants.writeSecureData(updatedSettings, to: settingsFile, permissions: 0o600, preserveExistingPermissions: true)) != nil {
                            summary.cleanedClaudeHooks = true
                        }
                    }
                }
            }
        }

        // 7. Optionally remove ~/.gemini/manager-vault
        if purgeVault && fm.fileExists(atPath: vaultDir.path) {
            try fm.removeItem(at: vaultDir)
            summary.purgedVault = true
        }

        return summary
    }
}
