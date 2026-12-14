import Foundation
import Darwin

public enum SyncEngineError: LocalizedError, Sendable {
    case partialFailure([String])
    case unreadableOrCorruptConfig(path: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .partialFailure(let errors):
            return errors.joined(separator: "; ")
        case .unreadableOrCorruptConfig(let path, let reason):
            return "Refused to overwrite unreadable or malformed JSON config at \(path): \(reason)"
        }
    }
}

public actor SyncEngine {
    private let fm = FileManager.default

    public private(set) var lastSyncErrors: [String] = []

    public init() {}

    internal func recordSyncError(_ message: String) {
        lastSyncErrors.append(message)
        PersistentLogger.shared.error(message, category: "sync")
    }

    /// Reads an existing JSON object file strictly.
    /// - Returns `[:]` ONLY when the file does not exist on disk.
    /// - Throws if an existing file cannot be read, cannot be parsed as JSON, or is not a JSON object,
    ///   preventing silent overwrites that would wipe unrelated user keys.
    nonisolated internal static func loadExistingJSONDictionary(at url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return [:]
        }
        let existingData: Data
        do {
            existingData = try Data(contentsOf: url)
        } catch {
            throw SyncEngineError.unreadableOrCorruptConfig(path: url.path, reason: error.localizedDescription)
        }
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: existingData)
        } catch {
            throw SyncEngineError.unreadableOrCorruptConfig(path: url.path, reason: error.localizedDescription)
        }
        guard let dict = parsed as? [String: Any] else {
            throw SyncEngineError.unreadableOrCorruptConfig(path: url.path, reason: "Expected a top-level JSON object")
        }
        return dict
    }

    /// Preserves raw bytes of a malformed config file to `<name>.corrupt-<timestamp>` (0600),
    /// deduplicating against existing `.corrupt-*` siblings with identical bytes.
    nonisolated internal static func preserveCorruptConfigBackup(rawData: Data, originalURL: URL) {
        let fm = FileManager.default
        let canonical = originalURL.resolvingSymlinksInPath()
        let parentDir = canonical.deletingLastPathComponent()
        let prefix = "\(canonical.lastPathComponent).corrupt-"
        if let siblings = try? fm.contentsOfDirectory(at: parentDir, includingPropertiesForKeys: nil) {
            for existing in siblings where existing.lastPathComponent.hasPrefix(prefix) {
                if let existingData = try? Data(contentsOf: existing), existingData == rawData {
                    return
                }
            }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let backupURL = parentDir.appendingPathComponent("\(prefix)\(formatter.string(from: Date()))")
        try? PathConstants.writeSecureData(rawData, to: backupURL, permissions: 0o600)
    }

    public func syncAll(
        servers: [MCPServerDefinition],
        globalServerIds: Set<String>,
        skills: [SkillDefinition],
        globalSkillIds: Set<String>,
        plugins: [PluginDefinition],
        globalPluginIds: Set<String>,
        projects: [ProjectProfile]
    ) throws {
        lastSyncErrors = []
        var failures: [String] = []

        // 1. Sync Global (single atomic ~/.claude.json write including plugin-bundled MCPs)
        do {
            try syncGlobalConfig(
                servers: servers,
                enabledIds: globalServerIds,
                allPlugins: plugins,
                enabledPluginIds: globalPluginIds
            )
        } catch {
            failures.append("Global MCP sync: \(error.localizedDescription)")
        }

        do {
            try syncGlobalSkills(allSkills: skills, enabledSkillIds: globalSkillIds)
        } catch {
            failures.append("Global skills sync: \(error.localizedDescription)")
        }

        do {
            try syncGlobalPlugins(allPlugins: plugins, enabledPluginIds: globalPluginIds)
        } catch {
            failures.append("Global plugins sync: \(error.localizedDescription)")
        }

        // 2. Sync Each Project
        for project in projects {
            do {
                try syncProject(
                    project: project,
                    allServers: servers,
                    allSkills: skills,
                    allPlugins: plugins,
                    globalEnabledPluginIds: globalPluginIds
                )
            } catch {
                failures.append("Project '\(project.name)': \(error.localizedDescription)")
            }
        }

        if !failures.isEmpty {
            for msg in failures {
                PersistentLogger.shared.error(msg, category: "sync")
            }
            lastSyncErrors = failures
            throw SyncEngineError.partialFailure(failures)
        }
    }

    @discardableResult
    public func createConfigSnapshotIfNeeded(force: Bool = false) -> URL? {
        let backupsDir = PathConstants.vaultBackupsDirectory

        if !force {
            if let existing = try? fm.contentsOfDirectory(at: backupsDir, includingPropertiesForKeys: nil),
               existing.contains(where: { $0.lastPathComponent.hasPrefix("snapshot-") }) {
                return nil
            }
        }

        var sources: [(url: URL, filename: String)] = [
            (PathConstants.globalMCPConfigFile.resolvingSymlinksInPath(), "mcp_config.json"),
            (PathConstants.globalAntigravityConfigFile.resolvingSymlinksInPath(), "antigravity_config.json"),
            (PathConstants.claudeConfigFile.resolvingSymlinksInPath(), "claude.json"),
            (PathConstants.claudeSettingsFile.resolvingSymlinksInPath(), "claude_settings.json"),
            (PathConstants.openCodeConfigFile.resolvingSymlinksInPath(), "opencode.json")
        ]

        for profHome in PathConstants.antigravityProfileHomes {
            let profName = profHome.deletingLastPathComponent().lastPathComponent
            let profClaude = profHome.appendingPathComponent(".claude.json").resolvingSymlinksInPath()
            sources.append((profClaude, "\(profName.lowercased())_claude.json"))
        }

        if force {
            sources.append((PathConstants.vaultMCPFile, "vault_master_mcp.json"))
            sources.append((PathConstants.vaultGlobalConfigFile, "vault_global_selection.json"))
            sources.append((PathConstants.vaultProjectsFile, "vault_projects.json"))
        }

        let existingSources = sources.filter { fm.fileExists(atPath: $0.url.path) }
        if !force && existingSources.isEmpty {
            return nil
        }

        try? fm.createDirectory(at: backupsDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        _ = Darwin.chmod(backupsDir.path, 0o700)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let baseName = "snapshot-\(formatter.string(from: Date()))"

        var counter = 1
        var snapshotDir = backupsDir.appendingPathComponent(String(format: "%@-%03d", baseName, counter), isDirectory: true)
        while fm.fileExists(atPath: snapshotDir.path) {
            counter += 1
            snapshotDir = backupsDir.appendingPathComponent(String(format: "%@-%03d", baseName, counter), isDirectory: true)
        }

        do {
            try fm.createDirectory(at: snapshotDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            _ = Darwin.chmod(snapshotDir.path, 0o700)
        } catch {
            PersistentLogger.shared.error("Failed to create snapshot dir \(snapshotDir.path): \(error.localizedDescription)", category: "sync")
            return nil
        }

        var copiedFiles: [String] = []
        for item in existingSources {
            let dst = snapshotDir.appendingPathComponent(item.filename)
            if (try? fm.copyItem(at: item.url, to: dst)) != nil {
                _ = Darwin.chmod(dst.path, 0o600)
                copiedFiles.append(item.filename)
            }
        }

        let meta: [String: Any] = [
            "createdAt": ISO8601DateFormatter().string(from: Date()),
            "trigger": force ? "manual" : "pre-first-sync",
            "files": copiedFiles
        ]
        if let metaData = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            try? PathConstants.writeSecureData(metaData, to: snapshotDir.appendingPathComponent("manifest.json"), permissions: 0o600)
        }

        // Retain up to 10 snapshots (always preserving the initial pre-first-sync backup)
        if let allEntries = try? fm.contentsOfDirectory(at: backupsDir, includingPropertiesForKeys: nil) {
            let snapshots = allEntries
                .filter { $0.lastPathComponent.hasPrefix("snapshot-") }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            if snapshots.count > 10 {
                let firstPreSync = snapshots.first { dir in
                    guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
                          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                        return false
                    }
                    return (json["trigger"] as? String) == "pre-first-sync"
                }
                var keepSet = Set<URL>()
                if let firstPreSync {
                    keepSet.insert(firstPreSync)
                    for recent in snapshots.reversed() where keepSet.count < 10 {
                        keepSet.insert(recent)
                    }
                } else {
                    keepSet.formUnion(snapshots.suffix(10))
                }
                for candidate in snapshots where !keepSet.contains(candidate) {
                    try? fm.removeItem(at: candidate)
                }
            }
        }

        return snapshotDir
    }

    // MARK: - Global MCP Sync
    public func syncGlobalConfig(
        servers: [MCPServerDefinition],
        enabledIds: Set<String>,
        allPlugins: [PluginDefinition] = [],
        enabledPluginIds: Set<String> = []
    ) throws {
        _ = createConfigSnapshotIfNeeded(force: false)

        let globalConfigDir = PathConstants.globalConfigDirectory
        try fm.createDirectory(at: globalConfigDir, withIntermediateDirectories: true)

        let globalFile = PathConstants.globalMCPConfigFile
        let canonicalGlobalFile = globalFile.resolvingSymlinksInPath()
        try fm.createDirectory(at: canonicalGlobalFile.deletingLastPathComponent(), withIntermediateDirectories: true)

        let backupFile = globalConfigDir.appendingPathComponent("mcp_config.json.bak")
        if fm.fileExists(atPath: canonicalGlobalFile.path) && !fm.fileExists(atPath: backupFile.path) {
            if (try? fm.copyItem(at: canonicalGlobalFile, to: backupFile)) != nil {
                _ = Darwin.chmod(backupFile.path, 0o600)
            }
        }

        let bundledIndex = PluginScannerService.bundledMCPIndex(
            for: allPlugins,
            enabledPluginIds: enabledPluginIds
        )
        let serverMap = Dictionary(uniqueKeysWithValues: servers.map { ($0.id, $0) })
        let effectiveEnabledIds = enabledIds.filter { serverId in
            bundledIndex.conflictingPluginId(for: serverId, server: serverMap[serverId]) == nil
        }

        var mcpServersDict: [String: [String: Any]] = [:]

        for server in servers where PathConstants.isSafeResourceId(server.id) {
            var rawDict: [String: Any] = VaultService.sanitizeMCPConfig(server.config).mapValues { $0.toAny() }
            rawDict["disabled"] = !effectiveEnabledIds.contains(server.id)
            mcpServersDict[server.id] = rawDict
        }

        try FileLock.withFileLock(at: canonicalGlobalFile) {
            var rootDict: [String: Any] = [:]
            if fm.fileExists(atPath: canonicalGlobalFile.path) {
                let existingData = try Data(contentsOf: canonicalGlobalFile)
                if let parsed = try? JSONSerialization.jsonObject(with: existingData) as? [String: Any] {
                    rootDict = parsed
                } else {
                    // Preserve raw malformed bytes before recovering Antigravity's MCP-only config file.
                    Self.preserveCorruptConfigBackup(rawData: existingData, originalURL: canonicalGlobalFile)
                    PersistentLogger.shared.warning(
                        "Preserved corrupt \(canonicalGlobalFile.lastPathComponent) backup before recovering mcpServers",
                        category: "sync"
                    )
                }
            }

            rootDict["mcpServers"] = mcpServersDict
            let data = try JSONSerialization.data(withJSONObject: rootDict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try PathConstants.writeSecureData(data, to: canonicalGlobalFile, permissions: 0o600)
        }

        var failures: [String] = []

        // Single atomic ~/.claude.json write combining standalone + enabled plugin-bundled MCPs
        do {
            try performSyncClaudeGlobalConfig(
                servers: servers,
                enabledIds: effectiveEnabledIds,
                allPlugins: allPlugins,
                enabledPluginIds: enabledPluginIds
            )
        } catch {
            failures.append("Claude global MCP sync: \(error.localizedDescription)")
        }

        // OpenCode sync (only when OpenCode config dir/file exists on disk)
        do {
            try syncOpenCodeGlobalConfig(
                servers: servers,
                enabledIds: effectiveEnabledIds,
                allPlugins: allPlugins,
                enabledPluginIds: enabledPluginIds,
                force: false
            )
        } catch {
            failures.append("OpenCode global MCP sync: \(error.localizedDescription)")
        }

        if !failures.isEmpty {
            for msg in failures { recordSyncError(msg) }
            throw SyncEngineError.partialFailure(failures)
        }
    }

    // MARK: - Global Skills Sync
    public func syncGlobalSkills(allSkills: [SkillDefinition], enabledSkillIds: Set<String>) throws {
        let globalSkillsDir = PathConstants.globalSkillsDirectory
        let agentsGlobalSkillsDir = PathConstants.agentsGlobalSkillsDirectory
        let vaultSkillsDir = PathConstants.vaultSkillsDirectory

        try fm.createDirectory(at: globalSkillsDir, withIntermediateDirectories: true)

        var failures: [String] = []

        for skill in allSkills where PathConstants.isSafeResourceId(skill.id) {
            guard skill.id != "synced" && !skill.id.hasPrefix(".") else { continue }
            let targetURL = globalSkillsDir.appendingPathComponent(skill.id)
            let agentsTargetURL = agentsGlobalSkillsDir.appendingPathComponent(skill.id)
            let vaultSkillURL = vaultSkillsDir.appendingPathComponent(skill.id)
            let sourceURL = fm.fileExists(atPath: vaultSkillURL.path)
                ? vaultSkillURL
                : URL(fileURLWithPath: skill.path)

            if enabledSkillIds.contains(skill.id) {
                do {
                    if isSymlink(at: targetURL) {
                        let symlinkDest = try? fm.destinationOfSymbolicLink(atPath: targetURL.path)
                        if symlinkDest != sourceURL.path {
                            try fm.removeItem(at: targetURL)
                            if fm.fileExists(atPath: sourceURL.path) {
                                try fm.createSymbolicLink(at: targetURL, withDestinationURL: sourceURL)
                            }
                        }
                    } else if !fm.fileExists(atPath: targetURL.path) {
                        if fm.fileExists(atPath: sourceURL.path) {
                            try fm.createSymbolicLink(at: targetURL, withDestinationURL: sourceURL)
                        }
                    }
                    // Keep universal ~/.agents/skills/<id> symlinked and aligned (never overwrite user non-Vault symlinks or physical dirs)
                    if isSymlink(at: agentsTargetURL) {
                        if Self.isSymlinkPointingToVault(agentsTargetURL),
                           (try? fm.destinationOfSymbolicLink(atPath: agentsTargetURL.path)) != sourceURL.path,
                           fm.fileExists(atPath: sourceURL.path) {
                            try fm.removeItem(at: agentsTargetURL)
                            try fm.createSymbolicLink(at: agentsTargetURL, withDestinationURL: sourceURL)
                        }
                    } else if !fm.fileExists(atPath: agentsTargetURL.path),
                              fm.fileExists(atPath: sourceURL.path) {
                        try fm.createDirectory(at: agentsGlobalSkillsDir, withIntermediateDirectories: true)
                        try fm.createSymbolicLink(at: agentsTargetURL, withDestinationURL: sourceURL)
                    }
                } catch {
                    failures.append("Enable global skill '\(skill.id)': \(error.localizedDescription)")
                }
            } else {
                // Disable across both ~/.gemini/config/skills and ~/.agents/skills
                for (dirTag, candidateURL) in [("antigravity", targetURL), ("agents", agentsTargetURL)] {
                    do {
                        try disableGlobalSkillEntry(
                            at: candidateURL,
                            skillId: skill.id,
                            originTag: dirTag,
                            vaultSkillURL: vaultSkillURL,
                            vaultSkillsDir: vaultSkillsDir
                        )
                    } catch {
                        failures.append("Disable global skill '\(skill.id)' (\(dirTag)): \(error.localizedDescription)")
                    }
                }
            }
        }

        // Prune dangling Vault symlinks for deleted skills in ~/.gemini/config/skills and ~/.agents/skills
        pruneDanglingVaultSymlinks(in: globalSkillsDir)
        pruneDanglingVaultSymlinks(in: agentsGlobalSkillsDir)

        do {
            try performSyncClaudeGlobalSkills(allSkills: allSkills, enabledSkillIds: enabledSkillIds)
        } catch {
            failures.append("Claude global skills sync: \(error.localizedDescription)")
        }

        if !failures.isEmpty {
            for msg in failures { recordSyncError(msg) }
            throw SyncEngineError.partialFailure(failures)
        }
    }

    /// Safely deactivates a disabled global skill entry:
    /// - Symlinks are removed.
    /// - Physical folders when Vault lacks `<id>` are non-destructively moved into Vault.
    /// - Physical folders when Vault ALREADY owns `<id>` are removed if identical, or archived into
    ///   `vault/backups/disabled-skill-conflicts/` if contents differ so disabled skills truly deactivate.
    internal func disableGlobalSkillEntry(
        at targetURL: URL,
        skillId: String,
        originTag: String,
        vaultSkillURL: URL,
        vaultSkillsDir: URL
    ) throws {
        if isSymlink(at: targetURL) {
            try fm.removeItem(at: targetURL)
            return
        }
        guard fm.fileExists(atPath: targetURL.path) else { return }

        if !fm.fileExists(atPath: vaultSkillURL.path) {
            try fm.createDirectory(at: vaultSkillsDir, withIntermediateDirectories: true)
            try fm.moveItem(at: targetURL, to: vaultSkillURL)
            return
        }

        // Vault already owns this skill ID. Compare directory fingerprints before archiving or removing.
        let targetFP = Self.computeDirectoryFingerprint(at: targetURL)
        let vaultFP = Self.computeDirectoryFingerprint(at: vaultSkillURL)
        if targetFP == vaultFP {
            try fm.removeItem(at: targetURL)
            PersistentLogger.shared.info("Removed duplicate physical global skill '\(skillId)' (\(originTag)) on disable", category: "sync")
        } else {
            let conflictDir = PathConstants.vaultBackupsDirectory
                .appendingPathComponent("disabled-skill-conflicts", isDirectory: true)
            try fm.createDirectory(at: conflictDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            _ = Darwin.chmod(conflictDir.path, 0o700)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
            let backupDest = conflictDir.appendingPathComponent("\(originTag)_\(skillId)_\(formatter.string(from: Date()))")
            try fm.moveItem(at: targetURL, to: backupDest)
            PersistentLogger.shared.info(
                "Archived differing physical global skill '\(skillId)' (\(originTag)) to \(backupDest.lastPathComponent) on disable",
                category: "sync"
            )
        }
    }

    internal func pruneDanglingVaultSymlinks(in directory: URL) {
        guard let entries = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: []) else {
            return
        }
        for entry in entries where isSymlink(at: entry) {
            // Dangling symlink: destination does not exist on disk
            guard !fm.fileExists(atPath: entry.path) else { continue }
            if Self.isSymlinkPointingToVault(entry) {
                do {
                    try fm.removeItem(at: entry)
                    PersistentLogger.shared.info("Pruned dangling Vault symlink at \(entry.path)", category: "sync")
                } catch {
                    PersistentLogger.shared.warning("Failed to prune dangling symlink at \(entry.path): \(error.localizedDescription)", category: "sync")
                }
            }
        }
    }

    // MARK: - Global Plugins Sync
    public func syncGlobalPlugins(allPlugins: [PluginDefinition], enabledPluginIds: Set<String>) throws {
        let globalPluginsDir = PathConstants.globalPluginsDirectory
        let vaultPluginsDir = PathConstants.vaultPluginsDirectory
        let marketplacePluginIds = PluginScannerService.marketplaceInstalledPluginIds()

        try fm.createDirectory(at: globalPluginsDir, withIntermediateDirectories: true)

        var failures: [String] = []

        for plugin in allPlugins where PathConstants.isSafeResourceId(plugin.id) {
            let targetURL = globalPluginsDir.appendingPathComponent(plugin.id)
            let vaultPluginURL = vaultPluginsDir.appendingPathComponent(plugin.id)
            let sourceURL = fm.fileExists(atPath: vaultPluginURL.path)
                ? vaultPluginURL
                : URL(fileURLWithPath: plugin.path)

            if enabledPluginIds.contains(plugin.id) {
                do {
                    if isSymlink(at: targetURL) {
                        let symlinkDest = try? fm.destinationOfSymbolicLink(atPath: targetURL.path)
                        if symlinkDest != sourceURL.path {
                            try fm.removeItem(at: targetURL)
                            if fm.fileExists(atPath: sourceURL.path) {
                                try fm.createSymbolicLink(at: targetURL, withDestinationURL: sourceURL)
                            }
                        }
                    } else if !fm.fileExists(atPath: targetURL.path) {
                        if fm.fileExists(atPath: sourceURL.path) {
                            try fm.createSymbolicLink(at: targetURL, withDestinationURL: sourceURL)
                        }
                    }
                } catch {
                    failures.append("Enable global plugin '\(plugin.id)': \(error.localizedDescription)")
                }
            } else {
                do {
                    try disableGlobalPluginEntry(
                        at: targetURL,
                        pluginId: plugin.id,
                        isMarketplace: marketplacePluginIds.contains(plugin.id),
                        vaultPluginURL: vaultPluginURL,
                        vaultPluginsDir: vaultPluginsDir
                    )
                } catch {
                    failures.append("Disable global plugin '\(plugin.id)': \(error.localizedDescription)")
                }
            }
        }

        // Antigravity 2.40 real Marketplace plugin toggle: update ~/.gemini/config/config.json
        do {
            try syncAntigravityConfigJSONPlugins(
                allPlugins: allPlugins,
                enabledPluginIds: enabledPluginIds,
                marketplacePluginIds: marketplacePluginIds
            )
        } catch {
            failures.append("Antigravity config.json plugin sync: \(error.localizedDescription)")
        }

        // Prune dangling Vault symlinks in ~/.gemini/config/plugins/
        pruneDanglingVaultSymlinks(in: globalPluginsDir)

        do {
            try performSyncClaudeGlobalPlugins(allPlugins: allPlugins, enabledPluginIds: enabledPluginIds)
        } catch {
            failures.append("Claude global plugin sync: \(error.localizedDescription)")
        }

        if !failures.isEmpty {
            for msg in failures { recordSyncError(msg) }
            throw SyncEngineError.partialFailure(failures)
        }
    }

    /// Safely deactivates a disabled global plugin entry:
    /// - Vault symlinks are removed (non-Vault user symlinks are preserved).
    /// - Marketplace plugins are never moved/removed out of `~/.gemini/config/plugins/` (only copied into Vault if absent).
    /// - Custom (non-Marketplace) physical folders are moved into Vault if Vault lacks `<id>`, removed if identical
    ///   to Vault, or archived to `vault/backups/disabled-plugin-conflicts/` if contents differ.
    private func disableGlobalPluginEntry(
        at targetURL: URL,
        pluginId: String,
        isMarketplace: Bool,
        vaultPluginURL: URL,
        vaultPluginsDir: URL
    ) throws {
        if isSymlink(at: targetURL) {
            if Self.isSymlinkPointingToVault(targetURL) {
                try fm.removeItem(at: targetURL)
            }
            return
        }
        guard fm.fileExists(atPath: targetURL.path) else { return }

        if isMarketplace {
            // Never move or remove Marketplace-managed plugin directories out of Antigravity.
            if !fm.fileExists(atPath: vaultPluginURL.path) {
                try fm.createDirectory(at: vaultPluginsDir, withIntermediateDirectories: true)
                try fm.copyItem(at: targetURL, to: vaultPluginURL)
            }
            return
        }

        if !fm.fileExists(atPath: vaultPluginURL.path) {
            try fm.createDirectory(at: vaultPluginsDir, withIntermediateDirectories: true)
            try fm.moveItem(at: targetURL, to: vaultPluginURL)
            return
        }

        let targetFP = Self.computeDirectoryFingerprint(at: targetURL)
        let vaultFP = Self.computeDirectoryFingerprint(at: vaultPluginURL)
        if targetFP == vaultFP {
            try fm.removeItem(at: targetURL)
            PersistentLogger.shared.info("Removed duplicate physical global plugin '\(pluginId)' on disable", category: "sync")
        } else {
            let conflictDir = PathConstants.vaultBackupsDirectory
                .appendingPathComponent("disabled-plugin-conflicts", isDirectory: true)
            try fm.createDirectory(at: conflictDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            _ = Darwin.chmod(conflictDir.path, 0o700)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
            let backupDest = conflictDir.appendingPathComponent("\(pluginId)_\(formatter.string(from: Date()))")
            try fm.moveItem(at: targetURL, to: backupDest)
            PersistentLogger.shared.info(
                "Archived differing physical global plugin '\(pluginId)' to \(backupDest.lastPathComponent) on disable",
                category: "sync"
            )
        }
    }

    /// Updates `"plugins": { "<id>": { ..., "enabled": true/false } }` in `~/.gemini/config/config.json`
    /// for discovered Marketplace plugins while preserving every other key in `config.json`.
    private func syncAntigravityConfigJSONPlugins(
        allPlugins: [PluginDefinition],
        enabledPluginIds: Set<String>,
        marketplacePluginIds: Set<String>
    ) throws {
        let managedPluginIds = Set(allPlugins.map(\.id))
        guard !marketplacePluginIds.isEmpty else { return }

        for configFile in PathConstants.allAntigravityConfigFiles {
            let canonicalURL = configFile.resolvingSymlinksInPath()
            guard fm.fileExists(atPath: canonicalURL.path) else { continue }

            try FileLock.withFileLock(at: canonicalURL) {
                let existingData = try Data(contentsOf: canonicalURL)
                guard var rootDict = try JSONSerialization.jsonObject(with: existingData) as? [String: Any],
                      var pluginsDict = rootDict["plugins"] as? [String: Any] else {
                    return
                }

                var changed = false
                for pluginId in marketplacePluginIds where PathConstants.isSafeResourceId(pluginId) {
                    // Only toggle plugins known to the current catalog
                    guard managedPluginIds.contains(pluginId) else { continue }
                    guard var metadata = pluginsDict[pluginId] as? [String: Any],
                          metadata["installedFrom"] != nil else {
                        continue
                    }
                    let desiredEnabled = enabledPluginIds.contains(pluginId)
                    let currentEnabled = metadata["enabled"] as? Bool
                    if currentEnabled != desiredEnabled {
                        metadata["enabled"] = desiredEnabled
                        pluginsDict[pluginId] = metadata
                        changed = true
                    }
                }

                guard changed else { return }
                rootDict["plugins"] = pluginsDict
                let updatedData = try JSONSerialization.data(withJSONObject: rootDict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                try PathConstants.writeSecureData(updatedData, to: canonicalURL, permissions: 0o600, preserveExistingPermissions: true)
            }
        }
    }

    // MARK: - Claude Sync Helpers
    public static func normalizeServerURL(_ url: String) -> String {
        var trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    public func loadOAuthTokens() -> [String: String] {
        let oauthFile = PathConstants.engineMCPOAuthTokensFile.resolvingSymlinksInPath()
        guard let data = try? Data(contentsOf: oauthFile),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else {
            return [:]
        }
        var result: [String: String] = [:]
        for (url, entry) in dict {
            if let tokenObj = entry["token"] as? [String: Any],
               let accessToken = tokenObj["access_token"] as? String,
               !accessToken.isEmpty {
                result[url] = accessToken
            }
        }
        return result
    }

    public func loadOAuthServerURLs() -> Set<String> {
        let oauthFile = PathConstants.engineMCPOAuthTokensFile.resolvingSymlinksInPath()
        guard let data = try? Data(contentsOf: oauthFile),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else {
            return []
        }
        var urls: Set<String> = []
        for (rawURL, entry) in dict {
            let normalized = Self.normalizeServerURL(rawURL)
            guard !normalized.isEmpty,
                  let tokenObj = entry["token"] as? [String: Any] else { continue }
            let access = (tokenObj["access_token"] as? String) ?? ""
            let refresh = (tokenObj["refresh_token"] as? String) ?? ""
            if !access.isEmpty || !refresh.isEmpty {
                urls.insert(normalized)
            }
        }
        return urls
    }

    public func convertToClaudeMCPConfig(
        _ rawDict: [String: Any],
        oauthServerURLs: Set<String>? = nil
    ) -> [String: Any] {
        var converted = rawDict
        converted.removeValue(forKey: "disabled")

        if let serverUrl = (converted["serverUrl"] as? String) ?? (converted["url"] as? String), !serverUrl.isEmpty {
            let existingType = (converted["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            converted.removeValue(forKey: "serverUrl")
            // Preserve "sse" transport instead of blindly overwriting with "http"
            converted["type"] = (existingType == "sse") ? "sse" : "http"
            converted["url"] = serverUrl

            let headers = (converted["headers"] as? [String: String]) ?? [:]
            if !headers.isEmpty {
                converted["headers"] = headers
            } else {
                converted.removeValue(forKey: "headers")
            }

            let hasStaticAuth = headers.keys.contains { $0.caseInsensitiveCompare("Authorization") == .orderedSame }
            let activeOAuthURLs = oauthServerURLs ?? loadOAuthServerURLs()
            let normalizedURL = Self.normalizeServerURL(serverUrl)
            if !hasStaticAuth && activeOAuthURLs.contains(normalizedURL) {
                converted["headersHelper"] = PathConstants.claudeMCPOAuthHelperScript.path
            } else {
                converted.removeValue(forKey: "headersHelper")
            }
        } else if converted["command"] != nil {
            converted["type"] = "stdio"
            converted.removeValue(forKey: "headersHelper")
        }
        return converted
    }

    public func ensureClaudeEnvironment() {
        let hooksDir = PathConstants.claudeHooksDirectory
        try? fm.createDirectory(at: hooksDir, withIntermediateDirectories: true)

        let helperScript = PathConstants.claudeMCPOAuthHelperScript
        let existingScript = try? String(contentsOf: helperScript, encoding: .utf8)
        if existingScript != Self.mcpOAuthHeadersScriptContent {
            try? Self.mcpOAuthHeadersScriptContent.write(to: helperScript, atomically: true, encoding: .utf8)
        }
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperScript.path)
    }

    public func clearStaleNeedsAuthCache(forServerIds oauthServerIds: Set<String>) {
        guard !oauthServerIds.isEmpty else { return }
        for cacheFile in PathConstants.allClaudeNeedsAuthCacheFiles {
            guard fm.fileExists(atPath: cacheFile.path) else { continue }
            do {
                try FileLock.withFileLock(at: cacheFile) {
                    let data = try Data(contentsOf: cacheFile)
                    guard var dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
                    var changed = false
                    for serverId in oauthServerIds where dict.removeValue(forKey: serverId) != nil {
                        changed = true
                    }
                    guard changed else { return }
                    let updatedData = try JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys, .withoutEscapingSlashes])
                    try PathConstants.writeSecureData(updatedData, to: cacheFile, permissions: 0o600, preserveExistingPermissions: true)
                }
            } catch {
                PersistentLogger.shared.warning("Failed to clear stale needs-auth cache at \(cacheFile.path): \(error.localizedDescription)", category: "sync")
            }
        }
    }

    private func collectEnabledPluginClaudeServers(
        allPlugins: [PluginDefinition],
        enabledPluginIds: Set<String>,
        oauthURLs: Set<String>
    ) -> (servers: [String: [String: Any]], disabledIds: Set<String>, oauthBackedIds: Set<String>) {
        let vaultPluginsDir = PathConstants.vaultPluginsDirectory
        var enabledServers: [String: [String: Any]] = [:]
        var allPluginServerIds: Set<String> = []
        var oauthBackedIds: Set<String> = []

        for plugin in allPlugins where PathConstants.isSafeResourceId(plugin.id) && plugin.id != "agy-manager" {
            let vaultPluginURL = vaultPluginsDir.appendingPathComponent(plugin.id)
            let sourcePluginURL = fm.fileExists(atPath: vaultPluginURL.path)
                ? vaultPluginURL
                : URL(fileURLWithPath: plugin.path)
            let pluginMCPFile = sourcePluginURL.appendingPathComponent("mcp_config.json")
            guard let data = try? Data(contentsOf: pluginMCPFile),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pluginServers = json["mcpServers"] as? [String: [String: Any]] else {
                continue
            }
            for (serverId, rawConfig) in pluginServers where PathConstants.isSafeResourceId(serverId) {
                allPluginServerIds.insert(serverId)
                if enabledPluginIds.contains(plugin.id) {
                    let converted = convertToClaudeMCPConfig(rawConfig, oauthServerURLs: oauthURLs)
                    if converted["headersHelper"] != nil {
                        oauthBackedIds.insert(serverId)
                    }
                    enabledServers[serverId] = converted
                }
            }
        }

        let disabledIds = allPluginServerIds.subtracting(enabledServers.keys)
        return (enabledServers, disabledIds, oauthBackedIds)
    }

    /// Reads currently enabled standalone global server IDs from `~/.gemini/config/mcp_config.json`.
    internal func enabledStandaloneGlobalMCPServerIds() -> Set<String> {
        let canonical = PathConstants.globalMCPConfigFile.resolvingSymlinksInPath()
        guard let data = try? Data(contentsOf: canonical),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = json["mcpServers"] as? [String: [String: Any]] else {
            return []
        }
        var active: Set<String> = []
        for (id, raw) in servers where PathConstants.isSafeResourceId(id) {
            let isDisabled: Bool
            if let b = raw["disabled"] as? Bool {
                isDisabled = b
            } else if let n = raw["disabled"] as? NSNumber {
                isDisabled = n.boolValue
            } else {
                isDisabled = false
            }
            if !isDisabled {
                active.insert(id)
            }
        }
        return active
    }

    public func syncClaudeGlobalConfig(
        servers: [MCPServerDefinition],
        enabledIds: Set<String>
    ) {
        do {
            try performSyncClaudeGlobalConfig(
                servers: servers,
                enabledIds: enabledIds,
                allPlugins: [],
                enabledPluginIds: []
            )
        } catch {
            recordSyncError("syncClaudeGlobalConfig failed: \(error.localizedDescription)")
        }
    }

    private func performSyncClaudeGlobalConfig(
        servers: [MCPServerDefinition],
        enabledIds: Set<String>,
        allPlugins: [PluginDefinition],
        enabledPluginIds: Set<String>
    ) throws {
        let claudeDir = PathConstants.claudeDirectory
        try fm.createDirectory(at: claudeDir, withIntermediateDirectories: true)

        let oauthURLs = loadOAuthServerURLs()
        var oauthBackedIds: Set<String> = []
        var claudeServers: [String: Any] = [:]

        for server in servers where PathConstants.isSafeResourceId(server.id) && enabledIds.contains(server.id) {
            let raw = VaultService.sanitizeMCPConfig(server.config).mapValues { $0.toAny() }
            let converted = convertToClaudeMCPConfig(raw, oauthServerURLs: oauthURLs)
            if converted["headersHelper"] != nil {
                oauthBackedIds.insert(server.id)
            }
            claudeServers[server.id] = converted
        }

        // Merge enabled global plugin-bundled MCPs into the SAME atomic write so ~/.claude.json is never double-written.
        if !allPlugins.isEmpty {
            let pluginResult = collectEnabledPluginClaudeServers(
                allPlugins: allPlugins,
                enabledPluginIds: enabledPluginIds,
                oauthURLs: oauthURLs
            )
            oauthBackedIds.formUnion(pluginResult.oauthBackedIds)
            for (serverId, converted) in pluginResult.servers {
                claudeServers[serverId] = converted
            }
        }

        if !oauthBackedIds.isEmpty {
            ensureClaudeEnvironment()
            clearStaleNeedsAuthCache(forServerIds: oauthBackedIds)
        }

        for configFile in PathConstants.allClaudeConfigFiles {
            let claudeConfigURL = configFile.resolvingSymlinksInPath()
            let writtenData: Data? = try FileLock.withFileLock(at: claudeConfigURL) {
                var rootDict = try Self.loadExistingJSONDictionary(at: claudeConfigURL)

                // Claude Code writes this file constantly, so touch it only when there is a real change.
                guard (rootDict["mcpServers"] as? NSDictionary) != (claudeServers as NSDictionary) else { return nil }
                rootDict["mcpServers"] = claudeServers
                let data = try JSONSerialization.data(withJSONObject: rootDict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                try PathConstants.writeSecureData(data, to: claudeConfigURL, permissions: 0o600, preserveExistingPermissions: true)
                return data
            }
            if let writtenData {
                VaultService.recordClaudeMCPBaseline(for: claudeConfigURL, jsonData: writtenData)
            }
        }
    }

    public func syncClaudeGlobalSkills(allSkills: [SkillDefinition], enabledSkillIds: Set<String>) {
        do {
            try performSyncClaudeGlobalSkills(allSkills: allSkills, enabledSkillIds: enabledSkillIds)
        } catch {
            recordSyncError("syncClaudeGlobalSkills failed: \(error.localizedDescription)")
        }
    }

    private func performSyncClaudeGlobalSkills(allSkills: [SkillDefinition], enabledSkillIds: Set<String>) throws {
        let claudeSkillsDir = PathConstants.claudeGlobalSkillsDirectory
        let vaultSkillsDir = PathConstants.vaultSkillsDirectory
        try fm.createDirectory(at: claudeSkillsDir, withIntermediateDirectories: true)

        var failures: [String] = []

        for skill in allSkills where PathConstants.isSafeResourceId(skill.id) {
            guard skill.id != "synced" && !skill.id.hasPrefix(".") else { continue }
            let targetURL = claudeSkillsDir.appendingPathComponent(skill.id)
            let vaultSkillURL = vaultSkillsDir.appendingPathComponent(skill.id)
            let sourceURL = fm.fileExists(atPath: vaultSkillURL.path)
                ? vaultSkillURL
                : URL(fileURLWithPath: skill.path)

            if enabledSkillIds.contains(skill.id) {
                do {
                    if isSymlink(at: targetURL) {
                        let symlinkDest = try? fm.destinationOfSymbolicLink(atPath: targetURL.path)
                        if symlinkDest != sourceURL.path {
                            try fm.removeItem(at: targetURL)
                            if fm.fileExists(atPath: sourceURL.path) {
                                try fm.createSymbolicLink(at: targetURL, withDestinationURL: sourceURL)
                            }
                        }
                    } else if !fm.fileExists(atPath: targetURL.path), fm.fileExists(atPath: sourceURL.path) {
                        try fm.createSymbolicLink(at: targetURL, withDestinationURL: sourceURL)
                    }
                } catch {
                    failures.append("Enable Claude global skill '\(skill.id)': \(error.localizedDescription)")
                }
            } else {
                do {
                    try disableGlobalSkillEntry(
                        at: targetURL,
                        skillId: skill.id,
                        originTag: "claude",
                        vaultSkillURL: vaultSkillURL,
                        vaultSkillsDir: vaultSkillsDir
                    )
                } catch {
                    failures.append("Disable Claude global skill '\(skill.id)': \(error.localizedDescription)")
                }
            }
        }

        // Prune dangling Vault symlinks in ~/.claude/skills/
        pruneDanglingVaultSymlinks(in: claudeSkillsDir)

        // Propagate shared ~/.claude resources into AntigravityProfiles without ever deleting real directories or files
        let primaryClaudeDir = PathConstants.claudeDirectory
        let profileHomes = PathConstants.antigravityProfileHomes
        if !profileHomes.isEmpty {
            for subDir in ["projects", "plans"] {
                try? fm.createDirectory(at: primaryClaudeDir.appendingPathComponent(subDir, isDirectory: true), withIntermediateDirectories: true)
            }
            for profHome in profileHomes {
                let profClaudeDir = profHome.appendingPathComponent(".claude", isDirectory: true)
                try? fm.createDirectory(at: profClaudeDir, withIntermediateDirectories: true)
                for item in ["skills", "CLAUDE.md", "hooks", "settings.json", "projects", "plans"] {
                    let srcItem = primaryClaudeDir.appendingPathComponent(item)
                    let dstItem = profClaudeDir.appendingPathComponent(item)
                    guard fm.fileExists(atPath: srcItem.path) || isSymlink(at: srcItem) else { continue }
                    if isSymlink(at: dstItem) {
                        if (try? fm.destinationOfSymbolicLink(atPath: dstItem.path)) != srcItem.path {
                            try? fm.removeItem(at: dstItem)
                            try? fm.createSymbolicLink(at: dstItem, withDestinationURL: srcItem)
                        }
                    } else if !fm.fileExists(atPath: dstItem.path) {
                        try? fm.createSymbolicLink(at: dstItem, withDestinationURL: srcItem)
                    }
                }
            }
        }

        if !failures.isEmpty {
            throw SyncEngineError.partialFailure(failures)
        }
    }

    public func syncClaudeGlobalPlugins(allPlugins: [PluginDefinition], enabledPluginIds: Set<String>) {
        do {
            try performSyncClaudeGlobalPlugins(allPlugins: allPlugins, enabledPluginIds: enabledPluginIds)
        } catch {
            recordSyncError("syncClaudeGlobalPlugins failed: \(error.localizedDescription)")
        }
    }

    private func performSyncClaudeGlobalPlugins(allPlugins: [PluginDefinition], enabledPluginIds: Set<String>) throws {
        let claudeSkillsDir = PathConstants.claudeGlobalSkillsDirectory
        let vaultPluginsDir = PathConstants.vaultPluginsDirectory
        try fm.createDirectory(at: claudeSkillsDir, withIntermediateDirectories: true)

        var failures: [String] = []

        for plugin in allPlugins where PathConstants.isSafeResourceId(plugin.id) {
            let vaultPluginURL = vaultPluginsDir.appendingPathComponent(plugin.id)
            let sourcePluginURL = fm.fileExists(atPath: vaultPluginURL.path)
                ? vaultPluginURL
                : URL(fileURLWithPath: plugin.path)

            // 1. Plugin bundled skills -> ~/.claude/skills/ (never overwrite real non-symlink directories)
            // Omit .skipsHiddenFiles so macOS UF_HIDDEN folders are not dropped; filter dot-prefixed entries explicitly.
            let pluginSkillsDir = sourcePluginURL.appendingPathComponent("skills", isDirectory: true)
            if let subSkills = try? fm.contentsOfDirectory(at: pluginSkillsDir, includingPropertiesForKeys: [.isDirectoryKey], options: []) {
                for subSkillURL in subSkills where !subSkillURL.lastPathComponent.hasPrefix(".") {
                    let subSkillId = subSkillURL.lastPathComponent
                    guard PathConstants.isSafeResourceId(subSkillId), subSkillId != "synced" else { continue }
                    let targetURL = claudeSkillsDir.appendingPathComponent(subSkillId)
                    do {
                        if enabledPluginIds.contains(plugin.id) {
                            if isSymlink(at: targetURL) {
                                let symlinkDest = try? fm.destinationOfSymbolicLink(atPath: targetURL.path)
                                if symlinkDest != subSkillURL.path {
                                    try fm.removeItem(at: targetURL)
                                    try fm.createSymbolicLink(at: targetURL, withDestinationURL: subSkillURL)
                                }
                            } else if !fm.fileExists(atPath: targetURL.path) {
                                try fm.createSymbolicLink(at: targetURL, withDestinationURL: subSkillURL)
                            }
                        } else {
                            if let symlinkDest = try? fm.destinationOfSymbolicLink(atPath: targetURL.path),
                               symlinkDest == subSkillURL.path {
                                try fm.removeItem(at: targetURL)
                            }
                        }
                    } catch {
                        failures.append("Sync Claude plugin skill '\(subSkillId)': \(error.localizedDescription)")
                    }
                }
            }
        }

        // 2. Plugin bundled MCP servers -> ~/.claude.json (both add enabled AND remove disabled plugin MCPs).
        // When preceded by syncGlobalConfig, ~/.claude.json already contains the exact merged dictionary so this performs 0 writes.
        let oauthURLs = loadOAuthServerURLs()
        let pluginResult = collectEnabledPluginClaudeServers(
            allPlugins: allPlugins,
            enabledPluginIds: enabledPluginIds,
            oauthURLs: oauthURLs
        )
        let standaloneActiveIds = enabledStandaloneGlobalMCPServerIds()
        let serverIdsToRemove = pluginResult.disabledIds.subtracting(standaloneActiveIds)

        if !pluginResult.oauthBackedIds.isEmpty {
            ensureClaudeEnvironment()
            clearStaleNeedsAuthCache(forServerIds: pluginResult.oauthBackedIds)
        }

        if !pluginResult.servers.isEmpty || !serverIdsToRemove.isEmpty {
            for configFile in PathConstants.allClaudeConfigFiles {
                let claudeConfigURL = configFile.resolvingSymlinksInPath()
                do {
                    let writtenData: Data? = try FileLock.withFileLock(at: claudeConfigURL) {
                        var rootDict = try Self.loadExistingJSONDictionary(at: claudeConfigURL)
                        var claudeServers = (rootDict["mcpServers"] as? [String: Any]) ?? [:]
                        for removedId in serverIdsToRemove {
                            claudeServers.removeValue(forKey: removedId)
                        }
                        for (serverId, converted) in pluginResult.servers {
                            claudeServers[serverId] = converted
                        }
                        guard (rootDict["mcpServers"] as? NSDictionary) != (claudeServers as NSDictionary) else { return nil }
                        rootDict["mcpServers"] = claudeServers
                        let data = try JSONSerialization.data(withJSONObject: rootDict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                        try PathConstants.writeSecureData(data, to: claudeConfigURL, permissions: 0o600, preserveExistingPermissions: true)
                        return data
                    }
                    if let writtenData {
                        VaultService.recordClaudeMCPBaseline(for: claudeConfigURL, jsonData: writtenData)
                    }
                } catch {
                    failures.append("Update Claude config \(claudeConfigURL.lastPathComponent) for plugins: \(error.localizedDescription)")
                }
            }
        }

        // Also remove disabled plugin MCPs from OpenCode if OpenCode is installed
        if !serverIdsToRemove.isEmpty {
            try? removeFromOpenCodeConfig(serverIds: serverIdsToRemove)
        }

        if !failures.isEmpty {
            throw SyncEngineError.partialFailure(failures)
        }
    }
}
