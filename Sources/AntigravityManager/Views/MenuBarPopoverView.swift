import SwiftUI
import AppKit

public enum MenuBarResourceTab: String, CaseIterable, Sendable {
    case all = "All"
    case mcp = "MCP"
    case skills = "Skills"
    case plugins = "Plugins"
}

public struct MenuBarPopoverView: View {
    @Bindable var state: AppState
    @State private var selectedTab: MenuBarResourceTab = .all
    @State private var searchText: String = ""
    @State private var showActiveOnly: Bool = false
    @State private var showDormantPruneStrip: Bool = false
    @State private var isRecommendationsExpanded: Bool = false
    @State private var expandedResourceKey: String? = nil
    @State private var isHoveredControlCenter: Bool = false
    @State private var isHoveredQuick: Bool = false
    @State private var isHoveredImport: Bool = false
    @State private var isHoveredSync: Bool = false
    @State private var isHoveredSettings: Bool = false
    @FocusState private var isSearchFocused: Bool

    public init(state: AppState) {
        self.state = state
    }

    public var body: some View {
        let contextSummary = state.contextSummary(for: state.selectedProject)
        let projectRecs = state.selectedProject.map { state.projectRecommendations[$0.id] ?? [] } ?? []
        let projectStackLabels = state.selectedProject.map { state.projectStackLabels[$0.id] ?? [] } ?? []
        let dismissedRecCount = state.selectedProject.map { state.dismissedRecommendationCount(for: $0.id) } ?? 0
        let showsRecommendations = state.selectedProject != nil && (!projectRecs.isEmpty || dismissedRecCount > 0)
        let hasScannedSessions = state.contextUsage.scannedSessionsCount > 0
        let showsDormantStrip = showDormantPruneStrip && hasScannedSessions && contextSummary.totalDormantCount > 0

        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            // MARK: Zone 1 — Slim Workspace Bar & Ambient Pulse/Guardrails
            workspaceBar(summary: contextSummary)

            MenuBarPulseStrip(state: state)

            if showsDormantStrip {
                dormantPruneStrip(summary: contextSummary)
            }

            if let selectedProject = state.selectedProject, showsRecommendations {
                MenuBarRecommendationsSection(
                    state: state,
                    projectId: selectedProject.id,
                    recommendations: projectRecs,
                    stackLabels: projectStackLabels,
                    initiallyExpanded: false,
                    onExpandedChange: { expanded in
                        isRecommendationsExpanded = expanded
                    }
                )
            }

            Divider()
                .background(Color(nsColor: .separatorColor).opacity(0.6))

            // MARK: Zone 2 — Auto-Focused Unified Search + Single-Row Filter
            unifiedSearchAndFilterSection

            // MARK: Zone 3 — High-Density Scannable Resource List
            resourceListSection(
                showsDormantStrip: showsDormantStrip,
                showsRecommendations: showsRecommendations
            )

            if let feedback = state.popoverFeedback {
                autoSyncFeedbackBanner(feedback)
            }

            Divider()
                .background(Color(nsColor: .separatorColor).opacity(0.6))

            // MARK: Zone 4 — Single-Line Compact Footer
            compactFooterBar
        }
        .padding(DesignTokens.Spacing.sm)
        .frame(width: DesignTokens.Dimensions.popoverWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.md, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: DesignTokens.borderStandard)
        )
        .onAppear {
            guard !PathConstants.isRunningUnderTests else { return }
            Task { @MainActor in
                isSearchFocused = true
            }
            if state.autoFollowWorkspace {
                Task { @MainActor in
                    await state.workspaceMonitor.checkIDefocusWorkspace()
                }
            }
        }
        .onChange(of: selectedTab) { _, _ in
            expandedResourceKey = nil
        }
        .onChange(of: state.selectedProjectId) { _, _ in
            expandedResourceKey = nil
            showDormantPruneStrip = false
            isRecommendationsExpanded = false
        }
        .onChange(of: state.plugins.count) { _, newCount in
            if newCount == 0 && selectedTab == .plugins {
                selectedTab = .all
            }
        }
        .onExitCommand {
            WindowRouter.dismissPopover()
        }
    }

    // MARK: - Zone 1: Slim Workspace Bar

    private func workspaceBar(summary: WorkspaceContextSummary) -> some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            scopeSelectorMenu
                .frame(maxWidth: .infinity, alignment: .leading)

            healthPillButton(summary: summary)
                .fixedSize()

            workspaceActionsMenu
                .fixedSize()
        }
        .frame(minHeight: 28)
    }

    private var scopeSelectorMenu: some View {
        let isAutoDetected = state.selectedProject != nil
            && state.autoFollowWorkspace
            && state.activeWorkspaceSource != nil
        let scopeTitle = state.selectedProject?.name ?? "Global Core"
        let scopeIcon = state.selectedProject != nil ? "folder.fill" : "globe"

        return Menu {
            Button {
                state.selectedProjectId = nil
                state.navigationSelection = .globalCore
            } label: {
                HStack {
                    if state.selectedProjectId == nil {
                        Image(systemName: "checkmark")
                    }
                    Text("Global Core (All Workspaces)")
                }
            }

            if !state.projects.isEmpty {
                Divider()
                ForEach(state.projects) { project in
                    Button {
                        state.selectedProjectId = project.id
                        state.navigationSelection = .project(project.id)
                    } label: {
                        HStack {
                            if state.selectedProjectId == project.id {
                                Image(systemName: "checkmark")
                            }
                            Text(project.name)
                        }
                    }
                }
            }

            Divider()

            Button {
                state.autoFollowWorkspace.toggle()
                if state.autoFollowWorkspace {
                    Task { @MainActor in
                        await state.workspaceMonitor.checkIDefocusWorkspace()
                    }
                }
            } label: {
                HStack {
                    if state.autoFollowWorkspace {
                        Image(systemName: "checkmark")
                    }
                    Text("Auto-Follow Active Workspace")
                }
            }
        } label: {
            HStack(spacing: DesignTokens.Spacing.xxs) {
                Image(systemName: scopeIcon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(state.selectedProject != nil ? Color.accentColor : Color(nsColor: .systemOrange))
                    .accessibilityHidden(true)

                Text(scopeTitle)
                    .font(DesignTokens.Typography.sectionTitle)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if isAutoDetected {
                    Circle()
                        .fill(Color(nsColor: .systemGreen))
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .imageScale(.small)
                    .foregroundStyle(Color.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .padding(.vertical, DesignTokens.Spacing.xxs)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.8))
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: DesignTokens.borderHairline)
            )
        }
        .menuStyle(.borderlessButton)
        .help(scopeMenuTooltip)
        .accessibilityLabel("Workspace scope: \(scopeTitle)")
    }

    private var scopeMenuTooltip: String {
        if let project = state.selectedProject {
            let sourceText = state.activeWorkspaceSource.map { " · auto-detected via \($0)" } ?? ""
            return "\(project.name) (\(MCPServerDefinition.abbreviatingHome(project.path)))\(sourceText)"
        }
        return "Global Core — resources active across all workspaces"
    }

    private func healthPillButton(summary: WorkspaceContextSummary) -> some View {
        let accent = healthAccentColor(for: summary)
        let bg = healthBackgroundColor(for: summary)
        let label = healthPillLabel(for: summary)
        let hasDormant = state.contextUsage.scannedSessionsCount > 0 && summary.totalDormantCount > 0

        return Button {
            if hasDormant {
                withAnimation(DesignTokens.snappySpring) {
                    showDormantPruneStrip.toggle()
                }
            } else {
                state.navigationSelection = .health
                WindowRouter.triggerOpen()
            }
        } label: {
            HStack(spacing: DesignTokens.Spacing.xxs) {
                Circle()
                    .fill(accent)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)

                Text(label)
                    .font(DesignTokens.Typography.metaMonospaced)
                    .monospacedDigit()
                    .foregroundStyle(accent)
                    .lineLimit(1)
            }
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .padding(.vertical, DesignTokens.Spacing.xxs)
            .background(bg)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        showDormantPruneStrip ? accent.opacity(0.55) : accent.opacity(0.22),
                        lineWidth: DesignTokens.borderHairline
                    )
            )
        }
        .buttonStyle(.plain)
        .help(healthTooltip(for: summary))
        .accessibilityLabel("Context health \(label)")
    }

    private func healthPillLabel(for summary: WorkspaceContextSummary) -> String {
        if summary.isOverToolCeiling || summary.isNearToolCeiling {
            return "\(summary.antigravityToolCount)/\(summary.antigravityToolLimit) tools"
        }
        switch summary.health {
        case .bloated, .heavy:
            if summary.claudeStartupTokens >= 1_000 {
                return "\(summary.health.badgeLabel) · ~\(summary.formattedClaudeTokens)"
            }
            return summary.health.badgeLabel
        case .clean:
            if summary.antigravityToolCount > 0 {
                return "\(summary.antigravityToolCount)/\(summary.antigravityToolLimit) tools"
            }
            return "Clean"
        }
    }

    private func healthAccentColor(for summary: WorkspaceContextSummary) -> Color {
        switch summary.health {
        case .clean: return Color(nsColor: .systemGreen)
        case .heavy: return Color(nsColor: .systemOrange)
        case .bloated: return Color(nsColor: .systemRed)
        }
    }

    private func healthBackgroundColor(for summary: WorkspaceContextSummary) -> Color {
        switch summary.health {
        case .clean: return DesignTokens.Colors.statusSuccessBg
        case .heavy: return DesignTokens.Colors.statusWarningBg
        case .bloated: return DesignTokens.Colors.statusErrorBg
        }
    }

    private func healthTooltip(for summary: WorkspaceContextSummary) -> String {
        let base = "Context Health: \(summary.health.badgeLabel) · \(summary.antigravityToolCount)/\(summary.antigravityToolLimit) tools · ~\(summary.formattedAntigravityTokens) tok (Antigravity) / ~\(summary.formattedClaudeTokens) tok (Claude Code)"
        if state.contextUsage.scannedSessionsCount > 0 && summary.totalDormantCount > 0 {
            return "\(base)\n\(summary.totalDormantCount) dormant in 30d — click to prune"
        }
        return "\(base)\nClick to open Health & Diagnostics"
    }

    private func dormantPruneStrip(summary: WorkspaceContextSummary) -> some View {
        let projectDormant = summary.dormantProjectTotalCount
        let totalDormant = summary.totalDormantCount

        return HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(nsColor: .systemOrange))
                .accessibilityHidden(true)

            Text("\(totalDormant) dormant in 30d")
                .font(DesignTokens.Typography.metaMedium)
                .foregroundStyle(Color.primary)
                .lineLimit(1)

            Spacer(minLength: DesignTokens.Spacing.xxs)

            if let selectedProject = state.selectedProject, projectDormant > 0 {
                Button {
                    state.disableDormantProjectResources(projectId: selectedProject.id)
                    withAnimation(DesignTokens.snappySpring) {
                        showDormantPruneStrip = false
                    }
                } label: {
                    Text("Prune \(projectDormant) Dormant")
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, DesignTokens.Spacing.xs)
                        .padding(.vertical, 2)
                        .background(Color.accentColor)
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Disable \(projectDormant) unused Project Scope resource\(projectDormant == 1 ? "" : "s") in \(selectedProject.name)")
                .accessibilityLabel("Prune \(projectDormant) dormant resources")
            } else {
                Button {
                    state.navigationSelection = .health
                    WindowRouter.triggerOpen()
                } label: {
                    Text("Review \(totalDormant) Global")
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, DesignTokens.Spacing.xs)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Inspect dormant Global Core resources in Health & Diagnostics")
                .accessibilityLabel("Review \(totalDormant) dormant global resources")
            }

            Button {
                withAnimation(DesignTokens.snappySpring) {
                    showDormantPruneStrip = false
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("Hide dormant prune strip")
            .accessibilityLabel("Close dormant strip")
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, DesignTokens.Spacing.xxs)
        .frame(minHeight: 30)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: DesignTokens.borderHairline)
        )
    }

    private var workspaceActionsMenu: some View {
        Menu {
            if let selected = state.selectedProject {
                Button {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: selected.path)
                } label: {
                    Label("Open in Finder", systemImage: "folder")
                }

                Button {
                    state.openTerminal(for: selected.path)
                } label: {
                    Label("Open in Terminal", systemImage: "terminal")
                }

                Button {
                    state.syncProject(selected)
                } label: {
                    Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                }

                Divider()

                if !state.stackPresets.isEmpty {
                    Menu {
                        ForEach(state.stackPresets) { preset in
                            Button {
                                state.applyStackPreset(preset, to: selected, replaceExisting: false)
                            } label: {
                                Label(preset.name, systemImage: preset.iconName)
                            }
                        }
                    } label: {
                        Label("Apply Stack Preset", systemImage: "square.stack.3d.up")
                    }
                }

                let otherProjects = state.projects.filter { $0.id != selected.id }
                if !otherProjects.isEmpty {
                    Menu {
                        ForEach(otherProjects) { source in
                            Menu(source.name) {
                                Button("Merge into \(selected.name)") {
                                    state.copySetup(from: source.id, to: selected.id, mode: .merge)
                                }
                                Button("Replace \(selected.name) Setup") {
                                    state.copySetup(from: source.id, to: selected.id, mode: .replace)
                                }
                            }
                        }
                    } label: {
                        Label("Copy Setup", systemImage: "doc.on.doc")
                    }
                }

                Divider()

                Button {
                    state.navigationSelection = .project(selected.id)
                    WindowRouter.triggerOpen()
                } label: {
                    Label("Open in Control Center", systemImage: "macwindow")
                }
            } else {
                Button {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: PathConstants.vaultDirectory.path)
                } label: {
                    Label("Open Vault in Finder", systemImage: "folder")
                }

                Button {
                    state.syncAll()
                } label: {
                    Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                }

                Button {
                    state.navigationSelection = .globalCore
                    WindowRouter.triggerOpen()
                } label: {
                    Label("Open Global Core", systemImage: "macwindow")
                }
            }

            Divider()

            Button {
                WindowRouter.shared.requestFeatureGuide(tab: .howItWorks)
            } label: {
                Label("Feature Guide & Shortcuts…", systemImage: "questionmark.circle")
            }

            Divider()

            Button(role: .destructive) {
                NSApplication.shared.terminate(nil)
            } label: {
                Label("Quit agymg", systemImage: "power")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.secondary)
                .frame(width: 24, height: 24)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.8))
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: DesignTokens.borderHairline)
                )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help("Workspace actions: Finder, Terminal, Sync, Stack Presets, Copy Setup")
        .accessibilityLabel("Workspace actions")
    }

    // MARK: - Zone 2: Unified Search + Single-Row Filter

    private var unifiedSearchAndFilterSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.secondary)
                    .accessibilityHidden(true)

                TextField("Search MCPs, skills, plugins…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(Color.primary)
                    .focused($isSearchFocused)
                    .accessibilityLabel("Search resources")

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        isSearchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear search query")
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .padding(.vertical, DesignTokens.Spacing.xxs)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.75))
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                    .strokeBorder(
                        isSearchFocused ? Color.accentColor.opacity(0.6) : Color(nsColor: .separatorColor),
                        lineWidth: isSearchFocused ? DesignTokens.borderStandard : DesignTokens.borderHairline
                    )
            )

            singleRowFilterPills
        }
    }

    private var availableFilterTabs: [MenuBarResourceTab] {
        if state.plugins.isEmpty {
            return [.all, .mcp, .skills]
        }
        return [.all, .mcp, .skills, .plugins]
    }

    private var singleRowFilterPills: some View {
        HStack(spacing: DesignTokens.Spacing.xxs) {
            ForEach(availableFilterTabs, id: \.self) { tab in
                let isSelected = selectedTab == tab
                Button {
                    withAnimation(DesignTokens.snappySpring) {
                        selectedTab = tab
                    }
                } label: {
                    Text(tab.rawValue)
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(isSelected ? Color.white : Color.secondary)
                        .padding(.horizontal, DesignTokens.Spacing.xs)
                        .padding(.vertical, DesignTokens.Spacing.xxs)
                        .background(
                            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                                .fill(isSelected ? Color.accentColor : Color(nsColor: .controlBackgroundColor).opacity(0.7))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                                .strokeBorder(
                                    isSelected ? Color.clear : Color(nsColor: .separatorColor).opacity(0.6),
                                    lineWidth: DesignTokens.borderHairline
                                )
                        )
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help(filterTabTooltip(for: tab))
                .accessibilityLabel("Filter \(tab.rawValue)")
            }

            Spacer(minLength: DesignTokens.Spacing.xxs)

            Button {
                withAnimation(DesignTokens.snappySpring) {
                    showActiveOnly.toggle()
                }
            } label: {
                HStack(spacing: DesignTokens.Spacing.xxs) {
                    Circle()
                        .fill(showActiveOnly ? Color.white : Color(nsColor: .systemGreen))
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)

                    Text("Active")
                        .font(DesignTokens.Typography.metaMedium)
                }
                .foregroundStyle(showActiveOnly ? Color.white : Color.secondary)
                .padding(.horizontal, DesignTokens.Spacing.xs)
                .padding(.vertical, DesignTokens.Spacing.xxs)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                        .fill(showActiveOnly ? Color.accentColor : Color(nsColor: .controlBackgroundColor).opacity(0.7))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                        .strokeBorder(
                            showActiveOnly ? Color.clear : Color(nsColor: .separatorColor).opacity(0.6),
                            lineWidth: DesignTokens.borderHairline
                        )
                )
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(showActiveOnly
                ? "Showing only enabled resources in this scope (click to show all)"
                : "Show only enabled resources in this scope")
            .accessibilityLabel("Active only filter")
        }
    }

    private func filterTabTooltip(for tab: MenuBarResourceTab) -> String {
        switch tab {
        case .all:
            return "Show all MCP servers, skills, and plugins"
        case .mcp:
            return "Show MCP servers (\(activeServerCount)/\(state.servers.count) active)"
        case .skills:
            let total = state.skills.count + currentProjectLocalOnlySkills.count
            return "Show skills (\(activeSkillCount)/\(total) active)"
        case .plugins:
            return "Show plugins (\(activePluginCount)/\(state.plugins.count) active)"
        }
    }

    // MARK: - Zone 3: High-Density Scannable Resource List

    @ViewBuilder
    private func resourceListSection(showsDormantStrip: Bool, showsRecommendations: Bool) -> some View {
        let tab = selectedTab
        let visibleServers: [MCPServerDefinition] = (tab == .all || tab == .mcp) ? filteredServers : []
        let visibleLocalSkills: [SkillDefinition] = (tab == .all || tab == .skills) ? filteredLocalSkills : []
        let visibleVaultSkills: [SkillDefinition] = (tab == .all || tab == .skills) ? filteredVaultSkills : []
        let visiblePlugins: [PluginDefinition] = (tab == .all || tab == .plugins) ? filteredPlugins : []

        let skillCount = visibleLocalSkills.count + visibleVaultSkills.count
        let totalCount = visibleServers.count + skillCount + visiblePlugins.count
        let sectionCount = (tab == .all)
            ? ((visibleServers.isEmpty ? 0 : 1) + (skillCount == 0 ? 0 : 1) + (visiblePlugins.isEmpty ? 0 : 1))
            : 0
        let showSectionHeaders = tab == .all && sectionCount > 1

        let scrollHeight = computedListHeight(
            itemCount: totalCount,
            sectionHeaderCount: showSectionHeaders ? sectionCount : 0,
            showsDormantStrip: showsDormantStrip,
            showsRecommendations: showsRecommendations
        )

        if totalCount == 0 {
            emptyListState
                .frame(maxWidth: .infinity)
                .frame(height: 112)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !visibleServers.isEmpty {
                        if showSectionHeaders {
                            listSectionHeader(title: "MCP Servers", countText: "\(activeServerCount)/\(state.servers.count)")
                        }
                        ForEach(visibleServers) { server in
                            let key = "mcp:\(server.id)"
                            MenuBarServerRow(
                                state: state,
                                server: server,
                                projectId: state.selectedProjectId,
                                isExpanded: expandedResourceKey == key,
                                onToggleExpand: { toggleResourceExpansion(key: key) }
                            )
                        }
                    }

                    if skillCount > 0 {
                        if showSectionHeaders {
                            let totalSkills = state.skills.count + currentProjectLocalOnlySkills.count
                            listSectionHeader(title: "Skills", countText: "\(activeSkillCount)/\(totalSkills)")
                                .padding(.top, visibleServers.isEmpty ? 0 : DesignTokens.Spacing.xxs)
                        }
                        ForEach(visibleLocalSkills) { localSkill in
                            let key = "local:\(localSkill.id)"
                            MenuBarSkillRow(
                                state: state,
                                skill: localSkill,
                                projectId: state.selectedProjectId,
                                isLocalProjectSkill: true,
                                isExpanded: expandedResourceKey == key,
                                onToggleExpand: { toggleResourceExpansion(key: key) }
                            )
                        }
                        ForEach(visibleVaultSkills) { skill in
                            let key = "skill:\(skill.id)"
                            MenuBarSkillRow(
                                state: state,
                                skill: skill,
                                projectId: state.selectedProjectId,
                                isLocalProjectSkill: false,
                                isExpanded: expandedResourceKey == key,
                                onToggleExpand: { toggleResourceExpansion(key: key) }
                            )
                        }
                    }

                    if !visiblePlugins.isEmpty {
                        if showSectionHeaders {
                            listSectionHeader(title: "Plugins", countText: "\(activePluginCount)/\(state.plugins.count)")
                                .padding(.top, (visibleServers.isEmpty && skillCount == 0) ? 0 : DesignTokens.Spacing.xxs)
                        }
                        ForEach(visiblePlugins) { plugin in
                            let key = "plugin:\(plugin.id)"
                            MenuBarPluginRow(
                                state: state,
                                plugin: plugin,
                                projectId: state.selectedProjectId,
                                isExpanded: expandedResourceKey == key,
                                onToggleExpand: { toggleResourceExpansion(key: key) }
                            )
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: scrollHeight)
        }
    }

    private func listSectionHeader(title: String, countText: String) -> some View {
        HStack {
            Text(title.uppercased())
                .font(DesignTokens.Typography.sectionHeader)
                .foregroundStyle(Color.secondary)
            Spacer(minLength: 0)
            Text(countText)
                .font(DesignTokens.Typography.metaMonospaced)
                .monospacedDigit()
                .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, 2)
    }

    private var emptyListState: some View {
        VStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: searchText.isEmpty ? "tray" : "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                .accessibilityHidden(true)

            Text(emptyStateMessage)
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)
                .multilineTextAlignment(.center)

            if !searchText.isEmpty || showActiveOnly {
                Button("Reset Filters") {
                    searchText = ""
                    showActiveOnly = false
                    selectedTab = .all
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .font(DesignTokens.Typography.metaMedium)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    private var emptyStateMessage: String {
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "No resources matching \"\(searchText.trimmingCharacters(in: .whitespacesAndNewlines))\""
        }
        if showActiveOnly {
            return "No active resources in this scope"
        }
        switch selectedTab {
        case .all: return "No MCP servers, skills, or plugins in Master Vault"
        case .mcp: return "No MCP servers registered"
        case .skills: return "No skills registered in Vault"
        case .plugins: return "No plugins registered in Vault"
        }
    }

    private func computedListHeight(
        itemCount: Int,
        sectionHeaderCount: Int,
        showsDormantStrip: Bool,
        showsRecommendations: Bool
    ) -> CGFloat {
        // Base chrome outside ScrollView: padding (24) + workspace bar (28) + search & filter (64) + footer (30) + dividers & spacing (40) = ~186pt
        var chromeHeight: CGFloat = 186
        chromeHeight += MenuBarPulseStrip.estimatedHeight(for: state)
        if showsDormantStrip { chromeHeight += 38 }
        if showsRecommendations { chromeHeight += isRecommendationsExpanded ? 168 : 38 }
        if state.popoverFeedback != nil { chromeHeight += 48 }

        let targetMaxPopoverHeight = DesignTokens.Dimensions.popoverMaxHeight
        let availableBudget = max(172, targetMaxPopoverHeight - chromeHeight)
        let rowBlockHeight = DesignTokens.Dimensions.rowHeight + 2
        let estimatedContent = CGFloat(max(itemCount, 1)) * rowBlockHeight
            + CGFloat(sectionHeaderCount) * 22
            + (expandedResourceKey != nil ? 124 : 0)

        let minHeightForPopulated: CGFloat = itemCount >= 5 ? max(220, 438 - chromeHeight) : 96
        return min(max(estimatedContent, minHeightForPopulated), availableBudget)
    }

    private func toggleResourceExpansion(key: String) {
        withAnimation(DesignTokens.snappySpring) {
            expandedResourceKey = (expandedResourceKey == key) ? nil : key
        }
    }

    // MARK: - Inline ADR-0001 Undo / Sync Feedback Banner

    private func autoSyncFeedbackBanner(_ feedback: PopoverFeedback) -> some View {
        let accentColor = feedback.requiresChatReload
            ? Color(nsColor: .systemOrange)
            : Color(nsColor: .systemGreen)
        let bgColor = feedback.requiresChatReload
            ? DesignTokens.Colors.statusWarningBg
            : DesignTokens.Colors.statusSuccessBg
        let iconName = feedback.requiresChatReload
            ? "arrow.triangle.2.circlepath.circle.fill"
            : "checkmark.circle.fill"

        return HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: iconName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accentColor)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(feedback.message)
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Text(feedback.detail)
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: DesignTokens.Spacing.xxs)

            if feedback.undoAction != nil {
                Button("Undo") {
                    state.performPopoverUndo()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .font(DesignTokens.Typography.metaMedium)
                .help("Re-enable in Global Core")
                .accessibilityLabel("Undo global disable")
            }

            Button {
                state.dismissPopoverFeedback()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("Dismiss sync status notice")
            .accessibilityLabel("Dismiss sync notice")
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, DesignTokens.Spacing.xxs)
        .background(bgColor)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                .strokeBorder(accentColor.opacity(0.28), lineWidth: DesignTokens.borderHairline)
        )
    }

    // MARK: - Zone 4: Single-Line Compact Footer

    private var compactFooterBar: some View {
        HStack(spacing: DesignTokens.Spacing.xxs) {
            Button {
                WindowRouter.triggerOpen()
            } label: {
                HStack(spacing: DesignTokens.Spacing.xxs) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("Control Center")
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(Color.primary)
                    Text("⌘0")
                        .font(DesignTokens.Typography.metaMonospaced)
                        .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                }
                .padding(.horizontal, DesignTokens.Spacing.xs)
                .padding(.vertical, DesignTokens.Spacing.xxs)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                        .fill(isHoveredControlCenter ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                )
            }
            .buttonStyle(.plain)
            .fixedSize()
            .keyboardShortcut("0", modifiers: [.command])
            .onHover { isHoveredControlCenter = $0 }
            .help("Open Control Center window (⌘0)")
            .accessibilityLabel("Open Control Center")

            let hotkeyLabel = GlobalHotkeyManager.shared.shortcut.displayString
            Button {
                WindowRouter.shared.toggleQuickSwitcher()
            } label: {
                HStack(spacing: DesignTokens.Spacing.xxs) {
                    Text("Quick")
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(Color.primary)
                    Text(hotkeyLabel)
                        .font(DesignTokens.Typography.metaMonospaced)
                        .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                }
                .padding(.horizontal, DesignTokens.Spacing.xs)
                .padding(.vertical, DesignTokens.Spacing.xxs)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                        .fill(isHoveredQuick ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                )
            }
            .buttonStyle(.plain)
            .fixedSize()
            .onHover { isHoveredQuick = $0 }
            .help("Toggle Quick-Switcher HUD (\(hotkeyLabel))")
            .accessibilityLabel("Open Quick-Switcher")

            Spacer(minLength: DesignTokens.Spacing.xxs)

            Button {
                WindowRouter.shared.requestOmniImport()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                            .fill(isHoveredImport ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isHoveredImport = $0 }
            .help("Omni-Import MCP server or skill")
            .accessibilityLabel("Omni-Import")

            Button {
                if let project = state.selectedProject {
                    state.syncProject(project)
                } else {
                    state.syncAll()
                }
            } label: {
                Group {
                    if state.isSyncing {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.secondary)
                    }
                }
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                        .fill(isHoveredSync ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                )
            }
            .buttonStyle(.plain)
            .disabled(state.isSyncing)
            .onHover { isHoveredSync = $0 }
            .help(state.selectedProject.map { "Sync \($0.name) now" } ?? "Sync all workspaces now")
            .accessibilityLabel("Sync now")

            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                            .fill(isHoveredSettings ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                    )
            }
            .simultaneousGesture(TapGesture().onEnded {
                WindowRouter.dismissPopover()
            })
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: [.command])
            .onHover { isHoveredSettings = $0 }
            .help("Open Settings (⌘,)")
            .accessibilityLabel("Settings")
        }
        .frame(minHeight: 26)
    }

    // MARK: - Pure Filtering & Sorting (Zero I/O)

    private var trimmedSearchQuery: String {
        guard !searchText.isEmpty else { return "" }
        return searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func matchesQuery(_ query: String, _ fields: String...) -> Bool {
        guard !query.isEmpty else { return true }
        return fields.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    private var filteredServers: [MCPServerDefinition] {
        let sorted = sortedServers
        let query = trimmedSearchQuery
        if !showActiveOnly && query.isEmpty {
            return sorted
        }
        let projEnabled = state.selectedProject?.enabledMCPServerIds ?? []
        let globalEnabled = state.globalServerIds
        return sorted.filter { server in
            if showActiveOnly && !(projEnabled.contains(server.id) || globalEnabled.contains(server.id)) {
                return false
            }
            return matchesQuery(query, server.name, server.id, server.summary, server.category)
        }
    }

    private var filteredLocalSkills: [SkillDefinition] {
        let locals = currentProjectLocalOnlySkills
        let query = trimmedSearchQuery
        guard !query.isEmpty else { return locals }
        return locals.filter { skill in
            matchesQuery(query, skill.name, skill.id, skill.description, skill.category)
        }
    }

    private var filteredVaultSkills: [SkillDefinition] {
        let sorted = sortedSkills
        let query = trimmedSearchQuery
        if !showActiveOnly && query.isEmpty {
            return sorted
        }
        let projEnabled = state.selectedProject?.enabledSkillIds ?? []
        let globalEnabled = state.globalSkillIds
        return sorted.filter { skill in
            if showActiveOnly && !(projEnabled.contains(skill.id) || globalEnabled.contains(skill.id)) {
                return false
            }
            return matchesQuery(query, skill.name, skill.id, skill.description, skill.category)
        }
    }

    private var filteredPlugins: [PluginDefinition] {
        let sorted = sortedPlugins
        let query = trimmedSearchQuery
        if !showActiveOnly && query.isEmpty {
            return sorted
        }
        let projEnabled = state.selectedProject?.enabledPluginIds ?? []
        let globalEnabled = state.globalPluginIds
        return sorted.filter { plugin in
            if showActiveOnly && !(projEnabled.contains(plugin.id) || globalEnabled.contains(plugin.id)) {
                return false
            }
            return matchesQuery(query, plugin.name, plugin.id, plugin.description)
        }
    }

    private var sortedServers: [MCPServerDefinition] {
        let projEnabled = state.selectedProject?.enabledMCPServerIds ?? []
        let globalEnabled = state.globalServerIds
        return state.servers.sorted { lhs, rhs in
            let lActive = projEnabled.contains(lhs.id) || globalEnabled.contains(lhs.id)
            let rActive = projEnabled.contains(rhs.id) || globalEnabled.contains(rhs.id)
            if lActive != rActive { return lActive && !rActive }
            let lProj = projEnabled.contains(lhs.id)
            let rProj = projEnabled.contains(rhs.id)
            if lProj != rProj { return lProj && !rProj }
            return lhs.id < rhs.id
        }
    }

    private var currentProjectLocalOnlySkills: [SkillDefinition] {
        guard let project = state.selectedProject else { return [] }
        let locals = state.projectLocalSkills[project.id] ?? []
        let vaultSkillIds = Set(state.skills.map(\.id))
        return locals.filter { !vaultSkillIds.contains($0.id) }
    }

    private var sortedSkills: [SkillDefinition] {
        let projEnabled = state.selectedProject?.enabledSkillIds ?? []
        let globalEnabled = state.globalSkillIds
        return state.skills.sorted { lhs, rhs in
            let lActive = projEnabled.contains(lhs.id) || globalEnabled.contains(lhs.id)
            let rActive = projEnabled.contains(rhs.id) || globalEnabled.contains(rhs.id)
            if lActive != rActive { return lActive && !rActive }
            let lProj = projEnabled.contains(lhs.id)
            let rProj = projEnabled.contains(rhs.id)
            if lProj != rProj { return lProj && !rProj }
            return lhs.id < rhs.id
        }
    }

    private var sortedPlugins: [PluginDefinition] {
        let projEnabled = state.selectedProject?.enabledPluginIds ?? []
        let globalEnabled = state.globalPluginIds
        return state.plugins.sorted { lhs, rhs in
            let lActive = projEnabled.contains(lhs.id) || globalEnabled.contains(lhs.id)
            let rActive = projEnabled.contains(rhs.id) || globalEnabled.contains(rhs.id)
            if lActive != rActive { return lActive && !rActive }
            let lProj = projEnabled.contains(lhs.id)
            let rProj = projEnabled.contains(rhs.id)
            if lProj != rProj { return lProj && !rProj }
            return lhs.id < rhs.id
        }
    }

    private var activeServerCount: Int {
        if let project = state.selectedProject {
            return state.servers.filter {
                state.globalServerIds.contains($0.id) || project.enabledMCPServerIds.contains($0.id)
            }.count
        }
        return state.globalServerIds.count
    }

    private var activeSkillCount: Int {
        if let project = state.selectedProject {
            let localOnlyCount = currentProjectLocalOnlySkills.count
            let activeVaultCount = state.skills.filter {
                state.globalSkillIds.contains($0.id) || project.enabledSkillIds.contains($0.id)
            }.count
            return activeVaultCount + localOnlyCount
        }
        return state.globalSkillIds.count
    }

    private var activePluginCount: Int {
        if let project = state.selectedProject {
            return state.plugins.filter {
                state.globalPluginIds.contains($0.id) || project.enabledPluginIds.contains($0.id)
            }.count
        }
        return state.globalPluginIds.count
    }
}
