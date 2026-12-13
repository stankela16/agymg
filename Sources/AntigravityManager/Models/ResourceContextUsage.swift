import Foundation

public enum ContextHealthLevel: String, Sendable, Equatable, CaseIterable {
    case clean = "Clean"
    case heavy = "Heavy"
    case bloated = "Bloated"

    public var badgeLabel: String { rawValue }
}

public struct ResourceFootprint: Equatable, Sendable {
    public let antigravityStartupTokens: Int
    public let claudeStartupTokens: Int
    public let claudeDeferredStartupTokens: Int
    public let onDemandTokens: Int
    public let toolCount: Int

    public init(
        antigravityStartupTokens: Int,
        claudeStartupTokens: Int,
        onDemandTokens: Int,
        toolCount: Int = 0,
        claudeDeferredStartupTokens: Int? = nil
    ) {
        self.antigravityStartupTokens = antigravityStartupTokens
        self.claudeStartupTokens = claudeStartupTokens
        self.claudeDeferredStartupTokens = claudeDeferredStartupTokens ?? claudeStartupTokens
        self.onDemandTokens = onDemandTokens
        self.toolCount = toolCount
    }

    public static let zero = ResourceFootprint(
        antigravityStartupTokens: 0,
        claudeStartupTokens: 0,
        onDemandTokens: 0,
        toolCount: 0,
        claudeDeferredStartupTokens: 0
    )

    public static func formatTokens(_ tokens: Int) -> String {
        if tokens >= 1_000 {
            let k = Double(tokens) / 1_000.0
            return String(format: "%.1fk", k)
        }
        return "\(tokens)"
    }
}

public struct ResourceUsageStats: Equatable, Sendable {
    public let totalCalls30d: Int
    public let callsByProjectId: [String: Int]
    public let lastUsedDate: Date?

    public init(
        totalCalls30d: Int = 0,
        callsByProjectId: [String: Int] = [:],
        lastUsedDate: Date? = nil
    ) {
        self.totalCalls30d = totalCalls30d
        self.callsByProjectId = callsByProjectId
        self.lastUsedDate = lastUsedDate
    }

    public static let empty = ResourceUsageStats()

    public func calls(inProject projectId: String) -> Int {
        callsByProjectId[projectId] ?? 0
    }

    public var usedProjectIds: [String] {
        callsByProjectId
            .filter { $0.value > 0 }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .map(\.key)
    }
}

public struct WorkspaceContextSummary: Equatable, Sendable {
    public static let defaultAntigravityToolLimit: Int = 100
    public static let antigravityToolWarningThreshold: Int = 85
    public static let claudeToolSearchAutoDeferThresholdTokens: Int = 10_000

    public let health: ContextHealthLevel
    public let antigravityStartupTokens: Int
    public let claudeStartupTokens: Int
    public let claudeEagerStartupTokens: Int
    public let claudeDeferredStartupTokens: Int
    public let isClaudeToolSearchDeferred: Bool
    public let activeMCPCount: Int
    public let activeSkillCount: Int
    public let activePluginCount: Int
    public let antigravityToolCount: Int
    public let antigravityToolLimit: Int
    public let dormantProjectMCPIds: [String]
    public let dormantProjectSkillIds: [String]
    public let dormantProjectPluginIds: [String]
    public let dormantGlobalMCPIds: [String]
    public let dormantGlobalSkillIds: [String]
    public let dormantGlobalPluginIds: [String]

    public init(
        health: ContextHealthLevel,
        antigravityStartupTokens: Int,
        claudeStartupTokens: Int,
        activeMCPCount: Int,
        activeSkillCount: Int,
        dormantProjectMCPIds: [String],
        dormantProjectSkillIds: [String],
        dormantGlobalMCPIds: [String],
        dormantGlobalSkillIds: [String],
        activePluginCount: Int = 0,
        dormantProjectPluginIds: [String] = [],
        dormantGlobalPluginIds: [String] = [],
        antigravityToolCount: Int = 0,
        antigravityToolLimit: Int = WorkspaceContextSummary.defaultAntigravityToolLimit,
        claudeEagerStartupTokens: Int? = nil,
        claudeDeferredStartupTokens: Int? = nil,
        isClaudeToolSearchDeferred: Bool = false
    ) {
        self.health = health
        self.antigravityStartupTokens = antigravityStartupTokens
        self.claudeStartupTokens = claudeStartupTokens
        self.claudeEagerStartupTokens = claudeEagerStartupTokens ?? claudeStartupTokens
        self.claudeDeferredStartupTokens = claudeDeferredStartupTokens ?? claudeStartupTokens
        self.isClaudeToolSearchDeferred = isClaudeToolSearchDeferred
        self.activeMCPCount = activeMCPCount
        self.activeSkillCount = activeSkillCount
        self.activePluginCount = activePluginCount
        self.antigravityToolCount = antigravityToolCount
        self.antigravityToolLimit = antigravityToolLimit
        self.dormantProjectMCPIds = dormantProjectMCPIds
        self.dormantProjectSkillIds = dormantProjectSkillIds
        self.dormantProjectPluginIds = dormantProjectPluginIds
        self.dormantGlobalMCPIds = dormantGlobalMCPIds
        self.dormantGlobalSkillIds = dormantGlobalSkillIds
        self.dormantGlobalPluginIds = dormantGlobalPluginIds
    }

    public var isOverToolCeiling: Bool {
        antigravityToolCount >= antigravityToolLimit
    }

    public var isNearToolCeiling: Bool {
        antigravityToolCount >= Self.antigravityToolWarningThreshold && !isOverToolCeiling
    }

    public var totalDormantCount: Int {
        dormantProjectMCPIds.count
            + dormantProjectSkillIds.count
            + dormantProjectPluginIds.count
            + dormantGlobalMCPIds.count
            + dormantGlobalSkillIds.count
            + dormantGlobalPluginIds.count
    }

    public var dormantProjectTotalCount: Int {
        dormantProjectMCPIds.count
            + dormantProjectSkillIds.count
            + dormantProjectPluginIds.count
    }

    public var activeResourceCount: Int {
        activeMCPCount + activeSkillCount + activePluginCount
    }

    public var formattedAntigravityTokens: String {
        ResourceFootprint.formatTokens(antigravityStartupTokens)
    }

    public var formattedClaudeTokens: String {
        ResourceFootprint.formatTokens(claudeStartupTokens)
    }

    public var formattedClaudeEagerTokens: String {
        ResourceFootprint.formatTokens(claudeEagerStartupTokens)
    }

    public var formattedClaudeDeferredTokens: String {
        ResourceFootprint.formatTokens(claudeDeferredStartupTokens)
    }

    public static let empty = WorkspaceContextSummary(
        health: .clean,
        antigravityStartupTokens: 0,
        claudeStartupTokens: 0,
        activeMCPCount: 0,
        activeSkillCount: 0,
        dormantProjectMCPIds: [],
        dormantProjectSkillIds: [],
        dormantGlobalMCPIds: [],
        dormantGlobalSkillIds: [],
        activePluginCount: 0,
        dormantProjectPluginIds: [],
        dormantGlobalPluginIds: [],
        antigravityToolCount: 0,
        antigravityToolLimit: defaultAntigravityToolLimit,
        claudeEagerStartupTokens: 0,
        claudeDeferredStartupTokens: 0,
        isClaudeToolSearchDeferred: false
    )
}

public struct ContextUsageSnapshot: Equatable, Sendable {
    public let mcpFootprints: [String: ResourceFootprint]
    public let skillFootprints: [String: ResourceFootprint]
    public let pluginFootprints: [String: ResourceFootprint]
    public let mcpUsage: [String: ResourceUsageStats]
    public let skillUsage: [String: ResourceUsageStats]
    public let pluginUsage: [String: ResourceUsageStats]
    public let pluginBundledMCPIds: [String: [String]]
    public let scannedSessionsCount: Int
    public let lastUpdated: Date

    public init(
        mcpFootprints: [String: ResourceFootprint] = [:],
        skillFootprints: [String: ResourceFootprint] = [:],
        mcpUsage: [String: ResourceUsageStats] = [:],
        skillUsage: [String: ResourceUsageStats] = [:],
        scannedSessionsCount: Int = 0,
        lastUpdated: Date = Date(),
        pluginFootprints: [String: ResourceFootprint] = [:],
        pluginUsage: [String: ResourceUsageStats] = [:],
        pluginBundledMCPIds: [String: [String]] = [:]
    ) {
        self.mcpFootprints = mcpFootprints
        self.skillFootprints = skillFootprints
        self.pluginFootprints = pluginFootprints
        self.mcpUsage = mcpUsage
        self.skillUsage = skillUsage
        self.pluginUsage = pluginUsage
        self.pluginBundledMCPIds = pluginBundledMCPIds
        self.scannedSessionsCount = scannedSessionsCount
        self.lastUpdated = lastUpdated
    }

    public static let empty = ContextUsageSnapshot(lastUpdated: .distantPast)

    public func mcpStats(for id: String) -> ResourceUsageStats {
        mcpUsage[id] ?? .empty
    }

    public func skillStats(for id: String) -> ResourceUsageStats {
        skillUsage[id] ?? .empty
    }

    public func pluginStats(for id: String) -> ResourceUsageStats {
        pluginUsage[id] ?? .empty
    }

    public func mcpFootprint(for id: String) -> ResourceFootprint {
        mcpFootprints[id] ?? .zero
    }

    public func skillFootprint(for id: String) -> ResourceFootprint {
        skillFootprints[id] ?? .zero
    }

    public func pluginFootprint(for id: String) -> ResourceFootprint {
        pluginFootprints[id] ?? .zero
    }

    public func bundledMCPIds(forPlugin pluginId: String) -> [String] {
        pluginBundledMCPIds[pluginId] ?? []
    }

    /// Pure, zero-I/O computation safe to call from SwiftUI or AppState.
    public func summary(
        for project: ProjectProfile?,
        globalServerIds: Set<String>,
        globalSkillIds: Set<String>,
        globalPluginIds: Set<String> = []
    ) -> WorkspaceContextSummary {
        let projectMCPs = project?.enabledMCPServerIds ?? []
        let projectSkills = project?.enabledSkillIds ?? []
        let projectPlugins = project?.enabledPluginIds ?? []

        let activeMCPs = globalServerIds.union(projectMCPs)
        let activeSkills = globalSkillIds.union(projectSkills)
        let activePlugins = globalPluginIds.union(projectPlugins)

        var bundledByActivePlugins: Set<String> = []
        for pluginId in activePlugins {
            if let bundled = pluginBundledMCPIds[pluginId] {
                bundledByActivePlugins.formUnion(bundled)
            }
        }

        var agyTokens = 0
        var ccEagerMCPTokens = 0
        var ccDeferredMCPTokens = 0
        var ccSkillTokens = 0
        var agyToolCount = 0

        var dormantProjectMCPs: [String] = []
        var dormantGlobalMCPs: [String] = []
        for id in activeMCPs.sorted() {
            // Avoid double-counting footprint/tools if an enabled plugin already owns this bundled MCP.
            if !bundledByActivePlugins.contains(id) {
                let fp = mcpFootprint(for: id)
                agyTokens += fp.antigravityStartupTokens
                ccEagerMCPTokens += fp.claudeStartupTokens
                ccDeferredMCPTokens += fp.claudeDeferredStartupTokens
                agyToolCount += fp.toolCount
            }

            let stats = mcpStats(for: id)
            let calls = project.map { stats.calls(inProject: $0.id) } ?? stats.totalCalls30d
            if calls == 0 {
                if globalServerIds.contains(id) {
                    dormantGlobalMCPs.append(id)
                } else {
                    dormantProjectMCPs.append(id)
                }
            }
        }

        var dormantProjectSkills: [String] = []
        var dormantGlobalSkills: [String] = []
        for id in activeSkills.sorted() {
            let fp = skillFootprint(for: id)
            agyTokens += fp.antigravityStartupTokens
            ccSkillTokens += fp.claudeStartupTokens

            let stats = skillStats(for: id)
            let calls = project.map { stats.calls(inProject: $0.id) } ?? stats.totalCalls30d
            if calls == 0 {
                if globalSkillIds.contains(id) {
                    dormantGlobalSkills.append(id)
                } else {
                    dormantProjectSkills.append(id)
                }
            }
        }

        var dormantProjectPlugins: [String] = []
        var dormantGlobalPlugins: [String] = []
        for pluginId in activePlugins.sorted() {
            if let fp = pluginFootprints[pluginId] {
                agyTokens += fp.antigravityStartupTokens
                ccEagerMCPTokens += fp.claudeStartupTokens
                ccDeferredMCPTokens += fp.claudeDeferredStartupTokens
                agyToolCount += fp.toolCount
            } else if let bundledIds = pluginBundledMCPIds[pluginId], !bundledIds.isEmpty {
                for serverId in bundledIds {
                    let fp = mcpFootprint(for: serverId)
                    agyTokens += fp.antigravityStartupTokens
                    ccEagerMCPTokens += fp.claudeStartupTokens
                    ccDeferredMCPTokens += fp.claudeDeferredStartupTokens
                    agyToolCount += fp.toolCount
                }
            }

            let stats = pluginStats(for: pluginId)
            var calls = project.map { stats.calls(inProject: $0.id) } ?? stats.totalCalls30d
            if calls == 0, let bundledIds = pluginBundledMCPIds[pluginId] {
                for serverId in bundledIds {
                    let sStats = mcpStats(for: serverId)
                    calls += project.map { sStats.calls(inProject: $0.id) } ?? sStats.totalCalls30d
                }
            }
            if calls == 0 {
                if globalPluginIds.contains(pluginId) {
                    dormantGlobalPlugins.append(pluginId)
                } else {
                    dormantProjectPlugins.append(pluginId)
                }
            }
        }

        let ccEagerTotal = ccEagerMCPTokens + ccSkillTokens
        let ccDeferredTotal = ccDeferredMCPTokens + ccSkillTokens
        // Claude Code automatically switches to deferred Tool Search once MCP tool schemas exceed ~10k tokens.
        let isClaudeDeferred = ccEagerMCPTokens >= WorkspaceContextSummary.claudeToolSearchAutoDeferThresholdTokens
        let effectiveClaudeTokens = isClaudeDeferred ? ccDeferredTotal : ccEagerTotal

        let totalDormant = dormantProjectMCPs.count
            + dormantGlobalMCPs.count
            + dormantProjectSkills.count
            + dormantGlobalSkills.count
            + dormantProjectPlugins.count
            + dormantGlobalPlugins.count

        let isOverCeiling = agyToolCount >= WorkspaceContextSummary.defaultAntigravityToolLimit
        let isNearCeiling = agyToolCount >= WorkspaceContextSummary.antigravityToolWarningThreshold && !isOverCeiling

        let health: ContextHealthLevel
        if isOverCeiling || totalDormant >= 6 || effectiveClaudeTokens >= 25_000 || agyTokens >= 3_500 {
            health = .bloated
        } else if isNearCeiling || totalDormant >= 3 || effectiveClaudeTokens >= 12_000 || agyTokens >= 2_000 {
            health = .heavy
        } else {
            health = .clean
        }

        return WorkspaceContextSummary(
            health: health,
            antigravityStartupTokens: agyTokens,
            claudeStartupTokens: effectiveClaudeTokens,
            activeMCPCount: activeMCPs.count,
            activeSkillCount: activeSkills.count,
            dormantProjectMCPIds: dormantProjectMCPs,
            dormantProjectSkillIds: dormantProjectSkills,
            dormantGlobalMCPIds: dormantGlobalMCPs,
            dormantGlobalSkillIds: dormantGlobalSkills,
            activePluginCount: activePlugins.count,
            dormantProjectPluginIds: dormantProjectPlugins,
            dormantGlobalPluginIds: dormantGlobalPlugins,
            antigravityToolCount: agyToolCount,
            antigravityToolLimit: WorkspaceContextSummary.defaultAntigravityToolLimit,
            claudeEagerStartupTokens: ccEagerTotal,
            claudeDeferredStartupTokens: ccDeferredTotal,
            isClaudeToolSearchDeferred: isClaudeDeferred
        )
    }
}
