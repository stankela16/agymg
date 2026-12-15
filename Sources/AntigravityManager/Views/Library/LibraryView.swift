import SwiftUI
import AppKit

public enum LibraryMode: String, CaseIterable, Identifiable, Sendable {
    case mcpServers = "MCP Servers"
    case skills = "Skills"
    case plugins = "Plugins"

    public var id: String { rawValue }

    public var emptyIcon: String {
        switch self {
        case .mcpServers: return "server.rack"
        case .skills: return "sparkles"
        case .plugins: return "puzzlepiece.extension"
        }
    }

    public var searchPlaceholder: String {
        switch self {
        case .mcpServers: return "Search MCP servers…"
        case .skills: return "Search skills…"
        case .plugins: return "Search plugins…"
        }
    }

    public var explainerSubtitle: String {
        switch self {
        case .mcpServers:
            return "Tools your AI agents can call (APIs, databases, browsers). Toggle Global for every repo, or Scope to specific projects."
        case .skills:
            return "Reusable SKILL.md playbooks synced across Antigravity and Claude Code. Click any built-in skill to inspect or fork into your Vault."
        case .plugins:
            return "Bundled MCP servers and skills, including Antigravity Marketplace plugins."
        }
    }
}

public enum LibraryFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case global = "Global"
    case dormant = "Dormant"
    case issues = "Issues"

    public var id: String { rawValue }

    public func tooltip(for mode: LibraryMode, count: Int) -> String {
        switch self {
        case .all:
            return "Show all \(mode.rawValue.lowercased()) in your Master Vault (\(count))"
        case .global:
            return "Active across every repository (\(count))"
        case .dormant:
            return "Active tools with 0 calls in the last 30 days of agent sessions (\(count))"
        case .issues:
            return "Servers with broken commands, expired auth, or config drift (\(count))"
        }
    }
}

public enum InspectedLibraryResource: Equatable, Sendable {
    case server(String)
    case skill(String)
    case plugin(String)
}

/// Unified high-density Library view replacing read-only Master Vault + Global Core + Plugins.
/// Supports MCP Servers, Skills, and Plugins with live Global switches and 1-click Project Scope menus.
public struct LibraryView: View {
    @Bindable var state: AppState
    public let mode: LibraryMode
    @Binding var deletionTarget: DeletionTarget?
    @Binding var editingSkill: SkillDefinition?
    @Binding var editingServer: MCPServerDefinition?
    @Binding var isNewSkillPresented: Bool
    @Binding var inspectedResource: InspectedLibraryResource?
    @Binding var isInspectorPresented: Bool

    @State private var searchText: String = ""
    @State private var selectedFilter: LibraryFilter = .all
    @State private var showBuiltinSkills: Bool = false
    @FocusState private var isSearchFocused: Bool

    public init(
        state: AppState,
        mode: LibraryMode,
        deletionTarget: Binding<DeletionTarget?>,
        editingSkill: Binding<SkillDefinition?>,
        editingServer: Binding<MCPServerDefinition?> = .constant(nil),
        isNewSkillPresented: Binding<Bool> = .constant(false),
        inspectedResource: Binding<InspectedLibraryResource?> = .constant(nil),
        isInspectorPresented: Binding<Bool> = .constant(false)
    ) {
        self.state = state
        self.mode = mode
        self._deletionTarget = deletionTarget
        self._editingSkill = editingSkill
        self._editingServer = editingServer
        self._isNewSkillPresented = isNewSkillPresented
        self._inspectedResource = inspectedResource
        self._isInspectorPresented = isInspectorPresented
    }

    public static func shouldShowGlobalCoreLeanTip(
        mode: LibraryMode,
        globalServerCount: Int,
        store: GuidanceStore = .shared
    ) -> Bool {
        mode == .mcpServers && globalServerCount >= 6 && store.isTipVisible(.globalCoreLean)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
                if let warning = state.vaultLoadWarning {
                    vaultWarningBanner(warning)
                }

                if !GuidanceStore.shared.isChecklistDismissed {
                    GuidanceChecklistStrip(
                        state: state,
                        onOpenInspector: {
                            if !GuidanceStore.shared.rememberedInspectorOpen {
                                WindowRouter.shared.requestToggleInspector()
                            }
                        }
                    )
                }

                modeExplainerStrip

                topControlBar

                if Self.shouldShowGlobalCoreLeanTip(
                    mode: mode,
                    globalServerCount: state.globalServerIds.count
                ) {
                    InlineGuidanceTipStrip(
                        icon: "lightbulb",
                        message: "You have \(state.globalServerIds.count) global MCPs loading in every chat. Move repo-specific tools to Project Scope via each row's Scope menu to stay under Antigravity's 100-tool limit.",
                        actionLabel: "How Scope Works",
                        onAction: {
                            WindowRouter.shared.requestFeatureGuide(tab: .howItWorks, openControlCenterIfNeeded: false)
                        },
                        onDismiss: {
                            GuidanceStore.shared.dismissTip(.globalCoreLean)
                        }
                    )
                }

                switch mode {
                case .mcpServers:
                    mcpServersList
                case .skills:
                    skillsList
                case .plugins:
                    pluginsList
                }
            }
            .padding(DesignTokens.Spacing.md)
        }
        .background(DesignTokens.windowBackground)
        .onChange(of: WindowRouter.shared.focusSearchToken) { _, _ in
            isSearchFocused = true
        }
        .onChange(of: mode) { _, _ in
            selectedFilter = .all
            searchText = ""
        }
    }

    // MARK: - Mode Explainer Strip

    private var modeExplainerStrip: some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.xs) {
            Text(mode.explainerSubtitle)
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: DesignTokens.Spacing.xs)

            InfoPopoverButton(
                title: "How Scopes Work",
                summary: "Every item lives safely in your Master Vault. Choose whether it loads everywhere, in selected repos, or stays parked in the Vault.",
                points: [
                    InfoPopoverPoint(
                        icon: "archivebox",
                        heading: "Vault Only",
                        detail: "Saved in your Master Vault catalog without loading into any agent session."
                    ),
                    InfoPopoverPoint(
                        icon: "globe",
                        heading: "Global Core",
                        detail: "Loaded automatically in every workspace across Antigravity, Claude Code, and OpenCode."
                    ),
                    InfoPopoverPoint(
                        icon: "folder",
                        heading: "Project Scope",
                        detail: "Isolated to specific repositories via each row's Scope menu to keep startup context lean."
                    )
                ],
                reassuranceNote: "Toggling a tool off keeps it safely stored in your Master Vault — nothing is uninstalled.",
                guideTab: .howItWorks,
                helpText: "Learn how Vault Only, Global Core, and Project Scope work"
            )
        }
        .padding(.horizontal, DesignTokens.Spacing.xxs)
    }

    // MARK: - Vault Integrity Warning Banner

    private func vaultWarningBanner(_ warning: String) -> some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.statusWarning)
                .accessibilityHidden(true)

            Text(warning)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(Color.primary)
                .lineLimit(2)

            Spacer(minLength: DesignTokens.Spacing.xs)

            Button("Reveal Vault") {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: PathConstants.vaultDirectory.path)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Open ~/.gemini/manager-vault/ in Finder to inspect preserved backup")

            Button {
                Task { await state.dismissVaultLoadWarning() }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss warning")
            .accessibilityLabel("Dismiss vault warning")
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.vertical, DesignTokens.Spacing.xs)
        .background(DesignTokens.Colors.statusWarningBg)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous)
                .strokeBorder(DesignTokens.Colors.statusWarning.opacity(0.35), lineWidth: DesignTokens.borderStandard)
        )
    }

    // MARK: - Top Control Bar

    private var topControlBar: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            searchInput

            filterChipsBar

            Spacer(minLength: DesignTokens.Spacing.xxs)

            if mode == .mcpServers {
                Button {
                    editingServer = MCPServerDefinition(id: "", name: "", category: "Tools", config: [:])
                } label: {
                    Label("New MCP", systemImage: "plus")
                        .font(DesignTokens.Typography.metaMedium)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Configure a new MCP server manually")
                .accessibilityLabel("New MCP Server")
            }

            if mode == .skills {
                Button {
                    isNewSkillPresented = true
                } label: {
                    Label("New Skill", systemImage: "plus")
                        .font(DesignTokens.Typography.metaMedium)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Create a new SKILL.md or import from folder/GitHub")
                .accessibilityLabel("New Skill")
            }

            Button {
                WindowRouter.shared.requestOmniImport(openControlCenterIfNeeded: false)
            } label: {
                Label("Import", systemImage: "square.and.arrow.down")
                    .font(DesignTokens.Typography.metaMedium)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help("Omni-Import JSON, CLI command, or GitHub/skills.sh URL (⌘I)")
            .accessibilityLabel("Omni-Import")
        }
    }

    private var searchInput: some View {
        HStack(spacing: DesignTokens.Spacing.xxs) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(Color.secondary)
                .accessibilityHidden(true)

            TextField(mode.searchPlaceholder, text: $searchText)
                .textFieldStyle(.plain)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(Color.primary)
                .focused($isSearchFocused)
                .frame(minWidth: 150, maxWidth: 220)
                .accessibilityLabel(mode.searchPlaceholder)

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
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
                .help("Focus search field (⌘F)")
                .accessibilityLabel("Focus search")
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
    }

    private var filterChipsBar: some View {
        let counts = filterCounts
        return HStack(spacing: DesignTokens.Spacing.xxs) {
            ForEach(LibraryFilter.allCases) { filter in
                let count = counts[filter] ?? 0
                let isSelected = selectedFilter == filter
                Button {
                    withAnimation(DesignTokens.snappySpring) {
                        selectedFilter = filter
                    }
                } label: {
                    HStack(spacing: DesignTokens.Spacing.xxs) {
                        Text(filter.rawValue)
                            .font(DesignTokens.Typography.metaMedium)
                        Text("\(count)")
                            .font(DesignTokens.Typography.metaMonospaced)
                            .monospacedDigit()
                            .opacity(isSelected ? 0.9 : 0.75)
                    }
                    .foregroundStyle(isSelected ? Color.white : Color.secondary)
                    .padding(.horizontal, DesignTokens.Spacing.xs)
                    .padding(.vertical, DesignTokens.Spacing.xxs)
                    .background(
                        RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                            .fill(isSelected ? Color.accentColor : Color(nsColor: .controlBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                            .strokeBorder(
                                isSelected ? Color.clear : Color(nsColor: .separatorColor),
                                lineWidth: DesignTokens.borderHairline
                            )
                    )
                }
                .buttonStyle(.plain)
                .help(filter.tooltip(for: mode, count: count))
                .accessibilityLabel("Filter: \(filter.rawValue), \(count) items")
            }
        }
    }

    private var filterCounts: [LibraryFilter: Int] {
        switch mode {
        case .mcpServers:
            let all = state.servers
            let globalCount = all.filter { state.globalServerIds.contains($0.id) }.count
            let dormantCount = all.filter { isServerDormant($0) }.count
            let issueCount = all.filter { serverHasIssue($0) }.count
            return [.all: all.count, .global: globalCount, .dormant: dormantCount, .issues: issueCount]

        case .skills:
            let all = state.skills
            let globalCount = all.filter { state.globalSkillIds.contains($0.id) }.count
            let dormantCount = all.filter { isSkillDormant($0) }.count
            return [.all: all.count, .global: globalCount, .dormant: dormantCount, .issues: 0]

        case .plugins:
            let all = state.plugins
            let globalCount = all.filter { state.globalPluginIds.contains($0.id) }.count
            let dormantCount = all.filter { isPluginDormant($0) }.count
            return [.all: all.count, .global: globalCount, .dormant: dormantCount, .issues: 0]
        }
    }

    // MARK: - MCP Servers List

    private var filteredServers: [MCPServerDefinition] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filter = selectedFilter
        let globalIds = state.globalServerIds
        return state.servers.filter { server in
            let matchesQuery = query.isEmpty
                || server.name.localizedCaseInsensitiveContains(query)
                || server.id.localizedCaseInsensitiveContains(query)
                || server.displayEndpoint.localizedCaseInsensitiveContains(query)
                || server.category.localizedCaseInsensitiveContains(query)
            guard matchesQuery else { return false }
            switch filter {
            case .all: return true
            case .global: return globalIds.contains(server.id)
            case .dormant: return isServerDormant(server)
            case .issues: return serverHasIssue(server)
            }
        }
    }

    @ViewBuilder
    private var mcpServersList: some View {
        let list = filteredServers
        if state.servers.isEmpty {
            emptyLibraryState(
                title: "No MCP Servers in Vault",
                description: "Import a server with ⌘I or add one manually to share across Antigravity, Claude Code, and OpenCode."
            )
        } else if list.isEmpty {
            emptyFilterState
        } else {
            listContainer(
                headerTitle: "MCP Servers",
                count: list.count,
                trailingCaption: "\(state.globalServerIds.count) Global · Toggle switch for Global Core, click scope pill for projects"
            ) {
                ForEach(list) { server in
                    mcpRow(for: server)
                }
            }
        }
    }

    private func mcpRow(for server: MCPServerDefinition) -> some View {
        let isGlobal = state.globalServerIds.contains(server.id)
        let scopedProjectsCount = state.projects.filter { $0.enabledMCPServerIds.contains(server.id) }.count
        let health = state.mcpHealthByServerId[server.id]
        let stats = state.contextUsage.mcpStats(for: server.id)
        let footprint = state.contextUsage.mcpFootprint(for: server.id)
        let isDormant = isServerDormant(server)
        let status: SemanticStatus = {
            if health?.state == .error { return .error }
            if isGlobal { return .active }
            if scopedProjectsCount > 0 { return .projectLinked }
            return .inactive
        }()
        let hasScanned = state.contextUsage.scannedSessionsCount > 0
        let scopeBadge: HighDensityScopeBadge = {
            if isGlobal {
                return .global
            }
            if scopedProjectsCount > 0 {
                return .projectCount(scopedProjectsCount)
            }
            return .vault
        }()
        let transportShort: String = {
            if let explicit = server.config["type"]?.stringValue?.lowercased(), explicit == "sse" {
                return "SSE"
            }
            return server.isRemote ? "HTTP" : "stdio"
        }()

        return HighDensityRow(
            status: status,
            title: server.name,
            subtitle: server.displayEndpoint,
            transportBadge: transportShort,
            scope: scopeBadge,
            scopeMenuActions: serverScopeMenuActions(for: server, isGlobal: isGlobal, stats: stats),
            calls30d: hasScanned ? stats.totalCalls30d : nil,
            isDormant: isDormant,
            footprintTokens: footprint.claudeStartupTokens > 0 ? footprint.claudeStartupTokens : nil,
            warning: HighDensityRowWarning.from(health),
            isOn: Binding(
                get: { state.globalServerIds.contains(server.id) },
                set: { _ in state.toggleGlobalServer(id: server.id) }
            ),
            toggleHelp: isGlobal
                ? "Disable \(server.name) in Global Core"
                : "Enable \(server.name) in Global Core (all workspaces)",
            isSelected: inspectedResource == .server(server.id),
            onTap: {
                inspectedResource = .server(server.id)
            },
            onEdit: {
                editingServer = server
            },
            onInspect: {
                inspectedResource = .server(server.id)
                withAnimation(DesignTokens.snappySpring) {
                    isInspectorPresented = true
                }
            },
            onReveal: {
                NSWorkspace.shared.selectFile(PathConstants.vaultMCPFile.path, inFileViewerRootedAtPath: "")
            },
            extraActions: [
                .delete {
                    deletionTarget = .server(server)
                }
            ]
        )
    }

    private func serverScopeMenuActions(
        for server: MCPServerDefinition,
        isGlobal: Bool,
        stats: ResourceUsageStats
    ) -> [HighDensityScopeMenuAction] {
        var actions: [HighDensityScopeMenuAction] = [
            HighDensityScopeMenuAction(
                id: "global-toggle",
                title: "Global Core (All Workspaces)",
                systemImage: "globe",
                isChecked: isGlobal,
                action: { state.toggleGlobalServer(id: server.id) }
            )
        ]

        if isGlobal && !stats.usedProjectIds.isEmpty {
            let validCount = stats.usedProjectIds.filter { id in state.projects.contains { $0.id == id } }.count
            if validCount > 0 {
                actions.append(
                    HighDensityScopeMenuAction(
                        id: "demote-used",
                        title: "Move to \(validCount) Used Project\(validCount == 1 ? "" : "s") Only",
                        systemImage: "arrow.down.right.circle",
                        action: { state.moveGlobalResourceToUsedProjects(kind: .mcp, id: server.id) }
                    )
                )
            }
        }

        for project in state.projects {
            let isEnabled = project.enabledMCPServerIds.contains(server.id)
            actions.append(
                HighDensityScopeMenuAction(
                    id: "proj-\(project.id)",
                    title: project.name,
                    systemImage: "folder",
                    isChecked: isEnabled,
                    action: { state.toggleProjectServer(projectId: project.id, serverId: server.id) }
                )
            )
        }
        return actions
    }

    // MARK: - Skills List

    private var filteredSkills: [SkillDefinition] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filter = selectedFilter
        let globalIds = state.globalSkillIds
        return state.skills.filter { skill in
            let matchesQuery = query.isEmpty
                || skill.name.localizedCaseInsensitiveContains(query)
                || skill.id.localizedCaseInsensitiveContains(query)
                || skill.description.localizedCaseInsensitiveContains(query)
                || skill.category.localizedCaseInsensitiveContains(query)
            guard matchesQuery else { return false }
            switch filter {
            case .all: return true
            case .global: return globalIds.contains(skill.id)
            case .dormant: return isSkillDormant(skill)
            case .issues: return false
            }
        }
    }

    private var filteredBuiltins: [SkillDefinition] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return state.builtinSkills.filter { skill in
            query.isEmpty
                || skill.name.localizedCaseInsensitiveContains(query)
                || skill.id.localizedCaseInsensitiveContains(query)
                || skill.description.localizedCaseInsensitiveContains(query)
        }
    }

    @ViewBuilder
    private var skillsList: some View {
        let list = filteredSkills
        let builtins = filteredBuiltins

        if state.skills.isEmpty && state.builtinSkills.isEmpty {
            emptyLibraryState(
                title: "No Skills in Vault",
                description: "Create a SKILL.md or import one from GitHub or skills.sh with ⌘I."
            )
        } else if list.isEmpty && (builtins.isEmpty || selectedFilter != .all) {
            emptyFilterState
        } else {
            if !list.isEmpty {
                listContainer(
                    headerTitle: "Master Vault Skills",
                    count: list.count,
                    trailingCaption: "\(state.globalSkillIds.count) Global · Toggle switch for Global Core, click scope pill for projects"
                ) {
                    ForEach(list) { skill in
                        skillRow(for: skill)
                    }
                }
            }

            if !builtins.isEmpty && selectedFilter == .all {
                DisclosureGroup(isExpanded: $showBuiltinSkills) {
                    VStack(spacing: 2) {
                        ForEach(builtins) { builtin in
                            HighDensityRow(
                                status: .active,
                                title: builtin.name,
                                subtitle: builtin.description,
                                transportBadge: builtin.category,
                                scope: .builtin,
                                isSelected: inspectedResource == .skill(builtin.id),
                                onTap: { inspectedResource = .skill(builtin.id) },
                                onEdit: { editingSkill = builtin },
                                onReveal: { NSWorkspace.shared.selectFile(builtin.path, inFileViewerRootedAtPath: "") }
                            )
                        }
                    }
                    .padding(.top, DesignTokens.Spacing.xxs)
                } label: {
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Text("System Built-in Skills")
                            .font(DesignTokens.Typography.sectionHeader)
                            .foregroundStyle(Color.secondary)
                        Text("\(builtins.count)")
                            .font(DesignTokens.Typography.metaMonospaced)
                            .monospacedDigit()
                            .foregroundStyle(Color.secondary)
                        Spacer()
                    }
                }
                .padding(DesignTokens.Spacing.sm)
                .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
            }
        }
    }

    private func skillRow(for skill: SkillDefinition) -> some View {
        let isGlobal = state.globalSkillIds.contains(skill.id)
        let scopedProjectsCount = state.projects.filter { $0.enabledSkillIds.contains(skill.id) }.count
        let stats = state.contextUsage.skillStats(for: skill.id)
        let footprint = state.contextUsage.skillFootprint(for: skill.id)
        let isDormant = isSkillDormant(skill)
        let hasScanned = state.contextUsage.scannedSessionsCount > 0
        let status: SemanticStatus = isGlobal ? .active : (scopedProjectsCount > 0 ? .projectLinked : .inactive)
        let scopeBadge: HighDensityScopeBadge = {
            if isGlobal {
                return .global
            }
            if scopedProjectsCount > 0 {
                return .projectCount(scopedProjectsCount)
            }
            return .vault
        }()

        return HighDensityRow(
            status: status,
            title: skill.name,
            subtitle: skill.description.isEmpty ? skill.id : skill.description,
            transportBadge: skill.category,
            scope: scopeBadge,
            scopeMenuActions: skillScopeMenuActions(for: skill, isGlobal: isGlobal, stats: stats),
            calls30d: hasScanned ? stats.totalCalls30d : nil,
            isDormant: isDormant,
            footprintTokens: footprint.antigravityStartupTokens > 0 ? footprint.antigravityStartupTokens : nil,
            isOn: Binding(
                get: { state.globalSkillIds.contains(skill.id) },
                set: { _ in state.toggleGlobalSkill(id: skill.id) }
            ),
            toggleHelp: isGlobal
                ? "Disable \(skill.name) in Global Core"
                : "Enable \(skill.name) in Global Core (all workspaces)",
            isSelected: inspectedResource == .skill(skill.id),
            onTap: {
                inspectedResource = .skill(skill.id)
            },
            onEdit: {
                editingSkill = skill
            },
            onInspect: {
                inspectedResource = .skill(skill.id)
                withAnimation(DesignTokens.snappySpring) {
                    isInspectorPresented = true
                }
            },
            onReveal: {
                NSWorkspace.shared.selectFile(skill.path, inFileViewerRootedAtPath: "")
            },
            extraActions: [
                .delete {
                    deletionTarget = .skill(skill)
                }
            ]
        )
    }

    private func skillScopeMenuActions(
        for skill: SkillDefinition,
        isGlobal: Bool,
        stats: ResourceUsageStats
    ) -> [HighDensityScopeMenuAction] {
        var actions: [HighDensityScopeMenuAction] = [
            HighDensityScopeMenuAction(
                id: "global-toggle",
                title: "Global Core (All Workspaces)",
                systemImage: "globe",
                isChecked: isGlobal,
                action: { state.toggleGlobalSkill(id: skill.id) }
            )
        ]

        if isGlobal && !stats.usedProjectIds.isEmpty {
            let validCount = stats.usedProjectIds.filter { id in state.projects.contains { $0.id == id } }.count
            if validCount > 0 {
                actions.append(
                    HighDensityScopeMenuAction(
                        id: "demote-used",
                        title: "Move to \(validCount) Used Project\(validCount == 1 ? "" : "s") Only",
                        systemImage: "arrow.down.right.circle",
                        action: { state.moveGlobalResourceToUsedProjects(kind: .skill, id: skill.id) }
                    )
                )
            }
        }

        for project in state.projects {
            let isEnabled = project.enabledSkillIds.contains(skill.id)
            actions.append(
                HighDensityScopeMenuAction(
                    id: "proj-\(project.id)",
                    title: project.name,
                    systemImage: "folder",
                    isChecked: isEnabled,
                    action: { state.toggleProjectSkill(projectId: project.id, skillId: skill.id) }
                )
            )
        }
        return actions
    }

    // MARK: - Plugins List

    private var filteredPlugins: [PluginDefinition] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filter = selectedFilter
        let globalIds = state.globalPluginIds
        return state.plugins.filter { plugin in
            let matchesQuery = query.isEmpty
                || plugin.name.localizedCaseInsensitiveContains(query)
                || plugin.id.localizedCaseInsensitiveContains(query)
                || plugin.description.localizedCaseInsensitiveContains(query)
            guard matchesQuery else { return false }
            switch filter {
            case .all: return true
            case .global: return globalIds.contains(plugin.id)
            case .dormant: return isPluginDormant(plugin)
            case .issues: return false
            }
        }
    }

    @ViewBuilder
    private var pluginsList: some View {
        let list = filteredPlugins
        if state.plugins.isEmpty {
            emptyLibraryState(
                title: "No Plugins Installed",
                description: "Plugins placed in ~/.gemini/manager-vault/plugins/ or installed in Claude/Antigravity appear here."
            )
        } else if list.isEmpty {
            emptyFilterState
        } else {
            listContainer(
                headerTitle: "Plugin Bundles",
                count: list.count,
                trailingCaption: "\(state.globalPluginIds.count) Global · Toggle switch for Global Core, click scope pill for projects"
            ) {
                ForEach(list) { plugin in
                    pluginRow(for: plugin)
                }
            }
        }
    }

    private func pluginRow(for plugin: PluginDefinition) -> some View {
        let isGlobal = state.globalPluginIds.contains(plugin.id)
        let scopedProjectsCount = state.projects.filter { $0.enabledPluginIds.contains(plugin.id) }.count
        let hasScanned = state.contextUsage.scannedSessionsCount > 0
        let calls30d = PluginUsageHelper.calls30d(for: plugin.id, projectId: nil, in: state.contextUsage)
        let footprint = state.contextUsage.pluginFootprint(for: plugin.id)
        let isDormant = isPluginDormant(plugin)
        let status: SemanticStatus = isGlobal ? .active : (scopedProjectsCount > 0 ? .projectLinked : .inactive)
        let scopeBadge: HighDensityScopeBadge = {
            if isGlobal {
                return .global
            }
            if scopedProjectsCount > 0 {
                return .projectCount(scopedProjectsCount)
            }
            return .vault
        }()

        let badgeParts: [String] = {
            var parts: [String] = []
            if let version = plugin.version, !version.isEmpty {
                parts.append(version.hasPrefix("v") ? version : "v\(version)")
            }
            if plugin.hasMCP && plugin.hasSkills {
                parts.append("MCP + Skills")
            } else if plugin.hasMCP {
                parts.append("MCP")
            } else if plugin.hasSkills {
                parts.append("Skills")
            }
            return parts
        }()
        let transportTag = badgeParts.isEmpty ? "Plugin" : badgeParts.joined(separator: " · ")

        return HighDensityRow(
            status: status,
            title: plugin.name,
            subtitle: plugin.description.isEmpty ? plugin.id : plugin.description,
            transportBadge: transportTag,
            scope: scopeBadge,
            scopeMenuActions: pluginScopeMenuActions(for: plugin, isGlobal: isGlobal),
            calls30d: hasScanned ? calls30d : nil,
            isDormant: isDormant,
            footprintTokens: footprint.claudeStartupTokens > 0 ? footprint.claudeStartupTokens : nil,
            isOn: Binding(
                get: { state.globalPluginIds.contains(plugin.id) },
                set: { _ in state.toggleGlobalPlugin(id: plugin.id) }
            ),
            toggleHelp: isGlobal
                ? "Disable \(plugin.name) in Global Core"
                : "Enable \(plugin.name) in Global Core (all workspaces)",
            isSelected: inspectedResource == .plugin(plugin.id),
            onTap: {
                inspectedResource = .plugin(plugin.id)
            },
            onInspect: {
                inspectedResource = .plugin(plugin.id)
                withAnimation(DesignTokens.snappySpring) {
                    isInspectorPresented = true
                }
            },
            onReveal: {
                NSWorkspace.shared.selectFile(plugin.path, inFileViewerRootedAtPath: "")
            },
            extraActions: [
                .delete {
                    deletionTarget = .plugin(plugin)
                }
            ]
        )
    }

    private func pluginScopeMenuActions(
        for plugin: PluginDefinition,
        isGlobal: Bool
    ) -> [HighDensityScopeMenuAction] {
        var actions: [HighDensityScopeMenuAction] = [
            HighDensityScopeMenuAction(
                id: "global-toggle",
                title: "Global Core (All Workspaces)",
                systemImage: "globe",
                isChecked: isGlobal,
                action: { state.toggleGlobalPlugin(id: plugin.id) }
            )
        ]

        if isGlobal {
            let validProjectIds = Set(state.projects.map(\.id))
            let usedProjects = PluginUsageHelper.usedProjectIds(
                for: plugin.id,
                in: state.contextUsage,
                validProjectIds: validProjectIds
            )
            if !usedProjects.isEmpty {
                actions.append(
                    HighDensityScopeMenuAction(
                        id: "demote-used",
                        title: "Move to \(usedProjects.count) Used Project\(usedProjects.count == 1 ? "" : "s") Only",
                        systemImage: "arrow.down.right.circle",
                        action: {
                            state.demoteGlobalResourceToProjects(
                                kind: .plugin,
                                id: plugin.id,
                                projectIds: usedProjects
                            )
                        }
                    )
                )
            }
        }

        for project in state.projects {
            let isEnabled = project.enabledPluginIds.contains(plugin.id)
            actions.append(
                HighDensityScopeMenuAction(
                    id: "proj-\(project.id)",
                    title: project.name,
                    systemImage: "folder",
                    isChecked: isEnabled,
                    action: { state.toggleProjectPlugin(projectId: project.id, pluginId: plugin.id) }
                )
            )
        }
        return actions
    }

    // MARK: - Dormancy & Issue Predicates

    private func isServerDormant(_ server: MCPServerDefinition) -> Bool {
        guard state.contextUsage.scannedSessionsCount > 0 else { return false }
        let isActive = state.globalServerIds.contains(server.id)
            || state.projects.contains { $0.enabledMCPServerIds.contains(server.id) }
        return isActive && state.contextUsage.mcpStats(for: server.id).totalCalls30d == 0
    }

    private func serverHasIssue(_ server: MCPServerDefinition) -> Bool {
        guard let health = state.mcpHealthByServerId[server.id] else { return false }
        return health.state == .error || health.state == .warning
    }

    private func isSkillDormant(_ skill: SkillDefinition) -> Bool {
        guard state.contextUsage.scannedSessionsCount > 0 else { return false }
        let isActive = state.globalSkillIds.contains(skill.id)
            || state.projects.contains { $0.enabledSkillIds.contains(skill.id) }
        return isActive && state.contextUsage.skillStats(for: skill.id).totalCalls30d == 0
    }

    private func isPluginDormant(_ plugin: PluginDefinition) -> Bool {
        guard state.contextUsage.scannedSessionsCount > 0 else { return false }
        let isActive = state.globalPluginIds.contains(plugin.id)
            || state.projects.contains { $0.enabledPluginIds.contains(plugin.id) }
        guard isActive else { return false }
        return PluginUsageHelper.calls30d(for: plugin.id, projectId: nil, in: state.contextUsage) == 0
    }

    // MARK: - Containers & Empty States

    private func listContainer<Content: View>(
        headerTitle: String,
        count: Int,
        trailingCaption: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Text(headerTitle)
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(Color.secondary)
                Text("\(count)")
                    .font(DesignTokens.Typography.metaMonospaced)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondary)
                Spacer()
                Text(trailingCaption)
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(DesignTokens.inkTertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .padding(.bottom, DesignTokens.Spacing.xxs)

            LazyVStack(spacing: 2) {
                content()
            }
            .padding(DesignTokens.Spacing.xxs)
            .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
        }
    }

    private func emptyLibraryState(title: String, description: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: mode.emptyIcon)
        } description: {
            Text(description)
        } actions: {
            Button("Import with ⌘I") {
                WindowRouter.shared.requestOmniImport(openControlCenterIfNeeded: false)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DesignTokens.Spacing.xl)
    }

    private var emptyFilterState: some View {
        ContentUnavailableView {
            Label("No Matching \(mode.rawValue)", systemImage: "magnifyingglass")
        } description: {
            Text(searchText.isEmpty ? "No resources match the \(selectedFilter.rawValue) filter." : "No results for \"\(searchText)\".")
        } actions: {
            Button("Reset Filters") {
                searchText = ""
                selectedFilter = .all
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DesignTokens.Spacing.xl)
    }
}
