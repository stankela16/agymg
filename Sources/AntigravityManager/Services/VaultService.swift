import Foundation
import Darwin

public struct GlobalSelection: Codable, Sendable, Equatable {
    public var enabledMCPServerIds: Set<String>
    public var enabledSkillIds: Set<String>
    public var enabledPluginIds: Set<String>

    public var isEmpty: Bool {
        enabledMCPServerIds.isEmpty && enabledSkillIds.isEmpty && enabledPluginIds.isEmpty
    }

    public init(
        enabledMCPServerIds: Set<String> = [],
        enabledSkillIds: Set<String> = [],
        enabledPluginIds: Set<String> = []
    ) {
        self.enabledMCPServerIds = enabledMCPServerIds
        self.enabledSkillIds = enabledSkillIds
        self.enabledPluginIds = enabledPluginIds
    }
}

/// What was created or updated outside the Manager and just landed in the Vault.
public struct ExternalAdoption: Sendable {
    public var serverIds: Set<String> = []
    public var skillIds: Set<String> = []
    public var pluginIds: Set<String> = []
    public var projectIds: Set<String> = []

    public var isEmpty: Bool { serverIds.isEmpty && skillIds.isEmpty && pluginIds.isEmpty && projectIds.isEmpty }
}

/// Recorded when a Vault JSON file exists on disk but cannot be decoded.
public struct VaultLoadError: Equatable, Sendable {
    public let domain: String
    public let fileURL: URL
    public let message: String
    public let backupURL: URL?
    public let timestamp: Date

    public init(domain: String, fileURL: URL, message: String, backupURL: URL?, timestamp: Date = Date()) {
        self.domain = domain
        self.fileURL = fileURL
        self.message = message
        self.backupURL = backupURL
        self.timestamp = timestamp
    }
}

public enum VaultPersistenceError: LocalizedError, Sendable {
    case refusedEmptyOverwriteOfCorruptVault(domain: String, fileURL: URL)
    case refusedOverwriteOfCorruptVault(domain: String, fileURL: URL)

    public var errorDescription: String? {
        switch self {
        case .refusedEmptyOverwriteOfCorruptVault(let domain, let fileURL):
            return "Refused to overwrite corrupt Vault file for '\(domain)' at \(fileURL.path) with empty data."
        case .refusedOverwriteOfCorruptVault(let domain, let fileURL):
            return "Refused to overwrite corrupt Vault file for '\(domain)' at \(fileURL.path) until corruption is resolved."
        }
    }
}

public actor VaultService {
    private let fm = FileManager.default

    public private(set) var lastLoadError: VaultLoadError? = nil
    public private(set) var lastWriteError: String? = nil
    public private(set) var corruptDomains: Set<String> = []
    public private(set) var lastDiskWriteDate: Date = .distantPast
    private var preservedCorruptHashes: [String: String] = [:]

    public init() {}

    public func clearLastLoadError() {
        lastLoadError = nil
    }

    private func tightenPermissionsIfNeeded(atPath path: String, mode: mode_t) {
        var st = Darwin.stat()
        guard stat(path, &st) == 0 else { return }
        if (st.st_mode & 0o777) != mode {
            _ = Darwin.chmod(path, mode)
        }
    }

    public func initializeVaultIfNeeded() {
        let vaultDir = PathConstants.vaultDirectory
        if !fm.fileExists(atPath: vaultDir.path) {
            do {
                try fm.createDirectory(at: vaultDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } catch {
                PersistentLogger.shared.error("Failed to create Vault directory: \(error.localizedDescription)", category: "vault")
            }
        }
        tightenPermissionsIfNeeded(atPath: vaultDir.path, mode: 0o700)

        let vaultBackupsDir = PathConstants.vaultBackupsDirectory
        if fm.fileExists(atPath: vaultBackupsDir.path) {
            tightenPermissionsIfNeeded(atPath: vaultBackupsDir.path, mode: 0o700)
        }

        let vaultPluginsDir = PathConstants.vaultPluginsDirectory
        if !fm.fileExists(atPath: vaultPluginsDir.path) {
            try? fm.createDirectory(at: vaultPluginsDir, withIntermediateDirectories: true)
        }

        let vaultSkillsDir = PathConstants.vaultSkillsDirectory
        if !fm.fileExists(atPath: vaultSkillsDir.path) {
            try? fm.createDirectory(at: vaultSkillsDir, withIntermediateDirectories: true)
        }

        // Tighten permissions on pre-existing Vault & global MCP manifests (including backup copies)
        let globalConfigDir = PathConstants.globalConfigDirectory
        for sensitiveFile in [
            PathConstants.vaultMCPFile,
            PathConstants.vaultProjectsFile,
            PathConstants.vaultGlobalConfigFile,
            PathConstants.activeContextFile,
            PathConstants.globalMCPConfigFile,
            globalConfigDir.appendingPathComponent("mcp_config.json.bak"),
            globalConfigDir.appendingPathComponent("mcp_config.json.backup")
        ] {
            let resolved = sensitiveFile.resolvingSymlinksInPath()
            if fm.fileExists(atPath: resolved.path) {
                tightenPermissionsIfNeeded(atPath: resolved.path, mode: 0o600)
            }
        }

        // Bootstrap master MCP from global config and project plugins if vault MCP file doesn't exist yet
        if !fm.fileExists(atPath: PathConstants.vaultMCPFile.path) {
            bootstrapVault()
        }
    }

    private func bootstrapVault() {
        var masterServers: [String: MCPServerDefinition] = [:]
        var initialGlobalServerIds: Set<String> = []
        var initialGlobalSkillIds: Set<String> = []
        var initialGlobalPluginIds: Set<String> = []

        // 1. Read existing global mcp_config.json (preserving Antigravity 2.40 "url" alongside legacy "serverUrl")
        if fm.fileExists(atPath: PathConstants.globalMCPConfigFile.path) {
            do {
                let data = try Data(contentsOf: PathConstants.globalMCPConfigFile)
                if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let servers = json["mcpServers"] as? [String: Any] {
                    for (id, rawValue) in servers where PathConstants.isSafeResourceId(id) {
                        if let rawDict = rawValue as? [String: Any] {
                            let isDisabled = Self.isDisabledFlag(rawDict["disabled"])
                            let cleaned = antigravityConfig(from: rawDict, preserveURLKey: true)
                            masterServers[id] = MCPServerDefinition(id: id, config: cleaned)
                            if !isDisabled {
                                initialGlobalServerIds.insert(id)
                            }
                        }
                    }
                }
            } catch {
                PersistentLogger.shared.error("VaultService bootstrap error reading global config: \(error.localizedDescription)", category: "vault")
            }
        }

        // 2. Bootstrap existing Claude Code MCP servers (~/.claude.json)
        for configFile in PathConstants.allClaudeConfigFiles where fm.fileExists(atPath: configFile.path) {
            let root = readJSONObject(at: configFile)
            for (id, rawDict) in mcpServers(in: root) where PathConstants.isSafeResourceId(id) {
                let converted = antigravityConfig(from: rawDict, preserveURLKey: false)
                if var existing = masterServers[id] {
                    if mergeMissingCredentials(from: converted, into: &existing.config) {
                        masterServers[id] = existing
                    }
                } else {
                    masterServers[id] = MCPServerDefinition(id: id, config: converted)
                }
                initialGlobalServerIds.insert(id)
            }
            if let claudeProjects = root["projects"] as? [String: [String: Any]] {
                for (_, projEntry) in claudeProjects {
                    for (id, rawDict) in mcpServers(in: projEntry) where PathConstants.isSafeResourceId(id) && masterServers[id] == nil {
                        masterServers[id] = MCPServerDefinition(id: id, config: antigravityConfig(from: rawDict, preserveURLKey: false))
                    }
                }
            }
        }

        // 3. Bootstrap existing global skills from Antigravity (~/.gemini/config/skills),
        // Claude Code (~/.claude/skills), and universal ~/.agents/skills
        for skillsDir in [
            PathConstants.globalSkillsDirectory,
            PathConstants.claudeGlobalSkillsDirectory,
            PathConstants.agentsGlobalSkillsDirectory
        ] {
            guard let items = try? fm.contentsOfDirectory(at: skillsDir, includingPropertiesForKeys: [.isDirectoryKey], options: []) else {
                continue
            }
            for item in items where item.lastPathComponent != "synced" && !item.lastPathComponent.hasPrefix(".") {
                let skillId = item.lastPathComponent
                guard PathConstants.isSafeResourceId(skillId) else { continue }
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue else { continue }
                let isLink = (try? fm.destinationOfSymbolicLink(atPath: item.path)) != nil
                let destURL = PathConstants.vaultSkillsDirectory.appendingPathComponent(skillId, isDirectory: true)
                if !isLink {
                    if !fm.fileExists(atPath: destURL.path) {
                        if (try? fm.moveItem(at: item, to: destURL)) != nil {
                            try? fm.createSymbolicLink(at: item, withDestinationURL: destURL)
                        } else if (try? fm.copyItem(at: item, to: destURL)) != nil {
                            try? fm.removeItem(at: item)
                            try? fm.createSymbolicLink(at: item, withDestinationURL: destURL)
                        }
                    } else {
                        let conflictDir = PathConstants.vaultBackupsDirectory
                            .appendingPathComponent("bootstrap-skill-conflicts", isDirectory: true)
                        try? fm.createDirectory(at: conflictDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                        _ = Darwin.chmod(conflictDir.path, 0o700)
                        let originTag = skillsDir.deletingLastPathComponent().lastPathComponent
                        let backupDest = conflictDir.appendingPathComponent("\(originTag)_\(skillId)_\(UUID().uuidString.prefix(8))")
                        if (try? fm.moveItem(at: item, to: backupDest)) != nil {
                            try? fm.createSymbolicLink(at: item, withDestinationURL: destURL)
                        }
                    }
                }
                if fm.fileExists(atPath: destURL.path) || isLink {
                    initialGlobalSkillIds.insert(skillId)
                }
            }
        }

        // 3b. Bootstrap existing global plugins from Antigravity (~/.gemini/config/plugins)
        let marketplaceStates = PluginScannerService.marketplacePluginEnabledStates()
        if let pluginItems = try? fm.contentsOfDirectory(at: PathConstants.globalPluginsDirectory, includingPropertiesForKeys: [.isDirectoryKey], options: []) {
            for item in pluginItems where item.lastPathComponent != "agy-manager" && !item.lastPathComponent.hasPrefix(".") {
                let pluginId = item.lastPathComponent
                guard PathConstants.isSafeResourceId(pluginId) else { continue }
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue else { continue }
                let isLink = (try? fm.destinationOfSymbolicLink(atPath: item.path)) != nil
                let isMarketplace = marketplaceStates[pluginId] != nil
                let destURL = PathConstants.vaultPluginsDirectory.appendingPathComponent(pluginId, isDirectory: true)
                if !isLink {
                    if isMarketplace {
                        if !fm.fileExists(atPath: destURL.path) {
                            try? fm.copyItem(at: item, to: destURL)
                        }
                    } else if !fm.fileExists(atPath: destURL.path) {
                        if (try? fm.moveItem(at: item, to: destURL)) != nil {
                            try? fm.createSymbolicLink(at: item, withDestinationURL: destURL)
                        } else if (try? fm.copyItem(at: item, to: destURL)) != nil {
                            try? fm.removeItem(at: item)
                            try? fm.createSymbolicLink(at: item, withDestinationURL: destURL)
                        }
                    } else {
                        let conflictDir = PathConstants.vaultBackupsDirectory
                            .appendingPathComponent("bootstrap-plugin-conflicts", isDirectory: true)
                        try? fm.createDirectory(at: conflictDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                        _ = Darwin.chmod(conflictDir.path, 0o700)
                        let backupDest = conflictDir.appendingPathComponent("\(pluginId)_\(UUID().uuidString.prefix(8))")
                        if (try? fm.moveItem(at: item, to: backupDest)) != nil {
                            try? fm.createSymbolicLink(at: item, withDestinationURL: destURL)
                        }
                    }
                }
                if fm.fileExists(atPath: destURL.path) || isLink {
                    if marketplaceStates[pluginId] != false {
                        initialGlobalPluginIds.insert(pluginId)
                    }
                }
            }
        }

        // 4. Discover standalone project MCP servers from agy-manager wrappers when authorized
        if ProjectFolderAccessManager.shared.isAuthorized {
            let scanner = ProjectScannerService()
            let authorizedDir = ProjectFolderAccessManager.shared.authorizedDirectoryURL
            let discoveredProjects = scanner.discoverProjects(in: authorizedDir, scanDefaultWhenNil: false)

            for project in discoveredProjects {
                let agyMcpFile = URL(fileURLWithPath: project.path)
                    .appendingPathComponent(".agents/plugins/agy-manager/mcp_config.json")
                if let data = try? Data(contentsOf: agyMcpFile),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let servers = json["mcpServers"] as? [String: Any] {
                    for (id, rawValue) in servers where PathConstants.isSafeResourceId(id) {
                        if let rawDict = rawValue as? [String: Any], masterServers[id] == nil {
                            masterServers[id] = MCPServerDefinition(
                                id: id,
                                config: antigravityConfig(from: rawDict, preserveURLKey: true)
                            )
                        }
                    }
                }
            }

            saveProjects(discoveredProjects)
        }

        saveServers(Array(masterServers.values))

        saveGlobalSelection(GlobalSelection(
            enabledMCPServerIds: initialGlobalServerIds,
            enabledSkillIds: initialGlobalSkillIds,
            enabledPluginIds: initialGlobalPluginIds
        ))
    }

    // MARK: - Corrupt File Preservation & Sanitization

    @discardableResult
    private func preserveCorruptFile(at fileURL: URL, domain: String, error: Error) -> URL? {
        let canonical = fileURL.resolvingSymlinksInPath()
        var backupURL: URL? = nil

        if let rawData = try? Data(contentsOf: canonical) {
            let contentHash = PathConstants.stableShortHash(rawData.base64EncodedString(), length: 16)
            let parentDir = canonical.deletingLastPathComponent()
            let corruptPrefix = "\(canonical.lastPathComponent).corrupt-"

            // Avoid creating duplicate .corrupt-<timestamp> files across repeated read-only loads / CLI runs
            // when an existing .corrupt-* sibling already preserves identical bytes.
            if let siblings = try? fm.contentsOfDirectory(at: parentDir, includingPropertiesForKeys: nil) {
                let matchingBackups = siblings
                    .filter { $0.lastPathComponent.hasPrefix(corruptPrefix) }
                    .sorted { $0.lastPathComponent > $1.lastPathComponent }
                for existing in matchingBackups {
                    if let existingData = try? Data(contentsOf: existing), existingData == rawData {
                        backupURL = existing
                        preservedCorruptHashes[canonical.path] = contentHash
                        break
                    }
                }
            }

            if backupURL == nil && preservedCorruptHashes[canonical.path] != contentHash {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
                let candidate = parentDir
                    .appendingPathComponent("\(corruptPrefix)\(formatter.string(from: Date()))")
                do {
                    try PathConstants.writeSecureData(rawData, to: candidate, permissions: 0o600)
                    backupURL = candidate
                    preservedCorruptHashes[canonical.path] = contentHash
                } catch {
                    PersistentLogger.shared.error("Failed to preserve corrupt \(domain) file at \(candidate.path): \(error.localizedDescription)", category: "vault")
                }
            }
        }

        corruptDomains.insert(domain)
        lastLoadError = VaultLoadError(
            domain: domain,
            fileURL: canonical,
            message: error.localizedDescription,
            backupURL: backupURL
        )
        PersistentLogger.shared.error(
            "Corrupt Vault file for '\(domain)' at \(canonical.path): \(error.localizedDescription)" +
            (backupURL.map { " (preserved at \($0.lastPathComponent))" } ?? ""),
            category: "vault"
        )
        return backupURL
    }

    private func isExistingFileCorrupt<T: Decodable>(at url: URL, as type: T.Type) -> Bool {
        let canonical = url.resolvingSymlinksInPath()
        guard fm.fileExists(atPath: canonical.path) else { return false }
        guard let data = try? Data(contentsOf: canonical) else { return true }
        return (try? JSONDecoder().decode(T.self, from: data)) == nil
    }

    public static func sanitizeMCPConfig(_ config: [String: JSONValue]) -> [String: JSONValue] {
        var cleaned = config
        cleaned.removeValue(forKey: "disabled")
        return cleaned
    }

    private static func isDisabledFlag(_ rawValue: Any?) -> Bool {
        if let boolVal = rawValue as? Bool {
            return boolVal
        }
        if let numVal = rawValue as? NSNumber {
            return numVal.boolValue
        }
        return false
    }

    // MARK: - Servers

    public func loadServers() -> [MCPServerDefinition] {
        let fileURL = PathConstants.vaultMCPFile
        guard fm.fileExists(atPath: fileURL.path) else {
            corruptDomains.remove("servers")
            return []
        }

        do {
            let list: [MCPServerDefinition] = try FileLock.withFileLock(at: fileURL, shared: true) {
                let data = try Data(contentsOf: fileURL)
                return try JSONDecoder().decode([MCPServerDefinition].self, from: data)
            }
            corruptDomains.remove("servers")
            let sanitized = list.map { server -> MCPServerDefinition in
                var copy = server
                copy.config = Self.sanitizeMCPConfig(copy.config)
                return copy
            }
            return sanitized.sorted { $0.id < $1.id }
        } catch {
            preserveCorruptFile(at: fileURL, domain: "servers", error: error)
            return []
        }
    }

    public func loadServersReadOnly() -> [MCPServerDefinition] {
        if fm.fileExists(atPath: PathConstants.vaultMCPFile.path) {
            return loadServers()
        }
        var inMemory: [String: MCPServerDefinition] = [:]
        if fm.fileExists(atPath: PathConstants.globalMCPConfigFile.path),
           let data = try? Data(contentsOf: PathConstants.globalMCPConfigFile),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let servers = json["mcpServers"] as? [String: Any] {
            for (id, rawValue) in servers where PathConstants.isSafeResourceId(id) {
                if let rawDict = rawValue as? [String: Any] {
                    inMemory[id] = MCPServerDefinition(
                        id: id,
                        config: antigravityConfig(from: rawDict, preserveURLKey: true)
                    )
                }
            }
        }
        return inMemory.values.sorted { $0.id < $1.id }
    }

    public func scanAndIngestServers(projects: [ProjectProfile] = []) -> (servers: [MCPServerDefinition], newGlobalIds: Set<String>) {
        var masterServers: [String: MCPServerDefinition] = [:]
        for server in loadServers() {
            masterServers[server.id] = server
        }
        guard !corruptDomains.contains("servers") else {
            return ([], [])
        }

        var newGlobalIds: Set<String> = []
        var didAdd = false

        // 1. Scan global mcp_config.json
        if fm.fileExists(atPath: PathConstants.globalMCPConfigFile.path) {
            if let data = try? Data(contentsOf: PathConstants.globalMCPConfigFile),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let servers = json["mcpServers"] as? [String: Any] {
                for (id, rawValue) in servers where PathConstants.isSafeResourceId(id) {
                    if let rawDict = rawValue as? [String: Any] {
                        let jsonDict = antigravityConfig(from: rawDict, preserveURLKey: true)
                        if var existing = masterServers[id] {
                            if mergeMissingCredentials(from: jsonDict, into: &existing.config) {
                                masterServers[id] = existing
                                didAdd = true
                            }
                        } else {
                            masterServers[id] = MCPServerDefinition(id: id, config: jsonDict)
                            didAdd = true
                            if !Self.isDisabledFlag(rawDict["disabled"]) {
                                newGlobalIds.insert(id)
                            }
                        }
                    }
                }
            }
        }

        // 2. Scan projects (only standalone agy-manager wrappers and direct .agents/mcp_config.json)
        for project in projects {
            let projectURL = URL(fileURLWithPath: project.path)
            let agyMcpFile = projectURL.appendingPathComponent(".agents/plugins/agy-manager/mcp_config.json")
            extractServers(from: agyMcpFile, into: &masterServers, didAdd: &didAdd)

            let directMcpFile = projectURL.appendingPathComponent(".agents/mcp_config.json")
            extractServers(from: directMcpFile, into: &masterServers, didAdd: &didAdd)
        }

        let updatedList = Array(masterServers.values).sorted { $0.id < $1.id }
        if didAdd {
            saveServers(updatedList)
            if !newGlobalIds.isEmpty {
                var selection = loadGlobalSelection()
                if !corruptDomains.contains("global_selection") {
                    selection.enabledMCPServerIds.formUnion(newGlobalIds)
                    saveGlobalSelection(selection)
                }
            }
        }

        return (updatedList, newGlobalIds)
    }

    /// Brings what was added or edited directly in Claude Code or Antigravity into the Vault,
    /// so the next sync spreads it cleanly instead of clobbering user edits.
    public func adoptExternalChanges(
        projects: [ProjectProfile],
        ignoredServerIds: Set<String> = [],
        minimumSkillAge: TimeInterval = 30
    ) -> ExternalAdoption {
        var result = ExternalAdoption()
        var master = Dictionary(uniqueKeysWithValues: loadServers().map { ($0.id, $0) })
        let initialMaster = master
        var selection = loadGlobalSelection()
        let initialSelection = selection
        var updatedProjects = projects

        // Never overwrite a corrupt Vault automatically via background external adoption.
        guard !corruptDomains.contains("servers") && !corruptDomains.contains("global_selection") else {
            PersistentLogger.shared.warning("Skipping external adoption while Vault files have unresolved decode errors.", category: "vault")
            return result
        }
        let projectsFileIsCorrupt = corruptDomains.contains("projects")
            || isExistingFileCorrupt(at: PathConstants.vaultProjectsFile, as: [ProjectProfile].self)

        // A server turned off in Antigravity is still listed in Claude until the sync, so Claude must not revive it.
        let enabledBefore = selection.enabledMCPServerIds
        let vaultMCPMtime = modificationDate(of: PathConstants.vaultMCPFile)
        let agyMCPMtime = modificationDate(of: PathConstants.globalMCPConfigFile)
        var claudeBaselines = Self.loadClaudeMCPBaselines()
        var claudeBaselinesChanged = false

        func addOrUpdateServer(
            _ id: String,
            raw: [String: Any],
            preserveURLKey: Bool,
            sourceMtime: Date?,
            allowUpdate: Bool
        ) {
            guard PathConstants.isSafeResourceId(id) else { return }
            if master[id] == nil {
                master[id] = MCPServerDefinition(id: id, config: antigravityConfig(from: raw, preserveURLKey: preserveURLKey))
                result.serverIds.insert(id)
                return
            }
            guard allowUpdate,
                  let existing = master[id],
                  let sourceMtime,
                  let vaultMCPMtime,
                  sourceMtime > vaultMCPMtime else {
                return
            }

            var incoming = antigravityConfig(from: raw, preserveURLKey: preserveURLKey)
            // Keep existing URL key choice ("url" vs "serverUrl") when adopting from Claude so identical URLs don't cause churn
            if !preserveURLKey,
               existing.config["url"] != nil,
               existing.config["serverUrl"] == nil,
               let movedURL = incoming.removeValue(forKey: "serverUrl") {
                incoming["url"] = movedURL
            }
            // If Claude uses headersHelper, don't erase Vault static headers on external edit adoption
            if raw["headersHelper"] != nil, incoming["headers"] == nil, let existingHeaders = existing.config["headers"] {
                incoming["headers"] = existingHeaders
            }

            if incoming != existing.config {
                var updated = existing
                updated.config = incoming
                master[id] = updated
                result.serverIds.insert(id)
            }
        }

        var updatedFromAntigravityIds: Set<String> = []

        // 1. Antigravity: the Manager writes this file, so toggles and newer edits were made there.
        for (id, raw) in mcpServers(in: readJSONObject(at: PathConstants.globalMCPConfigFile)) where PathConstants.isSafeResourceId(id) && !ignoredServerIds.contains(id) {
            let previousConfig = master[id]?.config
            addOrUpdateServer(id, raw: raw, preserveURLKey: true, sourceMtime: agyMCPMtime, allowUpdate: true)
            if master[id]?.config != previousConfig {
                updatedFromAntigravityIds.insert(id)
            }
            let isEnabled = !Self.isDisabledFlag(raw["disabled"])
            guard isEnabled != selection.enabledMCPServerIds.contains(id) else { continue }
            if isEnabled {
                selection.enabledMCPServerIds.insert(id)
            } else {
                selection.enabledMCPServerIds.remove(id)
            }
            result.serverIds.insert(id)
        }

        // 2. Claude Code: `claude mcp add` writes to user scope, or to the project entry by default.
        // Because Claude Code constantly rewrites `~/.claude.json` for unrelated metadata (numStartups, session stats),
        // whole-file mtime alone cannot distinguish a genuine external MCP edit from a stale entry. Track normalized
        // per-server content hashes in `<vault>/cache/claude_mcp_baseline.json` so unchanged stale entries never
        // revert Master Vault edits.
        for configFile in PathConstants.allClaudeConfigFiles where fm.fileExists(atPath: configFile.path) {
            let claudeMtime = modificationDate(of: configFile)
            let claudeIsNewerThanAgy: Bool = {
                guard let claudeMtime else { return false }
                if let agyMCPMtime { return claudeMtime >= agyMCPMtime }
                return true
            }()
            let root = readJSONObject(at: configFile)
            let baselineKey = SyncEngine.resolveEvenIfMissing(configFile)
            let previousBaseline = claudeBaselines[baselineKey]
            let observedBaseline = Self.buildClaudeFileMCPBaseline(from: root)

            for (id, raw) in mcpServers(in: root) where PathConstants.isSafeResourceId(id) && !ignoredServerIds.contains(id) {
                let currentHash = observedBaseline.global[id]
                let unchangedSinceBaseline = previousBaseline?.global[id] != nil && previousBaseline?.global[id] == currentHash
                let canUpdate = !unchangedSinceBaseline && (claudeIsNewerThanAgy || !updatedFromAntigravityIds.contains(id))
                addOrUpdateServer(id, raw: raw, preserveURLKey: false, sourceMtime: claudeMtime, allowUpdate: canUpdate)
                if !enabledBefore.contains(id), selection.enabledMCPServerIds.insert(id).inserted {
                    result.serverIds.insert(id)
                }
            }

            if !projectsFileIsCorrupt {
                let claudeProjects = root["projects"] as? [String: [String: Any]] ?? [:]
                for index in updatedProjects.indices {
                    let projectPath = updatedProjects[index].path
                    let projectServers = mcpServers(in: claudeProjects[projectPath] ?? [:])
                    for (id, raw) in projectServers where PathConstants.isSafeResourceId(id) && !ignoredServerIds.contains(id) {
                        let currentHash = observedBaseline.projects[projectPath]?[id]
                        let unchangedSinceBaseline = previousBaseline?.projects[projectPath]?[id] != nil
                            && previousBaseline?.projects[projectPath]?[id] == currentHash
                        let canUpdate = !unchangedSinceBaseline && (claudeIsNewerThanAgy || !updatedFromAntigravityIds.contains(id))
                        addOrUpdateServer(id, raw: raw, preserveURLKey: false, sourceMtime: claudeMtime, allowUpdate: canUpdate)
                        if updatedProjects[index].enabledMCPServerIds.insert(id).inserted {
                            result.projectIds.insert(updatedProjects[index].id)
                        }
                    }
                }
            }

            if previousBaseline != observedBaseline {
                claudeBaselines[baselineKey] = observedBaseline
                claudeBaselinesChanged = true
            }
        }

        // 3. Skills created in Claude Code, Antigravity, or ~/.agents/skills move to the Vault.
        let now = Date()
        for directory in [
            PathConstants.claudeGlobalSkillsDirectory,
            PathConstants.globalSkillsDirectory,
            PathConstants.agentsGlobalSkillsDirectory
        ] {
            let items = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for item in items where item.lastPathComponent != "synced" && !item.lastPathComponent.hasPrefix(".") {
                let skillId = item.lastPathComponent
                guard PathConstants.isSafeResourceId(skillId) else { continue }
                let skillFile = item.appendingPathComponent("SKILL.md")
                let vaultURL = PathConstants.vaultSkillsDirectory.appendingPathComponent(skillId)
                guard (try? fm.destinationOfSymbolicLink(atPath: item.path)) == nil,
                      !fm.fileExists(atPath: vaultURL.path),
                      let modified = (try? fm.attributesOfItem(atPath: skillFile.path))?[.modificationDate] as? Date,
                      now.timeIntervalSince(modified) >= minimumSkillAge else { continue }
                try? fm.createDirectory(at: PathConstants.vaultSkillsDirectory, withIntermediateDirectories: true)
                do {
                    try fm.moveItem(at: item, to: vaultURL)
                    if directory == PathConstants.agentsGlobalSkillsDirectory {
                        try? fm.createSymbolicLink(at: item, withDestinationURL: vaultURL)
                    }
                    lastDiskWriteDate = Date()
                    selection.enabledSkillIds.insert(skillId)
                    result.skillIds.insert(skillId)
                } catch {
                    PersistentLogger.shared.error("Failed to adopt skill '\(skillId)' from \(directory.path): \(error.localizedDescription)", category: "vault")
                }
            }
        }

        // 4. Plugins installed in Antigravity (~/.gemini/config/plugins): adopt into Vault and refresh stale Marketplace copies.
        let marketplaceStates = PluginScannerService.marketplacePluginEnabledStates()
        let marketplacePluginIds = Set(marketplaceStates.keys)
        let globalPluginItems = (try? fm.contentsOfDirectory(at: PathConstants.globalPluginsDirectory, includingPropertiesForKeys: [.isDirectoryKey], options: [])) ?? []
        for item in globalPluginItems where item.lastPathComponent != "agy-manager" && !item.lastPathComponent.hasPrefix(".") {
            let pluginId = item.lastPathComponent
            guard PathConstants.isSafeResourceId(pluginId) else { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue else { continue }
            guard (try? fm.destinationOfSymbolicLink(atPath: item.path)) == nil else { continue }

            let vaultURL = PathConstants.vaultPluginsDirectory.appendingPathComponent(pluginId, isDirectory: true)
            let isMarketplace = marketplacePluginIds.contains(pluginId)

            if fm.fileExists(atPath: vaultURL.path) {
                // Refresh Vault copy when Antigravity auto-updates a Marketplace plugin on disk.
                if isMarketplace && shouldRefreshMarketplaceVaultCopy(liveURL: item, vaultURL: vaultURL) {
                    if refreshVaultPluginCopy(from: item, to: vaultURL) {
                        lastDiskWriteDate = Date()
                        result.pluginIds.insert(pluginId)
                    }
                }
                continue
            }

            let manifestURL = item.appendingPathComponent("plugin.json")
            let ageAnchorPath = fm.fileExists(atPath: manifestURL.path) ? manifestURL.path : item.path
            guard let modified = (try? fm.attributesOfItem(atPath: ageAnchorPath))?[.modificationDate] as? Date,
                  now.timeIntervalSince(modified) >= minimumSkillAge else { continue }
            try? fm.createDirectory(at: PathConstants.vaultPluginsDirectory, withIntermediateDirectories: true)

            let adoptedToVault: Bool
            if isMarketplace {
                do {
                    try fm.copyItem(at: item, to: vaultURL)
                    adoptedToVault = true
                } catch {
                    PersistentLogger.shared.error("Failed to copy Marketplace plugin '\(pluginId)' to Vault: \(error.localizedDescription)", category: "vault")
                    adoptedToVault = false
                }
            } else {
                do {
                    try fm.moveItem(at: item, to: vaultURL)
                    adoptedToVault = true
                } catch {
                    PersistentLogger.shared.error("Failed to adopt local plugin '\(pluginId)' to Vault: \(error.localizedDescription)", category: "vault")
                    adoptedToVault = false
                }
            }
            if adoptedToVault {
                lastDiskWriteDate = Date()
                if marketplaceStates[pluginId] != false {
                    selection.enabledPluginIds.insert(pluginId)
                }
                result.pluginIds.insert(pluginId)
            }
        }

        if claudeBaselinesChanged && (fm.fileExists(atPath: PathConstants.vaultDirectory.path) || !result.isEmpty) {
            Self.saveClaudeMCPBaselines(claudeBaselines)
        }

        guard !result.isEmpty else { return result }
        if master != initialMaster {
            saveServers(master.values.sorted { $0.id < $1.id })
        }
        if selection != initialSelection {
            saveGlobalSelection(selection)
        }
        if !result.projectIds.isEmpty && !projectsFileIsCorrupt {
            saveProjects(updatedProjects)
        }
        return result
    }

    private func shouldRefreshMarketplaceVaultCopy(liveURL: URL, vaultURL: URL) -> Bool {
        let liveManifest = PluginScannerService.readPluginManifest(in: liveURL)
        let vaultManifest = PluginScannerService.readPluginManifest(in: vaultURL)
        if let liveVer = (liveManifest?["version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !liveVer.isEmpty {
            let vaultVer = (vaultManifest?["version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if liveVer != vaultVer {
                return true
            }
        }
        let liveLatest = newestModificationDate(in: liveURL)
        let vaultLatest = newestModificationDate(in: vaultURL)
        if let liveLatest, let vaultLatest, liveLatest > vaultLatest {
            return SyncEngine.computeDirectoryFingerprint(at: liveURL) != SyncEngine.computeDirectoryFingerprint(at: vaultURL)
        }
        return false
    }

    private func newestModificationDate(in directory: URL) -> Date? {
        var latest = modificationDate(of: directory)
        if let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                if let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
                    if latest == nil || mtime > latest! {
                        latest = mtime
                    }
                }
            }
        }
        return latest
    }

    private func refreshVaultPluginCopy(from liveURL: URL, to vaultURL: URL) -> Bool {
        let parent = vaultURL.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(".agymg_refresh_\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            try fm.copyItem(at: liveURL, to: staging)
            if fm.fileExists(atPath: vaultURL.path) {
                do {
                    _ = try fm.replaceItemAt(vaultURL, withItemAt: staging, backupItemName: nil, options: [])
                } catch {
                    try fm.removeItem(at: vaultURL)
                    try fm.moveItem(at: staging, to: vaultURL)
                }
            } else {
                try fm.moveItem(at: staging, to: vaultURL)
            }
            PersistentLogger.shared.info("Refreshed Vault copy of Marketplace plugin '\(vaultURL.lastPathComponent)'", category: "vault")
            return true
        } catch {
            try? fm.removeItem(at: staging)
            PersistentLogger.shared.error("Failed to refresh Vault copy for plugin '\(vaultURL.lastPathComponent)': \(error.localizedDescription)", category: "vault")
            return false
        }
    }

    private func modificationDate(of url: URL) -> Date? {
        let resolved = url.resolvingSymlinksInPath()
        return (try? fm.attributesOfItem(atPath: resolved.path))?[.modificationDate] as? Date
    }

    private func readJSONObject(at url: URL) -> [String: Any] {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return json
    }

    private func mcpServers(in container: [String: Any]) -> [String: [String: Any]] {
        container["mcpServers"] as? [String: [String: Any]] ?? [:]
    }

    /// Normalizes raw MCP server dictionaries for Vault storage:
    /// - Strips `"disabled"` (including leaked integer `0`/`1`) and `"headersHelper"`.
    /// - Strips default `"type"` (`"http"`, `"stdio"`), while **preserving `"type": "sse"`**.
    /// - Preserves `"url"` for Antigravity 2.40 Streamable HTTP when `preserveURLKey == true`,
    ///   or maps `"url"` -> `"serverUrl"` when converting from Claude Code (`preserveURLKey == false`).
    private func antigravityConfig(from raw: [String: Any], preserveURLKey: Bool = false) -> [String: JSONValue] {
        Self.normalizeToAntigravityConfig(from: raw, preserveURLKey: preserveURLKey)
    }

    internal static func normalizeToAntigravityConfig(from raw: [String: Any], preserveURLKey: Bool = false) -> [String: JSONValue] {
        var config = raw
        config.removeValue(forKey: "headersHelper")
        config.removeValue(forKey: "disabled")

        if let rawType = config["type"] as? String {
            let lowerType = rawType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lowerType == "http" || lowerType == "stdio" {
                config.removeValue(forKey: "type")
            } else if lowerType == "sse" {
                config["type"] = "sse"
            }
        }

        if !preserveURLKey, config["serverUrl"] == nil, let url = config.removeValue(forKey: "url") {
            config["serverUrl"] = url
        }
        return config.mapValues { JSONValue(any: $0) }
    }

    // MARK: - Claude MCP Baseline Tracking (Prevents Stale Reversion on Unrelated ~/.claude.json Writes)

    private struct ClaudeFileMCPBaseline: Codable, Sendable, Equatable {
        var global: [String: String] = [:]
        var projects: [String: [String: String]] = [:]
    }

    private static var claudeMCPBaselineFile: URL {
        PathConstants.vaultDirectory.appendingPathComponent("cache/claude_mcp_baseline.json")
    }

    internal static func canonicalMCPConfigHash(from raw: [String: Any]) -> String {
        let normalized = normalizeToAntigravityConfig(from: raw, preserveURLKey: false)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(normalized),
              let text = String(data: data, encoding: .utf8) else {
            return ""
        }
        return PathConstants.stableShortHash(text, length: 32)
    }

    private static func buildClaudeFileMCPBaseline(from root: [String: Any]) -> ClaudeFileMCPBaseline {
        var baseline = ClaudeFileMCPBaseline()
        if let globalServers = root["mcpServers"] as? [String: [String: Any]] {
            for (id, raw) in globalServers where PathConstants.isSafeResourceId(id) {
                baseline.global[id] = canonicalMCPConfigHash(from: raw)
            }
        }
        if let projectsDict = root["projects"] as? [String: [String: Any]] {
            for (projPath, entry) in projectsDict {
                guard let projServers = entry["mcpServers"] as? [String: [String: Any]], !projServers.isEmpty else {
                    continue
                }
                var projHashes: [String: String] = [:]
                for (id, raw) in projServers where PathConstants.isSafeResourceId(id) {
                    projHashes[id] = canonicalMCPConfigHash(from: raw)
                }
                if !projHashes.isEmpty {
                    baseline.projects[projPath] = projHashes
                }
            }
        }
        return baseline
    }

    private static func loadClaudeMCPBaselines() -> [String: ClaudeFileMCPBaseline] {
        let fileURL = claudeMCPBaselineFile
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [:] }
        return (try? FileLock.withFileLock(at: fileURL, shared: true) {
            let data = try Data(contentsOf: fileURL)
            return try JSONDecoder().decode([String: ClaudeFileMCPBaseline].self, from: data)
        }) ?? [:]
    }

    private static func saveClaudeMCPBaselines(_ baselines: [String: ClaudeFileMCPBaseline]) {
        let fileURL = claudeMCPBaselineFile
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(baselines) else { return }
        try? FileLock.withFileLock(at: fileURL) {
            try PathConstants.writeSecureData(data, to: fileURL, permissions: 0o600)
        }
    }

    internal static func recordClaudeMCPBaseline(for configURL: URL, jsonData: Data) {
        guard let rootDict = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            return
        }
        recordClaudeMCPBaseline(for: configURL, rootDict: rootDict)
    }

    internal static func recordClaudeMCPBaseline(for configURL: URL, rootDict: [String: Any]) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: PathConstants.vaultDirectory.path) else { return }
        let key = SyncEngine.resolveEvenIfMissing(configURL)
        let snapshot = buildClaudeFileMCPBaseline(from: rootDict)
        let fileURL = claudeMCPBaselineFile
        try? FileLock.withFileLock(at: fileURL) {
            var baselines: [String: ClaudeFileMCPBaseline] = [:]
            if let data = try? Data(contentsOf: fileURL),
               let decoded = try? JSONDecoder().decode([String: ClaudeFileMCPBaseline].self, from: data) {
                baselines = decoded
            }
            guard baselines[key] != snapshot else { return }
            baselines[key] = snapshot
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let encoded = try encoder.encode(baselines)
            try PathConstants.writeSecureData(encoded, to: fileURL, permissions: 0o600)
        }
    }

    internal static func snapshotCurrentClaudeMCPBaselines() {
        let fm = FileManager.default
        let existingConfigs = PathConstants.allClaudeConfigFiles.filter { fm.fileExists(atPath: $0.path) }
        guard !existingConfigs.isEmpty else { return }
        let fileURL = claudeMCPBaselineFile
        try? FileLock.withFileLock(at: fileURL) {
            var baselines: [String: ClaudeFileMCPBaseline] = [:]
            if let data = try? Data(contentsOf: fileURL),
               let decoded = try? JSONDecoder().decode([String: ClaudeFileMCPBaseline].self, from: data) {
                baselines = decoded
            }
            var changed = false
            for configFile in existingConfigs {
                guard let data = try? Data(contentsOf: configFile),
                      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    continue
                }
                let key = SyncEngine.resolveEvenIfMissing(configFile)
                let snapshot = buildClaudeFileMCPBaseline(from: root)
                if baselines[key] != snapshot {
                    baselines[key] = snapshot
                    changed = true
                }
            }
            guard changed else { return }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let encoded = try encoder.encode(baselines)
            try PathConstants.writeSecureData(encoded, to: fileURL, permissions: 0o600)
        }
    }

    private func extractServers(from fileURL: URL, into masterServers: inout [String: MCPServerDefinition], didAdd: inout Bool) {
        guard let data = try? Data(contentsOf: fileURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = json["mcpServers"] as? [String: Any] else {
            return
        }
        for (id, rawValue) in servers where PathConstants.isSafeResourceId(id) {
            if let rawDict = rawValue as? [String: Any] {
                let jsonDict = antigravityConfig(from: rawDict, preserveURLKey: true)
                if var existing = masterServers[id] {
                    if mergeMissingCredentials(from: jsonDict, into: &existing.config) {
                        masterServers[id] = existing
                        didAdd = true
                    }
                } else {
                    masterServers[id] = MCPServerDefinition(id: id, config: jsonDict)
                    didAdd = true
                }
            }
        }
    }

    private func mergeMissingCredentials(from source: [String: JSONValue], into target: inout [String: JSONValue]) -> Bool {
        var anyChanged = false
        let isRemote = (target["serverUrl"]?.stringValue ?? target["url"]?.stringValue) != nil
        let isStdio = target["command"]?.stringValue != nil
        let allowedKeys = (isRemote ? ["headers"] : []) + (isStdio ? ["env"] : [])

        for dictKey in allowedKeys {
            guard let srcObj = source[dictKey]?.objectValue, !srcObj.isEmpty else { continue }
            var dstObj = target[dictKey]?.objectValue ?? [:]
            var keyChanged = false
            for (k, v) in srcObj {
                if let strVal = v.stringValue, !strVal.isEmpty {
                    let existingVal = dstObj[k]?.stringValue ?? ""
                    if existingVal.isEmpty {
                        dstObj[k] = v
                        keyChanged = true
                    }
                }
            }
            if keyChanged {
                target[dictKey] = .object(dstObj)
                anyChanged = true
            }
        }
        return anyChanged
    }

    private func ensureVaultDirectoryPermissions() throws {
        let vaultDir = PathConstants.vaultDirectory
        if !fm.fileExists(atPath: vaultDir.path) {
            try fm.createDirectory(at: vaultDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        tightenPermissionsIfNeeded(atPath: vaultDir.path, mode: 0o700)
    }

    public func saveServers(_ servers: [MCPServerDefinition]) {
        do {
            try saveServersThrowing(servers, allowEmptyOverwrite: false)
        } catch {
            lastWriteError = error.localizedDescription
            PersistentLogger.shared.error("VaultService error saving servers: \(error.localizedDescription)", category: "vault")
        }
    }

    public func saveServersThrowing(_ servers: [MCPServerDefinition], allowEmptyOverwrite: Bool = false) throws {
        let fileURL = PathConstants.vaultMCPFile
        let sanitized = servers.map { server -> MCPServerDefinition in
            var copy = server
            copy.config = Self.sanitizeMCPConfig(copy.config)
            return copy
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(sanitized)

        try ensureVaultDirectoryPermissions()
        try FileLock.withFileLock(at: fileURL) {
            if !allowEmptyOverwrite && (corruptDomains.contains("servers") || isExistingFileCorrupt(at: fileURL, as: [MCPServerDefinition].self)) {
                throw sanitized.isEmpty
                    ? VaultPersistenceError.refusedEmptyOverwriteOfCorruptVault(domain: "servers", fileURL: fileURL)
                    : VaultPersistenceError.refusedOverwriteOfCorruptVault(domain: "servers", fileURL: fileURL)
            }
            try PathConstants.writeSecureData(data, to: fileURL, permissions: 0o600)
        }
        corruptDomains.remove("servers")
        lastWriteError = nil
        lastDiskWriteDate = Date()
        Self.snapshotCurrentClaudeMCPBaselines()
    }

    // MARK: - Projects

    public func loadProjects() -> [ProjectProfile] {
        guard ProjectFolderAccessManager.shared.isAuthorized else {
            return []
        }
        let scanner = ProjectScannerService()
        let authorizedDir = ProjectFolderAccessManager.shared.authorizedDirectoryURL
        let discovered = scanner.discoverProjects(in: authorizedDir, scanDefaultWhenNil: false)

        let fileURL = PathConstants.vaultProjectsFile
        guard fm.fileExists(atPath: fileURL.path) else {
            corruptDomains.remove("projects")
            saveProjects(discovered)
            return discovered
        }

        let savedList: [ProjectProfile]
        do {
            savedList = try FileLock.withFileLock(at: fileURL, shared: true) {
                let data = try Data(contentsOf: fileURL)
                return try JSONDecoder().decode([ProjectProfile].self, from: data)
            }
            corruptDomains.remove("projects")
        } catch {
            // Preserve the corrupt projects.json and DO NOT overwrite it with discovered defaults!
            preserveCorruptFile(at: fileURL, domain: "projects", error: error)
            return discovered
        }

        var mergedByCanonicalPath: [String: ProjectProfile] = [:]
        let projectMarkers = [".git", "Package.swift", "package.json", "pyproject.toml", "Cargo.toml", "go.mod"]
        for saved in savedList {
            if isArchivedOrExcludedProject(saved, rootPrefix: authorizedDir?.path) {
                continue
            }
            if fm.fileExists(atPath: saved.path) {
                let leaf = URL(fileURLWithPath: saved.path).lastPathComponent
                if ProjectScannerService.isIgnoredFolderName(leaf) {
                    let savedURL = URL(fileURLWithPath: saved.path, isDirectory: true)
                    let hasMarker = projectMarkers.contains { fm.fileExists(atPath: savedURL.appendingPathComponent($0).path) }
                    if !hasMarker {
                        continue
                    }
                }
                var present = saved
                present.isMissingOnDisk = false
                let canonicalKey = URL(fileURLWithPath: saved.path).resolvingSymlinksInPath().path
                mergedByCanonicalPath[canonicalKey] = present
            } else {
                // Temporarily missing / unmounted project folder: keep in projects.json with isMissingOnDisk = true.
                var missing = saved
                missing.isMissingOnDisk = true
                let canonicalKey = SyncEngine.resolveEvenIfMissing(URL(fileURLWithPath: saved.path))
                mergedByCanonicalPath[canonicalKey] = missing
            }
        }

        for disc in discovered {
            let canonicalKey = URL(fileURLWithPath: disc.path).resolvingSymlinksInPath().path
            if let existing = mergedByCanonicalPath[canonicalKey] {
                var updated = existing
                updated.isMissingOnDisk = false
                updated.enabledMCPServerIds.formUnion(disc.enabledMCPServerIds)
                updated.enabledSkillIds.formUnion(disc.enabledSkillIds)
                updated.enabledPluginIds.formUnion(managedOnlyDiscoveredPluginIds(from: disc))
                mergedByCanonicalPath[canonicalKey] = updated
            } else {
                mergedByCanonicalPath[canonicalKey] = disc
            }
        }

        let result = Array(mergedByCanonicalPath.values).sorted(by: ProjectProfile.persistedSortComparator)
        let persistedChanged = savedList.count != result.count ||
            zip(savedList, result).contains { !$0.persistedEquals($1) }
        if persistedChanged {
            saveProjects(result)
        }
        return result
    }

    public func saveProjects(_ projects: [ProjectProfile]) {
        do {
            try saveProjectsThrowing(projects, allowEmptyOverwrite: false)
        } catch {
            lastWriteError = error.localizedDescription
            PersistentLogger.shared.error("VaultService error saving projects: \(error.localizedDescription)", category: "vault")
        }
    }

    public func saveProjectsThrowing(_ projects: [ProjectProfile], allowEmptyOverwrite: Bool = false) throws {
        let fileURL = PathConstants.vaultProjectsFile
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(projects)

        try ensureVaultDirectoryPermissions()
        try FileLock.withFileLock(at: fileURL) {
            if !allowEmptyOverwrite && (corruptDomains.contains("projects") || isExistingFileCorrupt(at: fileURL, as: [ProjectProfile].self)) {
                throw projects.isEmpty
                    ? VaultPersistenceError.refusedEmptyOverwriteOfCorruptVault(domain: "projects", fileURL: fileURL)
                    : VaultPersistenceError.refusedOverwriteOfCorruptVault(domain: "projects", fileURL: fileURL)
            }
            try PathConstants.writeSecureData(data, to: fileURL, permissions: 0o600)
        }
        corruptDomains.remove("projects")
        lastWriteError = nil
        lastDiskWriteDate = Date()
    }

    // MARK: - Global Selection

    public func loadGlobalSelection() -> GlobalSelection {
        let fileURL = PathConstants.vaultGlobalConfigFile
        guard fm.fileExists(atPath: fileURL.path) else {
            corruptDomains.remove("global_selection")
            return GlobalSelection()
        }

        do {
            let selection: GlobalSelection = try FileLock.withFileLock(at: fileURL, shared: true) {
                let data = try Data(contentsOf: fileURL)
                return try JSONDecoder().decode(GlobalSelection.self, from: data)
            }
            corruptDomains.remove("global_selection")
            return selection
        } catch {
            preserveCorruptFile(at: fileURL, domain: "global_selection", error: error)
            return GlobalSelection()
        }
    }

    public func saveGlobalSelection(_ selection: GlobalSelection) {
        do {
            try saveGlobalSelectionThrowing(selection, allowEmptyOverwrite: false)
        } catch {
            lastWriteError = error.localizedDescription
            PersistentLogger.shared.error("VaultService error saving global selection: \(error.localizedDescription)", category: "vault")
        }
    }

    public func saveGlobalSelectionThrowing(_ selection: GlobalSelection, allowEmptyOverwrite: Bool = false) throws {
        let fileURL = PathConstants.vaultGlobalConfigFile
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(selection)

        try ensureVaultDirectoryPermissions()
        try FileLock.withFileLock(at: fileURL) {
            if !allowEmptyOverwrite && (corruptDomains.contains("global_selection") || isExistingFileCorrupt(at: fileURL, as: GlobalSelection.self)) {
                throw selection.isEmpty
                    ? VaultPersistenceError.refusedEmptyOverwriteOfCorruptVault(domain: "global_selection", fileURL: fileURL)
                    : VaultPersistenceError.refusedOverwriteOfCorruptVault(domain: "global_selection", fileURL: fileURL)
            }
            try PathConstants.writeSecureData(data, to: fileURL, permissions: 0o600)
        }
        corruptDomains.remove("global_selection")
        lastWriteError = nil
        lastDiskWriteDate = Date()
    }

    // MARK: - Deletions

    public func deleteServer(id: String) {
        guard PathConstants.isSafeResourceId(id) else { return }
        var servers = loadServers()
        guard !corruptDomains.contains("servers") else { return }
        servers.removeAll { $0.id == id }
        saveServers(servers)
    }

    public func deleteSkill(id: String) {
        guard PathConstants.isSafeResourceId(id) else { return }
        let vaultSkillURL = PathConstants.vaultSkillsDirectory.appendingPathComponent(id)
        if fm.fileExists(atPath: vaultSkillURL.path) {
            do {
                try fm.removeItem(at: vaultSkillURL)
                lastDiskWriteDate = Date()
            } catch {
                PersistentLogger.shared.error("Failed to delete vault skill '\(id)': \(error.localizedDescription)", category: "vault")
            }
        }
    }

    public func deletePlugin(id: String) {
        guard PathConstants.isSafeResourceId(id) else { return }
        let vaultPluginURL = PathConstants.vaultPluginsDirectory.appendingPathComponent(id)
        if fm.fileExists(atPath: vaultPluginURL.path) {
            do {
                try fm.removeItem(at: vaultPluginURL)
                lastDiskWriteDate = Date()
            } catch {
                PersistentLogger.shared.error("Failed to delete vault plugin '\(id)': \(error.localizedDescription)", category: "vault")
            }
        }
    }

    // MARK: - Non-TCC / Unconditional Project Loading

    public func loadSavedProjectsWithoutTCC(allowingCWD cwd: String? = nil) -> [ProjectProfile] {
        var discovered: [ProjectProfile] = []
        if PathConstants.isRunningUnderTests || PathConstants.hasEnvironmentOverride || PathConstants.customProjectsDirectory != nil {
            let scanner = ProjectScannerService()
            discovered = scanner.discoverProjects(in: PathConstants.defaultProjectsDirectory)
        }

        let fileURL = PathConstants.vaultProjectsFile
        guard fm.fileExists(atPath: fileURL.path) else {
            return discovered
        }

        let savedList: [ProjectProfile]
        do {
            savedList = try FileLock.withFileLock(at: fileURL, shared: true) {
                let data = try Data(contentsOf: fileURL)
                return try JSONDecoder().decode([ProjectProfile].self, from: data)
            }
        } catch {
            preserveCorruptFile(at: fileURL, domain: "projects", error: error)
            return discovered
        }

        let normalizedCWD = cwd.map { URL(fileURLWithPath: $0).standardizedFileURL.path }

        func canSafelyStat(_ path: String) -> Bool {
            if !PathConstants.isTCCProtectedPath(path) {
                return true
            }
            guard let normalizedCWD else { return false }
            let stdPath = URL(fileURLWithPath: path).standardizedFileURL.path
            return normalizedCWD == stdPath || normalizedCWD.hasPrefix("\(stdPath)/")
        }

        var mergedByCanonicalPath: [String: ProjectProfile] = [:]
        for saved in savedList {
            if isArchivedOrExcludedProject(saved) {
                continue
            }
            if canSafelyStat(saved.path) {
                if fm.fileExists(atPath: saved.path) {
                    var present = saved
                    present.isMissingOnDisk = false
                    let key = URL(fileURLWithPath: saved.path).resolvingSymlinksInPath().path
                    mergedByCanonicalPath[key] = present
                } else {
                    var missing = saved
                    missing.isMissingOnDisk = true
                    let key = SyncEngine.resolveEvenIfMissing(URL(fileURLWithPath: saved.path))
                    mergedByCanonicalPath[key] = missing
                }
            } else {
                let key = URL(fileURLWithPath: saved.path).standardizedFileURL.path
                mergedByCanonicalPath[key] = saved
            }
        }

        for disc in discovered {
            let key = URL(fileURLWithPath: disc.path).resolvingSymlinksInPath().path
            if var existing = mergedByCanonicalPath[key] {
                existing.isMissingOnDisk = false
                existing.enabledMCPServerIds.formUnion(disc.enabledMCPServerIds)
                existing.enabledSkillIds.formUnion(disc.enabledSkillIds)
                existing.enabledPluginIds.formUnion(managedOnlyDiscoveredPluginIds(from: disc))
                mergedByCanonicalPath[key] = existing
            } else {
                mergedByCanonicalPath[key] = disc
            }
        }

        return Array(mergedByCanonicalPath.values).sorted(by: ProjectProfile.persistedSortComparator)
    }

    public func loadSavedProjectsUnconditional() -> [ProjectProfile] {
        let scanner = ProjectScannerService()
        let defaultDir = PathConstants.defaultProjectsDirectory
        let shouldScanDefault = PathConstants.isRunningUnderTests
            || PathConstants.hasEnvironmentOverride
            || PathConstants.customProjectsDirectory != nil
            || !PathConstants.isTCCProtectedPath(defaultDir.path)
            || ProjectFolderAccessManager.shared.isAuthorized
        let scanRoot = ProjectFolderAccessManager.shared.authorizedDirectoryURL ?? defaultDir
        let discovered = shouldScanDefault ? scanner.discoverProjects(in: scanRoot, scanDefaultWhenNil: false) : []

        let fileURL = PathConstants.vaultProjectsFile
        guard fm.fileExists(atPath: fileURL.path) else {
            return discovered
        }

        let savedList: [ProjectProfile]
        do {
            savedList = try FileLock.withFileLock(at: fileURL, shared: true) {
                let data = try Data(contentsOf: fileURL)
                return try JSONDecoder().decode([ProjectProfile].self, from: data)
            }
        } catch {
            preserveCorruptFile(at: fileURL, domain: "projects", error: error)
            return discovered
        }

        var mergedByCanonicalPath: [String: ProjectProfile] = [:]
        for saved in savedList {
            if isArchivedOrExcludedProject(saved, rootPrefix: scanRoot.path) {
                continue
            }
            if !PathConstants.isTCCProtectedPath(saved.path) || ProjectFolderAccessManager.shared.isAuthorized {
                if fm.fileExists(atPath: saved.path) {
                    var present = saved
                    present.isMissingOnDisk = false
                    let key = URL(fileURLWithPath: saved.path).resolvingSymlinksInPath().path
                    mergedByCanonicalPath[key] = present
                } else {
                    var missing = saved
                    missing.isMissingOnDisk = true
                    let key = SyncEngine.resolveEvenIfMissing(URL(fileURLWithPath: saved.path))
                    mergedByCanonicalPath[key] = missing
                }
            } else {
                let key = URL(fileURLWithPath: saved.path).standardizedFileURL.path
                mergedByCanonicalPath[key] = saved
            }
        }

        for disc in discovered {
            let key = URL(fileURLWithPath: disc.path).resolvingSymlinksInPath().path
            if var existing = mergedByCanonicalPath[key] {
                existing.isMissingOnDisk = false
                existing.enabledMCPServerIds.formUnion(disc.enabledMCPServerIds)
                existing.enabledSkillIds.formUnion(disc.enabledSkillIds)
                existing.enabledPluginIds.formUnion(managedOnlyDiscoveredPluginIds(from: disc))
                mergedByCanonicalPath[key] = existing
            } else {
                mergedByCanonicalPath[key] = disc
            }
        }

        return Array(mergedByCanonicalPath.values).sorted(by: ProjectProfile.persistedSortComparator)
    }

    /// For an already-saved project in `projects.json`, only merge discovered plugin IDs that are
    /// agymg-managed copies, symlinks, or Vault-manifest entries—preventing disabled repo-committed
    /// physical `.agents/plugins/<id>` folders from resurrecting into `enabledPluginIds` on reload.
    private func managedOnlyDiscoveredPluginIds(from disc: ProjectProfile) -> Set<String> {
        let projectURL = URL(fileURLWithPath: disc.path)
        let pluginsDir = projectURL.appendingPathComponent(".agents/plugins", isDirectory: true)
        let vaultManifestIds = SyncEngine.readVaultManifestPluginIds(at: projectURL)
        return disc.enabledPluginIds.filter { pluginId in
            if vaultManifestIds.contains(pluginId) {
                return true
            }
            let pluginURL = pluginsDir.appendingPathComponent(pluginId)
            let isLink = (try? fm.destinationOfSymbolicLink(atPath: pluginURL.path)) != nil
            return isLink || SyncEngine.isManagedCopy(at: pluginURL)
        }
    }

    private func isArchivedOrExcludedProject(_ saved: ProjectProfile, rootPrefix: String? = nil) -> Bool {
        if ProjectScannerService.isInsideIgnoredContainer(saved.path, rootPrefix: rootPrefix) {
            return true
        }
        let lowerName = saved.name.lowercased()
        return lowerName.contains("_archive") || lowerName.contains("_backups")
    }

    // MARK: - Active Context

    public func saveActiveContext(_ context: ActiveWorkspaceContext) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(context)
            try ensureVaultDirectoryPermissions()
            try FileLock.withFileLock(at: PathConstants.activeContextFile) {
                try PathConstants.writeSecureData(data, to: PathConstants.activeContextFile, permissions: 0o600)
            }
        } catch {
            lastWriteError = error.localizedDescription
            PersistentLogger.shared.error("VaultService error saving active context: \(error.localizedDescription)", category: "vault")
        }
    }

    public func loadActiveContext() -> ActiveWorkspaceContext? {
        let fileURL = PathConstants.activeContextFile
        guard fm.fileExists(atPath: fileURL.path) else {
            return nil
        }
        do {
            return try FileLock.withFileLock(at: fileURL, shared: true) {
                let data = try Data(contentsOf: fileURL)
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                return try decoder.decode(ActiveWorkspaceContext.self, from: data)
            }
        } catch {
            PersistentLogger.shared.warning("VaultService failed to decode active_context.json: \(error.localizedDescription)", category: "vault")
            return nil
        }
    }
}
