import SwiftUI
import AppKit

public struct ProjectServersTab: View {
    @Bindable var state: AppState
    let projectId: String
    @Binding var deletionTarget: DeletionTarget?
    @Binding var editingServer: MCPServerDefinition?
    @State private var searchText: String = ""
    @State private var selectedCategory: String = "All"

    public init(
        state: AppState,
        projectId: String,
        deletionTarget: Binding<DeletionTarget?>,
        editingServer: Binding<MCPServerDefinition?> = .constant(nil)
    ) {
        self.state = state
        self.projectId = projectId
        self._deletionTarget = deletionTarget
        self._editingServer = editingServer
    }

    public init(
        state: AppState,
        project: ProjectProfile,
        deletionTarget: Binding<DeletionTarget?>,
        editingServer: Binding<MCPServerDefinition?> = .constant(nil)
    ) {
        self.state = state
        self.projectId = project.id
        self._deletionTarget = deletionTarget
        self._editingServer = editingServer
    }

    private var project: ProjectProfile? {
        state.projects.first(where: { $0.id == projectId })
    }

    private var serverCategories: [String] {
        var cats = Set<String>()
        for server in state.servers {
            cats.insert(server.category)
        }
        return ["All"] + cats.filter { $0 != "All" }.sorted()
    }

    private var categoryCounts: [String: Int] {
        let allServers = state.servers
        var dict: [String: Int] = ["All": allServers.count]
        for server in allServers {
            dict[server.category, default: 0] += 1
        }
        return dict
    }

    private var filteredServers: [MCPServerDefinition] {
        let category = selectedCategory
        let query = searchText
        let allServers = state.servers
        if category == "All" && query.isEmpty {
            return allServers
        }
        return allServers.filter { server in
            let matchesCategory = category == "All" || server.category == category
            guard matchesCategory else { return false }
            if query.isEmpty { return true }
            return server.name.localizedCaseInsensitiveContains(query)
                || server.id.localizedCaseInsensitiveContains(query)
                || server.summary.localizedCaseInsensitiveContains(query)
        }
    }

    public var body: some View {
        let servers = filteredServers
        let currentProject = project
        let enabledProjectIds = currentProject?.enabledMCPServerIds ?? []
        let globalIds = state.globalServerIds
        let projectName = currentProject?.name ?? "project"

        Group {
            if state.servers.isEmpty {
                ContentUnavailableView(
                    "No MCP Servers",
                    systemImage: "server.rack",
                    description: Text("Import an MCP server with ⌘I to enable it in \(projectName).")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, DesignTokens.Spacing.xl)
            } else {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                    FilterChipsView(
                        categories: serverCategories,
                        counts: categoryCounts,
                        selectedCategory: $selectedCategory,
                        searchText: $searchText,
                        placeholder: "Filter MCP servers…"
                    )

                    if servers.isEmpty && !searchText.isEmpty {
                        ContentUnavailableView.search(text: searchText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, DesignTokens.Spacing.xl)
                    } else if servers.isEmpty {
                        ContentUnavailableView(
                            "No Matching MCP Servers",
                            systemImage: "line.3.horizontal.decrease.circle",
                            description: Text("No servers match the selected category.")
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, DesignTokens.Spacing.xl)
                    } else {
                        LazyVStack(spacing: 2) {
                            ForEach(servers) { server in
                                serverRow(
                                    for: server,
                                    isGlobal: globalIds.contains(server.id),
                                    isProjectEnabled: enabledProjectIds.contains(server.id),
                                    projectName: projectName
                                )
                            }
                        }
                        .padding(DesignTokens.Spacing.xxs)
                        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
                    }
                }
            }
        }
    }

    private func serverRow(
        for server: MCPServerDefinition,
        isGlobal: Bool,
        isProjectEnabled: Bool,
        projectName: String
    ) -> some View {
        let health = state.mcpHealthByServerId[server.id]
        let hasScanned = state.contextUsage.scannedSessionsCount > 0
        let stats = state.contextUsage.mcpStats(for: server.id)
        let callsHere = stats.calls(inProject: projectId)
        let footprint = state.contextUsage.mcpFootprint(for: server.id)
        let isActive = isGlobal || isProjectEnabled
        let isDormant = hasScanned && isActive && callsHere == 0

        let status: SemanticStatus = {
            if health?.state == .error { return .error }
            if isGlobal { return .active }
            if isProjectEnabled { return .projectLinked }
            return .inactive
        }()

        let scope: HighDensityScopeBadge = isGlobal
            ? .global
            : (isProjectEnabled ? .project() : .vault)

        let transportShort: String = {
            if let explicit = server.config["type"]?.stringValue?.lowercased(), explicit == "sse" {
                return "SSE"
            }
            return server.isRemote ? "HTTP" : "stdio"
        }()

        // Full ADR-0001 parity: Global switches are UNLOCKED and trigger instant Undo feedback + 1-click Move to Project-only.
        let toggleBinding = Binding<Bool>(
            get: {
                if state.globalServerIds.contains(server.id) {
                    return true
                }
                return state.projects.first(where: { $0.id == projectId })?.enabledMCPServerIds.contains(server.id) ?? false
            },
            set: { newValue in
                if state.globalServerIds.contains(server.id) {
                    if !newValue {
                        state.disableGlobalServerFromProject(id: server.id)
                    }
                } else {
                    state.toggleProjectServer(projectId: projectId, serverId: server.id)
                }
            }
        )

        let toggleHelp: String = isGlobal
            ? "Enabled globally across all projects. Toggle off to disable in Global Core (with Undo), or click Global badge to move to Project-only."
            : (isProjectEnabled
                ? "Disable \(server.name) in \(projectName)"
                : "Enable \(server.name) exclusively in \(projectName)")

        let demoteAction: (@MainActor () -> Void)? = isGlobal ? { @MainActor in
            state.demoteGlobalResourceToProjects(kind: .mcp, id: server.id, projectIds: [projectId])
        } : nil

        return HighDensityRow(
            status: status,
            title: server.name,
            subtitle: server.displayEndpoint,
            transportBadge: transportShort,
            scope: scope,
            calls30d: hasScanned ? callsHere : nil,
            isDormant: isDormant,
            footprintTokens: footprint.claudeStartupTokens > 0 ? footprint.claudeStartupTokens : nil,
            warning: HighDensityRowWarning.from(health),
            isOn: toggleBinding,
            toggleHelp: toggleHelp,
            onEdit: {
                editingServer = server
            },
            onReveal: {
                NSWorkspace.shared.selectFile(PathConstants.vaultMCPFile.path, inFileViewerRootedAtPath: "")
            },
            onDemoteToProject: demoteAction,
            extraActions: [
                .delete {
                    deletionTarget = .server(server)
                }
            ]
        )
    }
}
