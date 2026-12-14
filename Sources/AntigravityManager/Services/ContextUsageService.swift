import Foundation
import Darwin

/// Read-only background actor that computes Context Footprint (skill frontmatter / full sizes,
/// MCP tool schema sizes, plugin bundles) and 30-day Observation Window usage counts from local
/// Antigravity and Claude Code transcripts using a single-pass streaming UTF-8 parser and a
/// disk-persisted incremental mtime+size cache.
public actor ContextUsageService {
    public struct Configuration: Sendable {
        public let claudeProjectsRoot: URL?
        public let antigravityBrainRoots: [URL]
        public let antigravityMCPSchemaRoots: [URL]
        public let observationWindowDays: Int
        public let cacheFileURL: URL?

        public init(
            claudeProjectsRoot: URL?,
            antigravityBrainRoots: [URL],
            antigravityMCPSchemaRoots: [URL],
            observationWindowDays: Int = 30,
            cacheFileURL: URL? = nil
        ) {
            self.claudeProjectsRoot = claudeProjectsRoot
            self.antigravityBrainRoots = antigravityBrainRoots
            self.antigravityMCPSchemaRoots = antigravityMCPSchemaRoots
            self.observationWindowDays = observationWindowDays
            self.cacheFileURL = cacheFileURL
        }

        public static func liveDefault() -> Configuration {
            if PathConstants.isRunningUnderTests {
                return Configuration(
                    claudeProjectsRoot: nil,
                    antigravityBrainRoots: [],
                    antigravityMCPSchemaRoots: [],
                    observationWindowDays: 30,
                    cacheFileURL: nil
                )
            }

            let effectiveHome = PathConstants.effectiveHomeDirectory
            let geminiDir = PathConstants.geminiDirectory
            let fm = FileManager.default

            var brainRoots: [URL] = []
            var schemaRoots: [URL] = []
            var seenBrainPaths: Set<String> = []
            var seenSchemaPaths: Set<String> = []

            func appendIfExists(_ url: URL, to list: inout [URL], seen: inout Set<String>) {
                guard fm.fileExists(atPath: url.path) else { return }
                let canonical = url.resolvingSymlinksInPath().path
                if seen.insert(canonical).inserted {
                    list.append(url)
                }
            }

            let defaultAgy = geminiDir.appendingPathComponent("antigravity", isDirectory: true)
            appendIfExists(defaultAgy.appendingPathComponent("brain", isDirectory: true), to: &brainRoots, seen: &seenBrainPaths)
            appendIfExists(defaultAgy.appendingPathComponent("mcp", isDirectory: true), to: &schemaRoots, seen: &seenSchemaPaths)

            let profilesRoot = effectiveHome.appendingPathComponent("AntigravityProfiles", isDirectory: true)
            if let profileDirs = try? fm.contentsOfDirectory(
                at: profilesRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                for dir in profileDirs {
                    let agy = dir.appendingPathComponent("home/.gemini/antigravity", isDirectory: true)
                    appendIfExists(agy.appendingPathComponent("brain", isDirectory: true), to: &brainRoots, seen: &seenBrainPaths)
                    appendIfExists(agy.appendingPathComponent("mcp", isDirectory: true), to: &schemaRoots, seen: &seenSchemaPaths)
                }
            }

            let claudeProjects = effectiveHome.appendingPathComponent(".claude/projects", isDirectory: true)
            let cacheURL = PathConstants.vaultDirectory.appendingPathComponent("cache/usage_index.json")

            return Configuration(
                claudeProjectsRoot: fm.fileExists(atPath: claudeProjects.path) ? claudeProjects : nil,
                antigravityBrainRoots: brainRoots,
                antigravityMCPSchemaRoots: schemaRoots,
                observationWindowDays: 30,
                cacheFileURL: cacheURL
            )
        }
    }

    public struct CacheStats: Sendable, Equatable {
        public let cachedEntryCount: Int
        public let lastCacheHits: Int
        public let lastParsedFiles: Int
    }

    private enum TranscriptSourceKind: String, Codable {
        case claude
        case antigravity
    }

    private struct CachedTranscriptEntry: Codable {
        let sourceKind: TranscriptSourceKind
        let modificationTimestampMs: Int64
        let fileSize: Int64
        let explicitMCPCounts: [String: Int]
        let eagerMCPCallCounts: [String: Int]
        let skillCounts: [String: Int]
        let claudeEncodedFolder: String?
        let observedPaths: [String]
    }

    private struct UsageIndexDiskPayload: Codable {
        let version: Int
        let entries: [String: CachedTranscriptEntry]
    }

    private static let diskCacheVersion = 2
    private static let streamChunkSize = 65_536
    private static let maxSingleLineBytes = 8 * 1024 * 1024
    private static let maxObservedPathsPerFile = 256

    private let configuration: Configuration
    private var transcriptCache: [String: CachedTranscriptEntry] = [:]
    private var hasLoadedDiskCache = false
    private var lastCacheHits = 0
    private var lastParsedFiles = 0

    public init(configuration: Configuration = .liveDefault()) {
        self.configuration = configuration
    }

    public func cacheStats() -> CacheStats {
        CacheStats(
            cachedEntryCount: transcriptCache.count,
            lastCacheHits: lastCacheHits,
            lastParsedFiles: lastParsedFiles
        )
    }

    public func computeSnapshot(
        servers: [MCPServerDefinition],
        skills: [SkillDefinition],
        projects: [ProjectProfile],
        plugins: [PluginDefinition] = [],
        now: Date = Date()
    ) -> ContextUsageSnapshot {
        loadDiskCacheIfNeeded()

        let skillFootprints = computeSkillFootprints(skills: skills)
        var mcpFootprints = computeMCPFootprints(servers: servers)
        let pluginMetadata = computePluginMetadata(plugins: plugins, mcpFootprints: &mcpFootprints)

        let cutoffDate = now.addingTimeInterval(-TimeInterval(configuration.observationWindowDays) * 86_400)
        let usage = scanTranscripts(
            servers: servers,
            projects: projects,
            pluginMetadata: pluginMetadata,
            cutoffDate: cutoffDate
        )

        return ContextUsageSnapshot(
            mcpFootprints: mcpFootprints,
            skillFootprints: skillFootprints,
            mcpUsage: usage.mcpUsage,
            skillUsage: usage.skillUsage,
            scannedSessionsCount: usage.sessionCount,
            lastUpdated: now,
            pluginFootprints: pluginMetadata.footprints,
            pluginUsage: usage.pluginUsage,
            pluginBundledMCPIds: pluginMetadata.bundledMCPIdsByPlugin
        )
    }

    // MARK: - Disk Cache Persistence

    private func loadDiskCacheIfNeeded() {
        guard !hasLoadedDiskCache else { return }
        hasLoadedDiskCache = true
        guard let cacheURL = configuration.cacheFileURL,
              let data = try? Data(contentsOf: cacheURL),
              let payload = try? JSONDecoder().decode(UsageIndexDiskPayload.self, from: data),
              payload.version == Self.diskCacheVersion else {
            return
        }
        transcriptCache = payload.entries
    }

    private func saveDiskCacheIfConfigured() {
        guard let cacheURL = configuration.cacheFileURL else { return }
        let payload = UsageIndexDiskPayload(version: Self.diskCacheVersion, entries: transcriptCache)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(payload) else { return }
        try? PathConstants.writeSecureData(data, to: cacheURL, permissions: 0o600)
    }

    // MARK: - Context Footprint

    private struct PluginFootprintMetadata {
        let footprints: [String: ResourceFootprint]
        let bundledMCPIdsByPlugin: [String: [String]]
        let bundledSkillIdsByPlugin: [String: [String]]
        /// Maps "<pluginId>_<serverId>" -> (pluginId, serverId)
        let prefixedServerMap: [String: (pluginId: String, serverId: String)]
        let allBundledMCPIds: Set<String>
    }

    private func computeSkillFootprints(skills: [SkillDefinition]) -> [String: ResourceFootprint] {
        var result: [String: ResourceFootprint] = [:]
        for skill in skills {
            result[skill.id] = footprintForSkill(
                at: URL(fileURLWithPath: skill.path),
                fallbackName: skill.name,
                fallbackDescription: skill.description
            )
        }
        return result
    }

    private func footprintForSkill(
        at skillDir: URL,
        fallbackName: String,
        fallbackDescription: String
    ) -> ResourceFootprint {
        let skillFile = skillDir.appendingPathComponent("SKILL.md")
        guard let content = try? String(contentsOf: skillFile, encoding: .utf8) else {
            let fallbackChars = fallbackName.count + fallbackDescription.count + 40
            let tok = max(1, fallbackChars / 4)
            return ResourceFootprint(
                antigravityStartupTokens: tok,
                claudeStartupTokens: tok,
                onDemandTokens: tok,
                toolCount: 0,
                claudeDeferredStartupTokens: tok
            )
        }

        let frontmatterChars = extractFrontmatterLength(from: content)
        let startupChars = frontmatterChars + skillFile.path.count + 20
        let startupTokens = max(1, startupChars / 4)
        let fullTokens = max(startupTokens, content.utf8.count / 4)

        return ResourceFootprint(
            antigravityStartupTokens: startupTokens,
            claudeStartupTokens: startupTokens,
            onDemandTokens: fullTokens,
            toolCount: 0,
            claudeDeferredStartupTokens: startupTokens
        )
    }

    private func extractFrontmatterLength(from content: String) -> Int {
        guard content.hasPrefix("---") else {
            return min(content.count, 320)
        }
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count > 2 else { return min(content.count, 320) }
        var total = 0
        for line in lines.dropFirst() {
            if line.trimmingCharacters(in: .whitespaces) == "---" {
                return total
            }
            total += line.utf8.count + 1
        }
        return min(content.count, 320)
    }

    private func computeMCPFootprints(servers: [MCPServerDefinition]) -> [String: ResourceFootprint] {
        var result: [String: ResourceFootprint] = [:]
        for server in servers {
            result[server.id] = mcpFootprintFromSchemas(
                candidateDirectoryNames: [server.id, "agy-manager_\(server.id)"]
            )
        }
        return result
    }

    private func mcpFootprintFromSchemas(candidateDirectoryNames: [String]) -> ResourceFootprint {
        let fm = FileManager.default
        var bestToolCount = 0
        var bestSchemaBytes = 0

        for root in configuration.antigravityMCPSchemaRoots {
            for dirName in candidateDirectoryNames {
                let serverDir = root.appendingPathComponent(dirName, isDirectory: true)
                guard let files = try? fm.contentsOfDirectory(
                    at: serverDir,
                    includingPropertiesForKeys: [.fileSizeKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }

                let jsonFiles = files.filter { $0.pathExtension.lowercased() == "json" }
                if jsonFiles.count > bestToolCount {
                    bestToolCount = jsonFiles.count
                    bestSchemaBytes = jsonFiles.reduce(0) { acc, file in
                        let sz = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                        return acc + sz
                    }
                }
            }
        }

        if bestToolCount > 0 {
            // Antigravity loads tool declarations toward its 100-tool ceiling (~6 tok/tool);
            // Claude Code eagerly loads full JSON schemas below the auto-defer threshold and switches
            // to lightweight Tool Search stubs (~12 tok/tool) above it.
            let agyStartup = max(12, bestToolCount * 6 + 10)
            let ccEager = max(agyStartup, bestSchemaBytes / 4)
            let ccDeferred = max(12, bestToolCount * 12 + 10)
            return ResourceFootprint(
                antigravityStartupTokens: agyStartup,
                claudeStartupTokens: ccEager,
                onDemandTokens: ccEager,
                toolCount: bestToolCount,
                claudeDeferredStartupTokens: ccDeferred
            )
        } else {
            return ResourceFootprint(
                antigravityStartupTokens: 45,
                claudeStartupTokens: 1_500,
                onDemandTokens: 1_500,
                toolCount: 0,
                claudeDeferredStartupTokens: 75
            )
        }
    }

    private func computePluginMetadata(
        plugins: [PluginDefinition],
        mcpFootprints: inout [String: ResourceFootprint]
    ) -> PluginFootprintMetadata {
        let fm = FileManager.default
        let vaultPluginsDir = PathConstants.vaultPluginsDirectory

        var footprints: [String: ResourceFootprint] = [:]
        var bundledMCPIdsByPlugin: [String: [String]] = [:]
        var bundledSkillIdsByPlugin: [String: [String]] = [:]
        var prefixedServerMap: [String: (pluginId: String, serverId: String)] = [:]
        var allBundledMCPIds: Set<String> = []

        for plugin in plugins where PathConstants.isSafeResourceId(plugin.id) && plugin.id != "agy-manager" {
            let vaultPluginURL = vaultPluginsDir.appendingPathComponent(plugin.id, isDirectory: true)
            let sourcePluginURL = fm.fileExists(atPath: vaultPluginURL.path)
                ? vaultPluginURL
                : URL(fileURLWithPath: plugin.path, isDirectory: true)

            let bundledMCPIds = PluginScannerService.bundledMCPServerIds(inPluginDirectory: sourcePluginURL).sorted()
            bundledMCPIdsByPlugin[plugin.id] = bundledMCPIds
            allBundledMCPIds.formUnion(bundledMCPIds)

            var agyTotal = 0
            var ccEagerTotal = 0
            var ccDeferredTotal = 0
            var onDemandTotal = 0
            var toolTotal = 0

            for serverId in bundledMCPIds {
                prefixedServerMap["\(plugin.id)_\(serverId)"] = (plugin.id, serverId)
                let fp = mcpFootprintFromSchemas(
                    candidateDirectoryNames: ["\(plugin.id)_\(serverId)", serverId, "agy-manager_\(serverId)"]
                )
                if mcpFootprints[serverId] == nil || (mcpFootprints[serverId]?.toolCount == 0 && fp.toolCount > 0) {
                    mcpFootprints[serverId] = fp
                }
                agyTotal += fp.antigravityStartupTokens
                ccEagerTotal += fp.claudeStartupTokens
                ccDeferredTotal += fp.claudeDeferredStartupTokens
                onDemandTotal += fp.onDemandTokens
                toolTotal += fp.toolCount
            }

            var bundledSkillIds: [String] = []
            let skillsDir = sourcePluginURL.appendingPathComponent("skills", isDirectory: true)
            if let subDirs = try? fm.contentsOfDirectory(
                at: skillsDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                for subDir in subDirs {
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: subDir.path, isDirectory: &isDir), isDir.boolValue else { continue }
                    let skillId = subDir.lastPathComponent
                    guard PathConstants.isSafeResourceId(skillId) else { continue }
                    bundledSkillIds.append(skillId)
                    let fp = footprintForSkill(at: subDir, fallbackName: skillId, fallbackDescription: "")
                    agyTotal += fp.antigravityStartupTokens
                    ccEagerTotal += fp.claudeStartupTokens
                    ccDeferredTotal += fp.claudeDeferredStartupTokens
                    onDemandTotal += fp.onDemandTokens
                }
            }
            bundledSkillIdsByPlugin[plugin.id] = bundledSkillIds.sorted()

            footprints[plugin.id] = ResourceFootprint(
                antigravityStartupTokens: agyTotal,
                claudeStartupTokens: ccEagerTotal,
                onDemandTokens: onDemandTotal,
                toolCount: toolTotal,
                claudeDeferredStartupTokens: ccDeferredTotal
            )
        }

        return PluginFootprintMetadata(
            footprints: footprints,
            bundledMCPIdsByPlugin: bundledMCPIdsByPlugin,
            bundledSkillIdsByPlugin: bundledSkillIdsByPlugin,
            prefixedServerMap: prefixedServerMap,
            allBundledMCPIds: allBundledMCPIds
        )
    }

    // MARK: - Local Transcript Usage Scanning

    private struct UsageAggregation {
        let mcpUsage: [String: ResourceUsageStats]
        let skillUsage: [String: ResourceUsageStats]
        let pluginUsage: [String: ResourceUsageStats]
        let sessionCount: Int
    }

    private struct ProjectMatcher {
        let id: String
        let normalizedPaths: [String]
        let claudeEncodedFolders: Set<String>
    }

    private func scanTranscripts(
        servers: [MCPServerDefinition],
        projects: [ProjectProfile],
        pluginMetadata: PluginFootprintMetadata,
        cutoffDate: Date
    ) -> UsageAggregation {
        let fm = FileManager.default
        let cutoffMs = Self.timestampMs(cutoffDate)

        let projectMatchers = projects.map { Self.makeProjectMatcher(for: $0) }
        var knownServerIds = Set(servers.map(\.id))
        knownServerIds.formUnion(pluginMetadata.allBundledMCPIds)
        let sortedKnownServerIds = knownServerIds.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs < rhs
        }
        let sortedPluginPrefixes = pluginMetadata.prefixedServerMap.keys.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs < rhs
        }
        let sortedPluginIds = pluginMetadata.bundledMCPIdsByPlugin.keys.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs < rhs
        }

        var mcpTotals: [String: Int] = [:]
        var mcpByProject: [String: [String: Int]] = [:]
        var mcpLastUsed: [String: Date] = [:]

        var skillTotals: [String: Int] = [:]
        var skillByProject: [String: [String: Int]] = [:]
        var skillLastUsed: [String: Date] = [:]

        var sessionCount = 0
        var seenFilePaths = Set<String>()
        var cacheHits = 0
        var parsedFiles = 0
        var cacheDirty = false

        func recordMCP(_ serverId: String, count: Int, date: Date, projectIds: [String]) {
            guard !serverId.isEmpty, count > 0 else { return }
            mcpTotals[serverId, default: 0] += count
            if let existing = mcpLastUsed[serverId] {
                if date > existing { mcpLastUsed[serverId] = date }
            } else {
                mcpLastUsed[serverId] = date
            }
            for projectId in projectIds {
                mcpByProject[serverId, default: [:]][projectId, default: 0] += count
            }
        }

        func merge(entry: CachedTranscriptEntry) {
            let entryDate = Date(timeIntervalSince1970: TimeInterval(entry.modificationTimestampMs) / 1_000.0)
            let matchedProjectIds = Self.matchProjectIds(for: entry, matchers: projectMatchers)

            for (rawServerId, count) in entry.explicitMCPCounts {
                let resolvedId = Self.resolveExplicitMCPServerId(
                    rawServerId,
                    knownServerIds: knownServerIds,
                    prefixedServerMap: pluginMetadata.prefixedServerMap
                )
                recordMCP(resolvedId, count: count, date: entryDate, projectIds: matchedProjectIds)
            }

            for (rawEagerSuffix, count) in entry.eagerMCPCallCounts {
                let resolvedId = Self.resolveEagerMCPServerId(
                    rawSuffix: rawEagerSuffix,
                    sortedKnownServerIds: sortedKnownServerIds,
                    sortedPluginPrefixes: sortedPluginPrefixes,
                    prefixedServerMap: pluginMetadata.prefixedServerMap,
                    sortedPluginIds: sortedPluginIds
                )
                recordMCP(resolvedId, count: count, date: entryDate, projectIds: matchedProjectIds)
            }

            for (skillId, count) in entry.skillCounts where count > 0 {
                skillTotals[skillId, default: 0] += count
                if let existing = skillLastUsed[skillId] {
                    if entryDate > existing { skillLastUsed[skillId] = entryDate }
                } else {
                    skillLastUsed[skillId] = entryDate
                }
                for projectId in matchedProjectIds {
                    skillByProject[skillId, default: [:]][projectId, default: 0] += count
                }
            }
        }

        // 1. Claude Code sessions (~/.claude/projects/<encoded-path>/*.jsonl and nested subagents/*.jsonl)
        if let claudeRoot = configuration.claudeProjectsRoot,
           let projDirs = try? fm.contentsOfDirectory(
               at: claudeRoot,
               includingPropertiesForKeys: [.isDirectoryKey],
               options: [.skipsHiddenFiles]
           ) {
            for projDir in projDirs {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: projDir.path, isDirectory: &isDir), isDir.boolValue else { continue }
                let encodedFolderName = projDir.lastPathComponent.lowercased()

                guard let enumerator = fm.enumerator(
                    at: projDir,
                    includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }

                for case let fileURL as URL in enumerator where fileURL.pathExtension == "jsonl" {
                    guard let vals = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
                          vals.isRegularFile == true,
                          let mtime = vals.contentModificationDate else { continue }
                    let mtimeMs = Self.timestampMs(mtime)
                    guard mtimeMs >= cutoffMs else { continue }

                    let size = Int64(vals.fileSize ?? 0)
                    let pathKey = fileURL.path
                    seenFilePaths.insert(pathKey)
                    sessionCount += 1

                    if let cached = transcriptCache[pathKey],
                       cached.modificationTimestampMs == mtimeMs,
                       cached.fileSize == size {
                        cacheHits += 1
                        merge(entry: cached)
                        continue
                    }

                    parsedFiles += 1
                    cacheDirty = true
                    let parsed = parseClaudeTranscriptStreaming(
                        at: fileURL,
                        mtimeMs: mtimeMs,
                        fileSize: size,
                        encodedFolderName: encodedFolderName
                    )
                    transcriptCache[pathKey] = parsed
                    merge(entry: parsed)
                }
            }
        }

        // 2. Antigravity transcripts (<brain>/<conversation-id>/.system_generated/logs/transcript.jsonl)
        for brainRoot in configuration.antigravityBrainRoots {
            guard let convDirs = try? fm.contentsOfDirectory(
                at: brainRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for convDir in convDirs {
                let primaryURL = convDir.appendingPathComponent(".system_generated/logs/transcript.jsonl")
                let fallbackURL = convDir.appendingPathComponent("transcript.jsonl")
                let transcriptURL: URL
                if fm.fileExists(atPath: primaryURL.path) {
                    transcriptURL = primaryURL
                } else if fm.fileExists(atPath: fallbackURL.path) {
                    transcriptURL = fallbackURL
                } else {
                    continue
                }

                guard let vals = try? transcriptURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                      let mtime = vals.contentModificationDate else { continue }
                let mtimeMs = Self.timestampMs(mtime)
                guard mtimeMs >= cutoffMs else { continue }

                let size = Int64(vals.fileSize ?? 0)
                let pathKey = transcriptURL.path
                seenFilePaths.insert(pathKey)
                sessionCount += 1

                if let cached = transcriptCache[pathKey],
                   cached.modificationTimestampMs == mtimeMs,
                   cached.fileSize == size {
                    cacheHits += 1
                    merge(entry: cached)
                    continue
                }

                parsedFiles += 1
                cacheDirty = true
                let parsed = parseAntigravityTranscriptStreaming(
                    at: transcriptURL,
                    mtimeMs: mtimeMs,
                    fileSize: size
                )
                transcriptCache[pathKey] = parsed
                merge(entry: parsed)
            }
        }

        // Evict stale cache entries for deleted or aged-out files
        let previousCount = transcriptCache.count
        if previousCount > seenFilePaths.count {
            transcriptCache = transcriptCache.filter { seenFilePaths.contains($0.key) }
            if transcriptCache.count != previousCount {
                cacheDirty = true
            }
        }

        lastCacheHits = cacheHits
        lastParsedFiles = parsedFiles
        if cacheDirty {
            saveDiskCacheIfConfigured()
        }

        var mcpUsage: [String: ResourceUsageStats] = [:]
        for (id, total) in mcpTotals {
            mcpUsage[id] = ResourceUsageStats(
                totalCalls30d: total,
                callsByProjectId: mcpByProject[id] ?? [:],
                lastUsedDate: mcpLastUsed[id]
            )
        }

        var skillUsage: [String: ResourceUsageStats] = [:]
        for (id, total) in skillTotals {
            skillUsage[id] = ResourceUsageStats(
                totalCalls30d: total,
                callsByProjectId: skillByProject[id] ?? [:],
                lastUsedDate: skillLastUsed[id]
            )
        }

        var pluginUsage: [String: ResourceUsageStats] = [:]
        for (pluginId, bundledMCPIds) in pluginMetadata.bundledMCPIdsByPlugin {
            let bundledSkillIds = pluginMetadata.bundledSkillIdsByPlugin[pluginId] ?? []
            var totalCalls = 0
            var byProject: [String: Int] = [:]
            var latestDate: Date?

            var seenServerIds = Set<String>()
            for serverId in bundledMCPIds {
                seenServerIds.insert(serverId)
                seenServerIds.insert("\(pluginId)_\(serverId)")
            }
            for serverId in seenServerIds {
                if let stats = mcpUsage[serverId] {
                    totalCalls += stats.totalCalls30d
                    for (projId, count) in stats.callsByProjectId {
                        byProject[projId, default: 0] += count
                    }
                    if let d = stats.lastUsedDate {
                        if let existing = latestDate {
                            if d > existing { latestDate = d }
                        } else {
                            latestDate = d
                        }
                    }
                }
            }
            for skillId in bundledSkillIds {
                if let stats = skillUsage[skillId] {
                    totalCalls += stats.totalCalls30d
                    for (projId, count) in stats.callsByProjectId {
                        byProject[projId, default: 0] += count
                    }
                    if let d = stats.lastUsedDate {
                        if let existing = latestDate {
                            if d > existing { latestDate = d }
                        } else {
                            latestDate = d
                        }
                    }
                }
            }

            if totalCalls > 0 {
                pluginUsage[pluginId] = ResourceUsageStats(
                    totalCalls30d: totalCalls,
                    callsByProjectId: byProject,
                    lastUsedDate: latestDate
                )
            }
        }

        return UsageAggregation(
            mcpUsage: mcpUsage,
            skillUsage: skillUsage,
            pluginUsage: pluginUsage,
            sessionCount: sessionCount
        )
    }

    // MARK: - Single-Pass Streaming UTF-8 Parsers

    private static let bytesMCPDoubleUnderscore: [UInt8] = Array("mcp__".utf8)
    private static let bytesSkillQuoted: [UInt8] = Array("\"Skill\"".utf8)
    private static let bytesSkillLowerKey: [UInt8] = Array("\"skill\"".utf8)
    private static let bytesCwdKey: [UInt8] = Array("\"cwd\"".utf8)
    private static let bytesToolCallsKey: [UInt8] = Array("\"tool_calls\"".utf8)
    private static let bytesToolUseValue: [UInt8] = Array("\"tool_use\"".utf8)
    private static let bytesServerNameKey: [UInt8] = Array("ServerName".utf8)
    private static let bytesEagerMCPPrefix: [UInt8] = Array("\"mcp_".utf8)
    private static let bytesSkillMd: [UInt8] = Array("SKILL.md".utf8)
    private static let bytesSystemMessage: [UInt8] = Array("\"SYSTEM_MESSAGE\"".utf8)

    private static let skillReadToolNames: Set<String> = [
        "read_file",
        "view_file",
        "view_file_outline",
        "read",
        "read_skill",
        "load_skill",
        "skill"
    ]

    private static let pathScanRoots: [[UInt8]] = [
        Array("/Users/".utf8),
        Array("/Volumes/".utf8),
        Array("/tmp/".utf8),
        Array("/private/".utf8),
        Array("/var/".utf8),
        Array("/opt/".utf8),
        Array("/home/".utf8),
        Array("/Developer/".utf8),
        Array("/Projects/".utf8),
        Array("/workspace/".utf8),
        Array("\\/Users\\/".utf8),
        Array("\\/Volumes\\/".utf8),
        Array("\\/tmp\\/".utf8),
        Array("\\/private\\/".utf8),
        Array("\\/var\\/".utf8)
    ]

    private func streamLines(at url: URL, handler: (UnsafeBufferPointer<UInt8>) -> Void) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }

        var buffer = Data()
        buffer.reserveCapacity(Self.streamChunkSize * 2)
        let newline: UInt8 = 0x0A

        while true {
            let chunk: Data
            do {
                guard let readData = try handle.read(upToCount: Self.streamChunkSize), !readData.isEmpty else {
                    if !buffer.isEmpty {
                        buffer.withUnsafeBytes { raw in
                            handler(raw.bindMemory(to: UInt8.self))
                        }
                    }
                    break
                }
                chunk = readData
            } catch {
                break
            }

            buffer.append(chunk)

            var consumedUpTo = 0
            buffer.withUnsafeBytes { raw in
                let bytes = raw.bindMemory(to: UInt8.self)
                let count = bytes.count
                var lineStart = 0
                while lineStart < count {
                    if let nlPtr = memchr(bytes.baseAddress!.advanced(by: lineStart), Int32(newline), count - lineStart) {
                        let nlIdx = bytes.baseAddress!.distance(to: nlPtr.assumingMemoryBound(to: UInt8.self))
                        let lineLen = nlIdx - lineStart
                        if lineLen > 0 {
                            let sub = UnsafeBufferPointer(start: bytes.baseAddress!.advanced(by: lineStart), count: lineLen)
                            handler(sub)
                        }
                        lineStart = nlIdx + 1
                        consumedUpTo = lineStart
                    } else {
                        break
                    }
                }
            }

            if consumedUpTo > 0 {
                if consumedUpTo >= buffer.count {
                    buffer.removeAll(keepingCapacity: true)
                } else {
                    buffer.removeSubrange(0..<consumedUpTo)
                }
            }

            if buffer.count > Self.maxSingleLineBytes {
                buffer.removeAll(keepingCapacity: true)
            }
        }
    }

    private func parseClaudeTranscriptStreaming(
        at url: URL,
        mtimeMs: Int64,
        fileSize: Int64,
        encodedFolderName: String
    ) -> CachedTranscriptEntry {
        var explicitMCPCounts: [String: Int] = [:]
        var skillCounts: [String: Int] = [:]
        var observedPathSet = Set<String>()

        streamLines(at: url) { line in
            // 1. Extract cwd for exact project attribution
            if observedPathSet.count < 8, Self.containsBytes(line, Self.bytesCwdKey) {
                for cwd in Self.extractJSONStringValues(afterKey: Self.bytesCwdKey, in: line) {
                    if let norm = Self.normalizeExtractedPath(cwd) {
                        observedPathSet.insert(norm)
                    }
                }
            }

            // 2. Claude MCP calls ("name": "mcp__<server>__<tool>")
            if Self.containsBytes(line, Self.bytesMCPDoubleUnderscore) {
                for server in Self.extractClaudeMCPServerIds(in: line) {
                    explicitMCPCounts[server, default: 0] += 1
                }
            }

            // 3. Claude Skill tool invocations
            if Self.containsBytes(line, Self.bytesSkillQuoted),
               Self.containsBytes(line, Self.bytesSkillLowerKey) {
                for skill in Self.extractJSONStringValues(afterKey: Self.bytesSkillLowerKey, in: line) {
                    if Self.isValidIdentifier(skill) {
                        skillCounts[skill, default: 0] += 1
                    }
                }
            } else if Self.containsBytes(line, Self.bytesSkillMd),
                      Self.containsBytes(line, Self.bytesToolUseValue) {
                Self.extractSkillReadsFromClaudeLine(line, into: &skillCounts)
            }
        }

        return CachedTranscriptEntry(
            sourceKind: .claude,
            modificationTimestampMs: mtimeMs,
            fileSize: fileSize,
            explicitMCPCounts: explicitMCPCounts,
            eagerMCPCallCounts: [:],
            skillCounts: skillCounts,
            claudeEncodedFolder: encodedFolderName,
            observedPaths: observedPathSet.sorted()
        )
    }

    private func parseAntigravityTranscriptStreaming(
        at url: URL,
        mtimeMs: Int64,
        fileSize: Int64
    ) -> CachedTranscriptEntry {
        var explicitMCPCounts: [String: Int] = [:]
        var eagerMCPCallCounts: [String: Int] = [:]
        var skillCounts: [String: Int] = [:]
        var observedPathSet = Set<String>()

        streamLines(at: url) { line in
            // 1. Extract observed directory paths in a single byte scan without allocating full lowercased strings
            if observedPathSet.count < Self.maxObservedPathsPerFile {
                Self.extractObservedPaths(from: line, into: &observedPathSet, limit: Self.maxObservedPathsPerFile)
                if Self.containsBytes(line, Self.bytesCwdKey) {
                    for cwd in Self.extractJSONStringValues(afterKey: Self.bytesCwdKey, in: line) {
                        if let norm = Self.normalizeExtractedPath(cwd) {
                            observedPathSet.insert(norm)
                        }
                    }
                }
            }

            // Skip SYSTEM_MESSAGE lines for MCP/Skill invocation counts so <skills> listings are never counted
            let isSystemMessage = Self.containsBytes(line, Self.bytesSystemMessage)
            if isSystemMessage {
                return
            }

            let hasServerName = Self.containsBytes(line, Self.bytesServerNameKey)
            let hasEagerMCP = Self.containsBytes(line, Self.bytesEagerMCPPrefix)
            let hasSkillMd = Self.containsBytes(line, Self.bytesSkillMd)
            guard hasServerName || hasEagerMCP || hasSkillMd else { return }

            if Self.containsBytes(line, Self.bytesToolCallsKey) {
                if Self.parseAntigravityToolCallsJSON(
                    line: line,
                    explicitMCPCounts: &explicitMCPCounts,
                    eagerMCPCallCounts: &eagerMCPCallCounts,
                    skillCounts: &skillCounts
                ) {
                    return
                }
            }

            // Fallback for lines without a tool_calls array (e.g. tool_use or compact test lines)
            if hasServerName {
                for server in Self.extractAntigravityServerNames(in: line) {
                    explicitMCPCounts[server, default: 0] += 1
                }
            }
            if hasEagerMCP {
                for suffix in Self.extractEagerMCPToolSuffixes(in: line) {
                    eagerMCPCallCounts[suffix, default: 0] += 1
                }
            }
            if hasSkillMd && Self.containsBytes(line, Self.bytesToolUseValue) {
                Self.extractSkillReadsFromClaudeLine(line, into: &skillCounts)
            }
        }

        return CachedTranscriptEntry(
            sourceKind: .antigravity,
            modificationTimestampMs: mtimeMs,
            fileSize: fileSize,
            explicitMCPCounts: explicitMCPCounts,
            eagerMCPCallCounts: eagerMCPCallCounts,
            skillCounts: skillCounts,
            claudeEncodedFolder: nil,
            observedPaths: observedPathSet.sorted()
        )
    }

    private static func parseAntigravityToolCallsJSON(
        line: UnsafeBufferPointer<UInt8>,
        explicitMCPCounts: inout [String: Int],
        eagerMCPCallCounts: inout [String: Int],
        skillCounts: inout [String: Int]
    ) -> Bool {
        guard let base = line.baseAddress, line.count > 2 else { return false }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let toolCalls = obj["tool_calls"] as? [[String: Any]] else {
            return false
        }

        for tc in toolCalls {
            let rawToolName = (tc["name"] as? String) ?? ""
            let lowerToolName = rawToolName.lowercased()
            let args = (tc["args"] as? [String: Any]) ?? (tc["arguments"] as? [String: Any])

            if rawToolName == "call_mcp_tool" || (args?["ServerName"] != nil && lowerToolName != "run_command") {
                if let rawServer = args?["ServerName"] as? String {
                    let cleaned = unwrapQuotedJSONString(rawServer)
                    if isValidIdentifier(cleaned) {
                        explicitMCPCounts[cleaned, default: 0] += 1
                    }
                }
            } else if rawToolName.hasPrefix("mcp_") {
                let suffix = String(rawToolName.dropFirst(4))
                if !suffix.isEmpty {
                    eagerMCPCallCounts[suffix, default: 0] += 1
                }
            } else if skillReadToolNames.contains(lowerToolName), let args {
                for (_, value) in args {
                    guard let str = value as? String, str.contains("SKILL.md") else { continue }
                    let cleaned = unwrapQuotedJSONString(str)
                    if let skillId = extractSkillId(fromPathString: cleaned) {
                        skillCounts[skillId, default: 0] += 1
                    }
                }
            }
        }
        return true
    }

    private static func extractSkillReadsFromClaudeLine(
        _ line: UnsafeBufferPointer<UInt8>,
        into skillCounts: inout [String: Int]
    ) {
        guard let base = line.baseAddress, line.count > 2 else { return }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

        func inspectToolUse(_ dict: [String: Any]) {
            guard (dict["type"] as? String) == "tool_use",
                  let name = dict["name"] as? String,
                  skillReadToolNames.contains(name.lowercased()),
                  let input = dict["input"] as? [String: Any] else { return }
            for (_, value) in input {
                guard let str = value as? String, str.contains("SKILL.md") else { continue }
                if let skillId = extractSkillId(fromPathString: unwrapQuotedJSONString(str)) {
                    skillCounts[skillId, default: 0] += 1
                }
            }
        }

        inspectToolUse(obj)
        if let message = obj["message"] as? [String: Any],
           let content = message["content"] as? [[String: Any]] {
            for block in content {
                inspectToolUse(block)
            }
        }
    }

    // MARK: - Low-Level ASCII Byte Scanners

    @inline(__always)
    private static func containsBytes(_ haystack: UnsafeBufferPointer<UInt8>, _ needle: [UInt8]) -> Bool {
        findBytes(haystack, needle, from: 0) != nil
    }

    @inline(__always)
    private static func findBytes(_ haystack: UnsafeBufferPointer<UInt8>, _ needle: [UInt8], from start: Int) -> Int? {
        let count = haystack.count
        let nCount = needle.count
        guard nCount > 0, start >= 0, start + nCount <= count, let hBase = haystack.baseAddress else {
            return nil
        }
        return needle.withUnsafeBufferPointer { nBuf -> Int? in
            guard let nBase = nBuf.baseAddress else { return nil }
            guard let found = memmem(hBase.advanced(by: start), count - start, nBase, nCount) else {
                return nil
            }
            return hBase.distance(to: found.assumingMemoryBound(to: UInt8.self))
        }
    }

    private static func extractClaudeMCPServerIds(in line: UnsafeBufferPointer<UInt8>) -> [String] {
        var results: [String] = []
        var offset = 0
        let count = line.count
        while let idx = findBytes(line, bytesMCPDoubleUnderscore, from: offset) {
            let idStart = idx + bytesMCPDoubleUnderscore.count
            offset = idStart
            // Ensure this is preceded by a quote (part of "name": "mcp__...")
            guard idx > 0, line[idx - 1] == 0x22, isPrecededByNameKey(line, quoteIndex: idx - 1) else {
                continue
            }
            var end = idStart
            while end < count {
                let b = line[end]
                if b == 0x5F, end + 1 < count, line[end + 1] == 0x5F {
                    break
                }
                if !isIdentifierByte(b) {
                    end = idStart
                    break
                }
                end += 1
            }
            if end > idStart, end + 1 < count, line[end] == 0x5F, line[end + 1] == 0x5F {
                let server = asciiString(line, start: idStart, end: end)
                if !server.isEmpty {
                    results.append(server)
                }
                offset = end + 2
            }
        }
        return results
    }

    private static func extractEagerMCPToolSuffixes(in line: UnsafeBufferPointer<UInt8>) -> [String] {
        var results: [String] = []
        var offset = 0
        let count = line.count
        while let idx = findBytes(line, bytesEagerMCPPrefix, from: offset) {
            let suffixStart = idx + bytesEagerMCPPrefix.count
            offset = suffixStart
            guard isPrecededByNameKey(line, quoteIndex: idx) else {
                continue
            }
            var end = suffixStart
            while end < count, isIdentifierByte(line[end]) {
                end += 1
            }
            if end > suffixStart, end < count, line[end] == 0x22 {
                let suffix = asciiString(line, start: suffixStart, end: end)
                if !suffix.isEmpty {
                    results.append(suffix)
                }
                offset = end + 1
            }
        }
        return results
    }

    private static func extractAntigravityServerNames(in line: UnsafeBufferPointer<UInt8>) -> [String] {
        var results: [String] = []
        var offset = 0
        let count = line.count
        while let idx = findBytes(line, bytesServerNameKey, from: offset) {
            var pos = idx + bytesServerNameKey.count
            offset = pos
            // Skip closing quote of key, whitespace, ':', whitespace, opening quote of value, optional \"
            while pos < count && (line[pos] == 0x22 || line[pos] == 0x5C || line[pos] == 0x20 || line[pos] == 0x09) {
                pos += 1
            }
            guard pos < count, line[pos] == 0x3A else { continue } // ':'
            pos += 1
            while pos < count && (line[pos] == 0x20 || line[pos] == 0x09) { pos += 1 }
            guard pos < count, line[pos] == 0x22 else { continue } // '"'
            pos += 1
            // Optional escaped quote \" inside value
            if pos + 1 < count, line[pos] == 0x5C, line[pos + 1] == 0x22 {
                pos += 2
            }
            let valStart = pos
            while pos < count && (isIdentifierByte(line[pos]) || line[pos] == 0x2E) {
                pos += 1
            }
            if pos > valStart {
                let value = asciiString(line, start: valStart, end: pos)
                if !value.isEmpty {
                    results.append(value)
                }
                offset = pos
            }
        }
        return results
    }

    private static func extractJSONStringValues(afterKey keyBytes: [UInt8], in line: UnsafeBufferPointer<UInt8>) -> [String] {
        var results: [String] = []
        var offset = 0
        let count = line.count
        while let idx = findBytes(line, keyBytes, from: offset) {
            var pos = idx + keyBytes.count
            offset = pos
            while pos < count && (line[pos] == 0x20 || line[pos] == 0x09) { pos += 1 }
            guard pos < count, line[pos] == 0x3A else { continue } // ':'
            pos += 1
            while pos < count && (line[pos] == 0x20 || line[pos] == 0x09) { pos += 1 }
            guard pos < count, line[pos] == 0x22 else { continue } // '"'
            pos += 1
            let valStart = pos
            var escaped = false
            while pos < count {
                let b = line[pos]
                if escaped {
                    escaped = false
                    pos += 1
                    continue
                }
                if b == 0x5C {
                    escaped = true
                    pos += 1
                    continue
                }
                if b == 0x22 {
                    break
                }
                pos += 1
            }
            if pos > valStart, pos < count, line[pos] == 0x22 {
                let raw = String(decoding: line[valStart..<pos], as: UTF8.self)
                let unescaped = raw.replacingOccurrences(of: "\\/", with: "/")
                if !unescaped.isEmpty {
                    results.append(unescaped)
                }
                offset = pos + 1
            }
        }
        return results
    }

    private static func isPrecededByNameKey(_ line: UnsafeBufferPointer<UInt8>, quoteIndex: Int) -> Bool {
        var pos = quoteIndex - 1
        while pos >= 0 && (line[pos] == 0x20 || line[pos] == 0x09) { pos -= 1 }
        guard pos >= 0, line[pos] == 0x3A else { return false } // ':'
        pos -= 1
        while pos >= 0 && (line[pos] == 0x20 || line[pos] == 0x09) { pos -= 1 }
        // Check for "name" (6 bytes: 22 6E 61 6D 65 22)
        guard pos >= 5 else { return false }
        return line[pos] == 0x22
            && line[pos - 1] == 0x65 // e
            && line[pos - 2] == 0x6D // m
            && line[pos - 3] == 0x61 // a
            && line[pos - 4] == 0x6E // n
            && line[pos - 5] == 0x22
    }

    private static func extractObservedPaths(
        from line: UnsafeBufferPointer<UInt8>,
        into result: inout Set<String>,
        limit: Int
    ) {
        let count = line.count
        for root in pathScanRoots {
            guard result.count < limit else { return }
            var offset = 0
            while let idx = findBytes(line, root, from: offset) {
                guard result.count < limit else { return }
                // Ensure the root isn't in the middle of an identifier (e.g. "foo/Users/")
                if idx > 0 {
                    let prev = line[idx - 1]
                    if isIdentifierByte(prev) || prev == 0x2F {
                        offset = idx + root.count
                        continue
                    }
                }
                var end = idx + root.count
                var firstSpacePos: Int?
                while end < count && (end - idx) < 260 {
                    let b = line[end]
                    if b == 0x5C {
                        // Allow escaped slash "\/" in JSON; stop on any other escape (\n, \", \t, \\)
                        if end + 1 < count && line[end + 1] == 0x2F {
                            end += 2
                            continue
                        }
                        break
                    }
                    if b == 0x20 {
                        if firstSpacePos == nil { firstSpacePos = end }
                        // Stop on double space
                        if end + 1 < count && line[end + 1] == 0x20 { break }
                        end += 1
                        continue
                    }
                    if isPathStopByte(b) {
                        break
                    }
                    end += 1
                }

                if let sp = firstSpacePos, sp > idx + root.count {
                    let compactRaw = String(decoding: line[idx..<sp], as: UTF8.self)
                    if let norm = normalizeExtractedPath(compactRaw) {
                        result.insert(norm)
                    }
                }
                if end > idx + root.count {
                    let fullRaw = String(decoding: line[idx..<end], as: UTF8.self)
                    if let norm = normalizeExtractedPath(fullRaw) {
                        result.insert(norm)
                    }
                }
                offset = max(end, idx + root.count)
            }
        }
    }

    @inline(__always)
    private static func isPathStopByte(_ b: UInt8) -> Bool {
        switch b {
        case 0x00...0x1F, // control chars
             0x22,        // "
             0x27,        // '
             0x28, 0x29,  // ( )
             0x2C,        // ,
             0x3B,        // ;
             0x3C, 0x3E,  // < >
             0x5B, 0x5D,  // [ ]
             0x60,        // `
             0x7B, 0x7D,  // { }
             0x7C,        // |
             0x3F,        // ?
             0x23:        // #
            return true
        default:
            return false
        }
    }

    @inline(__always)
    private static func isIdentifierByte(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39)      // 0-9
            || (b >= 0x41 && b <= 0x5A) // A-Z
            || (b >= 0x61 && b <= 0x7A) // a-z
            || b == 0x5F                // _
            || b == 0x2D                // -
            || b == 0x2E                // .
    }

    @inline(__always)
    private static func asciiString(_ buf: UnsafeBufferPointer<UInt8>, start: Int, end: Int) -> String {
        String(decoding: buf[start..<end], as: UTF8.self)
    }

    private static func isValidIdentifier(_ s: String) -> Bool {
        guard !s.isEmpty else { return false }
        for b in s.utf8 {
            if !isIdentifierByte(b) && b != 0x2E {
                return false
            }
        }
        return true
    }

    private static func unwrapQuotedJSONString(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count >= 2 && s.hasPrefix("\"") && s.hasSuffix("\"") {
            s = String(s.dropFirst().dropLast())
        }
        return s.replacingOccurrences(of: "\\/", with: "/")
    }

    private static func extractSkillId(fromPathString path: String) -> String? {
        guard let skillsRange = path.range(of: "/skills/") else { return nil }
        let afterSkills = path[skillsRange.upperBound...]
        guard let mdRange = afterSkills.range(of: "/SKILL.md") else { return nil }
        let candidate = String(afterSkills[..<mdRange.lowerBound])
        guard !candidate.isEmpty, !candidate.contains("/"), isValidIdentifier(candidate) else {
            return nil
        }
        return candidate
    }

    // MARK: - Path Normalization, Project Attribution & MCP Resolution

    private static let noiseTruncateSegments: Set<String> = [
        "node_modules", ".git", ".build", ".next", "deriveddata", ".system_generated"
    ]

    private static func normalizeExtractedPath(_ raw: String) -> String? {
        var cleaned = raw
            .replacingOccurrences(of: "\\/", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t.,;:)'\"`"))
        guard cleaned.hasPrefix("/") else { return nil }
        cleaned = cleaned.lowercased()

        if cleaned.hasPrefix("/private/var/") {
            cleaned = String(cleaned.dropFirst("/private".count))
        } else if cleaned.hasPrefix("/private/tmp/") {
            cleaned = String(cleaned.dropFirst("/private".count))
        }

        // Ignore pure system / Antigravity internal brain & mcp metadata paths
        if cleaned.hasPrefix("/usr/bin/")
            || cleaned.hasPrefix("/usr/lib/")
            || cleaned.hasPrefix("/system/")
            || cleaned.contains("/.gemini/antigravity/brain/")
            || cleaned.contains("/.gemini/antigravity/mcp/") {
            return nil
        }

        let parts = cleaned.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }

        var kept: [Substring] = []
        for part in parts {
            if noiseTruncateSegments.contains(String(part)) {
                break
            }
            kept.append(part)
            if kept.count >= 12 {
                break
            }
        }
        guard kept.count >= 2 else { return nil }
        return "/" + kept.joined(separator: "/")
    }

    static func normalizePathForMatching(_ path: String) -> String {
        var p = URL(fileURLWithPath: path).standardizedFileURL.path.lowercased()
        while p.count > 1 && p.hasSuffix("/") {
            p.removeLast()
        }
        if p.hasPrefix("/private/var/") {
            p = String(p.dropFirst("/private".count))
        } else if p.hasPrefix("/private/tmp/") {
            p = String(p.dropFirst("/private".count))
        }
        return p
    }

    static func encodeClaudeProjectPath(_ path: String) -> String {
        var trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.count > 1 && trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        var result = ""
        result.reserveCapacity(trimmed.count)
        for ch in trimmed.lowercased() {
            switch ch {
            case "/", " ", "_", ".":
                result.append("-")
            default:
                result.append(ch)
            }
        }
        return result
    }

    private static func makeProjectMatcher(for project: ProjectProfile) -> ProjectMatcher {
        guard !project.path.isEmpty else {
            return ProjectMatcher(id: project.id, normalizedPaths: [], claudeEncodedFolders: [])
        }
        let rawNorm = normalizePathForMatching(project.path)
        let resolvedRaw = URL(fileURLWithPath: project.path).resolvingSymlinksInPath().path
        let resolvedNorm = normalizePathForMatching(resolvedRaw)

        var paths: [String] = [rawNorm]
        if resolvedNorm != rawNorm {
            paths.append(resolvedNorm)
        }

        var encoded = Set<String>()
        encoded.insert(encodeClaudeProjectPath(project.path))
        encoded.insert(encodeClaudeProjectPath(rawNorm))
        encoded.insert(encodeClaudeProjectPath(resolvedRaw))
        encoded.insert(encodeClaudeProjectPath(resolvedNorm))
        if rawNorm.hasPrefix("/var/") || rawNorm.hasPrefix("/tmp/") {
            encoded.insert(encodeClaudeProjectPath("/private" + rawNorm))
        }

        return ProjectMatcher(
            id: project.id,
            normalizedPaths: paths,
            claudeEncodedFolders: encoded
        )
    }

    private static func matchProjectIds(
        for entry: CachedTranscriptEntry,
        matchers: [ProjectMatcher]
    ) -> [String] {
        guard !matchers.isEmpty else { return [] }

        if entry.sourceKind == .claude {
            // 1. Prefer exact path-segment matching against observed `cwd` paths when present
            if !entry.observedPaths.isEmpty {
                var matched: [String] = []
                for matcher in matchers {
                    if matchesAnyObservedPath(entry.observedPaths, against: matcher.normalizedPaths) {
                        matched.append(matcher.id)
                    }
                }
                if !matched.isEmpty {
                    return matched
                }
            }
            // 2. Exact encoded Claude folder match (handling '/', ' ', '_', '.' -> '-')
            if let folder = entry.claudeEncodedFolder, !folder.isEmpty {
                return matchers.compactMap { matcher in
                    matcher.claudeEncodedFolders.contains(folder) ? matcher.id : nil
                }
            }
            return []
        }

        // Antigravity: exact path-segment boundary matching against extracted observed paths
        guard !entry.observedPaths.isEmpty else { return [] }
        return matchers.compactMap { matcher in
            matchesAnyObservedPath(entry.observedPaths, against: matcher.normalizedPaths) ? matcher.id : nil
        }
    }

    private static func matchesAnyObservedPath(_ observedPaths: [String], against projectPaths: [String]) -> Bool {
        for projPath in projectPaths where !projPath.isEmpty {
            let projPrefix = projPath + "/"
            for obs in observedPaths {
                if obs == projPath || obs.hasPrefix(projPrefix) {
                    return true
                }
            }
        }
        return false
    }

    private static func resolveExplicitMCPServerId(
        _ rawServerId: String,
        knownServerIds: Set<String>,
        prefixedServerMap: [String: (pluginId: String, serverId: String)]
    ) -> String {
        if knownServerIds.contains(rawServerId) {
            return rawServerId
        }
        if rawServerId.hasPrefix("agy-manager_") {
            let stripped = String(rawServerId.dropFirst("agy-manager_".count))
            if knownServerIds.contains(stripped) {
                return stripped
            }
        }
        if let mapped = prefixedServerMap[rawServerId] {
            return mapped.serverId
        }
        return rawServerId
    }

    static func resolveEagerMCPServerId(
        rawSuffix: String,
        sortedKnownServerIds: [String],
        sortedPluginPrefixes: [String] = [],
        prefixedServerMap: [String: (pluginId: String, serverId: String)] = [:],
        sortedPluginIds: [String] = []
    ) -> String {
        func matchKnown(_ candidate: String) -> String? {
            for id in sortedKnownServerIds {
                if candidate == id || candidate.hasPrefix(id + "_") {
                    return id
                }
            }
            let lowerCandidate = candidate.lowercased()
            for id in sortedKnownServerIds {
                let lowerId = id.lowercased()
                if lowerCandidate == lowerId || lowerCandidate.hasPrefix(lowerId + "_") {
                    return id
                }
            }
            return nil
        }

        // 1. Longest-prefix match against known catalog/bundled server IDs (handles cloudflare_cloudflare, figma_figma, etc.)
        if let direct = matchKnown(rawSuffix) {
            return direct
        }

        // 2. Handle agy-manager_<serverId>_<tool> prefix
        if rawSuffix.hasPrefix("agy-manager_") {
            let stripped = String(rawSuffix.dropFirst("agy-manager_".count))
            if let matched = matchKnown(stripped) {
                return matched
            }
            if let first = stripped.split(separator: "_").first {
                return String(first)
            }
        }

        // 3. Handle <pluginId>_<bundledServerId>_<tool> prefix
        for prefix in sortedPluginPrefixes {
            if rawSuffix == prefix || rawSuffix.hasPrefix(prefix + "_"),
               let mapped = prefixedServerMap[prefix] {
                return mapped.serverId
            }
        }

        // 4. Handle <pluginId>_<serverId>_<tool>
        for pluginId in sortedPluginIds {
            if rawSuffix.hasPrefix(pluginId + "_") {
                let stripped = String(rawSuffix.dropFirst(pluginId.count + 1))
                if let matched = matchKnown(stripped) {
                    return matched
                }
            }
        }

        // 5. Fallback for unknown server IDs: segment before first '_'
        if let first = rawSuffix.split(separator: "_").first {
            return String(first)
        }
        return rawSuffix
    }

    @inline(__always)
    private static func timestampMs(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000.0).rounded())
    }
}
