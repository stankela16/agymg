import Foundation

public enum NavigationSection: Hashable, Sendable {
    // v2.0 Library & Health sections
    case libraryMCPs
    case librarySkills
    case libraryPlugins
    case health

    // Legacy / backward-compatible sections (kept compiling for existing views until Wave 3)
    case masterVault
    case globalCore
    case systemBuiltins
    case plugins
    case project(String)
    case skillEditor
    case syncLogs
    case settings
}

public enum DeletionTarget: Identifiable, Sendable {
    case server(MCPServerDefinition)
    case skill(SkillDefinition)
    case plugin(PluginDefinition)

    public var id: String {
        switch self {
        case .server(let s): return "server-\(s.id)"
        case .skill(let s): return "skill-\(s.id)"
        case .plugin(let p): return "plugin-\(p.id)"
        }
    }

    public var name: String {
        switch self {
        case .server(let s): return s.name
        case .skill(let s): return s.name
        case .plugin(let p): return p.name
        }
    }

    public var typeTitle: String {
        switch self {
        case .server: return "MCP Server"
        case .skill: return "Skill"
        case .plugin: return "Plugin"
        }
    }
}

public extension Notification.Name {
    static let agymgRequestEditServer = Notification.Name("agymg.requestEditServer")
}

/// View-layer handoff for requests initiated from the Menu Bar popover before Control Center
/// has mounted (e.g. opening `EditMCPServerSheet` for a specific MCP server).
@MainActor
public final class PendingViewRequests {
    public static let shared = PendingViewRequests()

    private var pendingServerToEdit: MCPServerDefinition?

    private init() {}

    public func requestEditServer(_ server: MCPServerDefinition) {
        pendingServerToEdit = server
        NotificationCenter.default.post(name: .agymgRequestEditServer, object: server)
    }

    public func consumeServerToEdit() -> MCPServerDefinition? {
        defer { pendingServerToEdit = nil }
        return pendingServerToEdit
    }
}

/// Pure zero-I/O helpers for aggregating plugin usage across direct plugin telemetry and bundled MCPs.
public enum PluginUsageHelper: Sendable {
    public static func calls30d(
        for pluginId: String,
        projectId: String?,
        in usage: ContextUsageSnapshot
    ) -> Int {
        let stats = usage.pluginStats(for: pluginId)
        var calls = projectId.map { stats.calls(inProject: $0) } ?? stats.totalCalls30d
        if calls == 0 {
            for mcpId in usage.bundledMCPIds(forPlugin: pluginId) {
                let sStats = usage.mcpStats(for: mcpId)
                calls += projectId.map { sStats.calls(inProject: $0) } ?? sStats.totalCalls30d
            }
        }
        return calls
    }

    public static func usedProjectIds(
        for pluginId: String,
        in usage: ContextUsageSnapshot,
        validProjectIds: Set<String>
    ) -> [String] {
        var ids = Set(usage.pluginStats(for: pluginId).usedProjectIds)
        if ids.isEmpty {
            for mcpId in usage.bundledMCPIds(forPlugin: pluginId) {
                ids.formUnion(usage.mcpStats(for: mcpId).usedProjectIds)
            }
        }
        return ids.filter { validProjectIds.contains($0) }.sorted()
    }
}
