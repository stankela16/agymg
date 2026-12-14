import SwiftUI
import AppKit

public struct ProjectPluginsTab: View {
    @Bindable var state: AppState
    let projectId: String
    @Binding var deletionTarget: DeletionTarget?
    @State private var searchText: String = ""

    public init(
        state: AppState,
        projectId: String,
        deletionTarget: Binding<DeletionTarget?>
    ) {
        self.state = state
        self.projectId = projectId
        self._deletionTarget = deletionTarget
    }

    public init(
        state: AppState,
        project: ProjectProfile,
        deletionTarget: Binding<DeletionTarget?>
    ) {
        self.state = state
        self.projectId = project.id
        self._deletionTarget = deletionTarget
    }

    private var project: ProjectProfile? {
        state.projects.first(where: { $0.id == projectId })
    }

    private var filteredPlugins: [PluginDefinition] {
        let query = searchText
        let allPlugins = state.plugins
        if query.isEmpty {
            return allPlugins
        }
        return allPlugins.filter { plugin in
            plugin.name.localizedCaseInsensitiveContains(query)
                || plugin.id.localizedCaseInsensitiveContains(query)
                || plugin.description.localizedCaseInsensitiveContains(query)
        }
    }

    public var body: some View {
        let plugins = filteredPlugins
        let currentProject = project
        let globalPluginIds = state.globalPluginIds
        let enabledProjectPluginIds = currentProject?.enabledPluginIds ?? []
        let projectName = currentProject?.name ?? "project"

        Group {
            if state.plugins.isEmpty {
                ContentUnavailableView(
                    "No Plugins Available",
                    systemImage: "puzzlepiece.extension",
                    description: Text("No plugins found in the Master Vault catalog.")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, DesignTokens.Spacing.xl)
            } else {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                    PluginSearchFilterBar(
                        searchText: $searchText,
                        matchedCount: plugins.count,
                        totalCount: state.plugins.count
                    )

                    if plugins.isEmpty && !searchText.isEmpty {
                        ContentUnavailableView.search(text: searchText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, DesignTokens.Spacing.xl)
                    } else {
                        LazyVStack(spacing: 2) {
                            ForEach(plugins) { plugin in
                                pluginRow(
                                    for: plugin,
                                    isGlobal: globalPluginIds.contains(plugin.id),
                                    isProjectEnabled: enabledProjectPluginIds.contains(plugin.id),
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

    private func pluginRow(
        for plugin: PluginDefinition,
        isGlobal: Bool,
        isProjectEnabled: Bool,
        projectName: String
    ) -> some View {
        let hasScanned = state.contextUsage.scannedSessionsCount > 0
        let callsHere = PluginUsageHelper.calls30d(
            for: plugin.id,
            projectId: projectId,
            in: state.contextUsage
        )
        let footprint = state.contextUsage.pluginFootprint(for: plugin.id)
        let isActive = isGlobal || isProjectEnabled
        let isDormant = hasScanned && isActive && callsHere == 0

        let status: SemanticStatus = isGlobal ? .active : (isProjectEnabled ? .projectLinked : .inactive)
        let scope: HighDensityScopeBadge = isGlobal ? .global : (isProjectEnabled ? .project() : .vault)

        let bundleTag: String = {
            var parts: [String] = []
            if let v = plugin.version, !v.isEmpty {
                parts.append(v.hasPrefix("v") ? v : "v\(v)")
            }
            if plugin.hasMCP && plugin.hasSkills {
                parts.append("MCP + Skills")
            } else if plugin.hasMCP {
                parts.append("MCP")
            } else if plugin.hasSkills {
                parts.append("Skills")
            }
            return parts.isEmpty ? "Plugin" : parts.joined(separator: " · ")
        }()

        // Full ADR-0001 parity: Global switches are UNLOCKED with Undo + 1-click Move to Project-only.
        let toggleBinding = Binding<Bool>(
            get: {
                if state.globalPluginIds.contains(plugin.id) {
                    return true
                }
                return state.projects.first(where: { $0.id == projectId })?.enabledPluginIds.contains(plugin.id) ?? false
            },
            set: { newValue in
                if state.globalPluginIds.contains(plugin.id) {
                    if !newValue {
                        state.disableGlobalPluginFromProject(id: plugin.id)
                    }
                } else {
                    state.toggleProjectPlugin(projectId: projectId, pluginId: plugin.id)
                }
            }
        )

        let toggleHelp: String = isGlobal
            ? "Enabled globally across all projects. Toggle off to disable in Global Core (with Undo), or click Global badge to move to Project-only."
            : (isProjectEnabled
                ? "Disable \(plugin.name) in \(projectName)"
                : "Enable \(plugin.name) in \(projectName)")

        let demoteAction: (@MainActor () -> Void)? = isGlobal ? { @MainActor in
            state.demoteGlobalResourceToProjects(kind: .plugin, id: plugin.id, projectIds: [projectId])
        } : nil

        return HighDensityRow(
            status: status,
            title: plugin.name,
            subtitle: plugin.description.isEmpty ? plugin.id : plugin.description,
            transportBadge: bundleTag,
            scope: scope,
            calls30d: hasScanned ? callsHere : nil,
            isDormant: isDormant,
            footprintTokens: footprint.claudeStartupTokens > 0 ? footprint.claudeStartupTokens : nil,
            isOn: toggleBinding,
            toggleHelp: toggleHelp,
            onReveal: {
                NSWorkspace.shared.selectFile(plugin.path, inFileViewerRootedAtPath: "")
            },
            onDemoteToProject: demoteAction,
            extraActions: [
                .delete {
                    deletionTarget = .plugin(plugin)
                }
            ]
        )
    }
}

private struct PluginSearchFilterBar: View {
    @Binding var searchText: String
    let matchedCount: Int
    let totalCount: Int
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xxs) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondary)
                    .accessibilityHidden(true)

                TextField("Search plugins…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(Color.primary)
                    .focused($isSearchFocused)
                    .frame(maxWidth: 240)
                    .accessibilityLabel("Search plugins")

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear plugin search")
                    .accessibilityLabel("Clear plugin search")
                } else {
                    Button {
                        isSearchFocused = true
                    } label: {
                        Text("⌘F")
                            .font(DesignTokens.Typography.metaMonospaced)
                            .foregroundStyle(Color.secondary)
                            .padding(.horizontal, DesignTokens.Spacing.xxs)
                            .padding(.vertical, 1)
                            .background(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Focus plugin search (⌘F)")
                    .accessibilityLabel("Focus plugin search")
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .padding(.vertical, DesignTokens.Spacing.xxs)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                    .strokeBorder(
                        isSearchFocused ? Color.accentColor.opacity(0.65) : Color(nsColor: .separatorColor),
                        lineWidth: isSearchFocused ? DesignTokens.borderStandard : DesignTokens.borderHairline
                    )
            )

            Spacer()

            Text("\(matchedCount) of \(totalCount)")
                .font(DesignTokens.Typography.metaMonospaced)
                .monospacedDigit()
                .foregroundStyle(Color.secondary)
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, DesignTokens.Spacing.xxs)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
        .onChange(of: WindowRouter.shared.focusSearchToken) { _, _ in
            isSearchFocused = true
        }
    }
}
