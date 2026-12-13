import SwiftUI
import AppKit

/// Clean 3-pillar native macOS Control Center sidebar:
/// 1. WORKSPACES (auto-detected/active repo pinned at top + registered repos)
/// 2. LIBRARY (MCP Servers ⌘1, Skills ⌘2, Plugins ⌘3)
/// 3. HEALTH (Health & Activity ⌘4 with conditional amber badge)
public struct ControlCenterSidebar: View {
    @Bindable var state: AppState
    @Binding var selection: NavigationSection?
    @Environment(\.controlActiveState) private var controlActiveState

    @State private var workspaceSearchText: String = ""

    public init(state: AppState, selection: Binding<NavigationSection?>) {
        self.state = state
        self._selection = selection
    }

    private var pinnedProject: ProjectProfile? {
        guard let activeId = state.selectedProjectId else { return nil }
        return state.projects.first { $0.id == activeId }
    }

    private var filteredWorkspaces: [ProjectProfile] {
        let query = workspaceSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = state.projects
        guard !query.isEmpty else { return all }
        return all.filter { project in
            project.name.localizedCaseInsensitiveContains(query)
                || project.id.localizedCaseInsensitiveContains(query)
        }
    }

    private var orderedWorkspaces: (pinned: ProjectProfile?, others: [ProjectProfile]) {
        let matching = filteredWorkspaces
        if let active = pinnedProject, matching.contains(where: { $0.id == active.id }) {
            let others = matching.filter { $0.id != active.id }
            return (active, others)
        }
        return (nil, matching)
    }

    private var healthAttentionCount: Int {
        state.guardrailIssues.count + state.waitingApprovalPulses.count
    }

    public var body: some View {
        VStack(spacing: 0) {
            sidebarBrandHeader

            List(selection: $selection) {
                workspacesSection
                librarySection
                healthSection
            }
            .listStyle(.sidebar)
        }
        .background(DesignTokens.panel)
        .navigationSplitViewColumnWidth(
            min: DesignTokens.Dimensions.sidebarMinWidth,
            ideal: DesignTokens.Dimensions.sidebarIdealWidth,
            max: DesignTokens.Dimensions.sidebarMaxWidth
        )
    }

    // MARK: - Brand Header

    private var sidebarBrandHeader: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            AppLogoView(size: 22, cornerRadius: 5)
            Text("agymg")
                .font(DesignTokens.Typography.sectionTitle)
                .foregroundStyle(Color.primary)
            Spacer()
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
        .overlay(Divider().background(DesignTokens.hairline), alignment: .bottom)
    }

    // MARK: - Section 1: WORKSPACES

    private var workspacesSection: some View {
        let ordered = orderedWorkspaces
        return Section {
            if state.projects.count > 8 {
                workspaceSearchField
            }

            if state.projects.isEmpty {
                Text(state.isProjectsFolderAuthorized ? "No repositories found" : "Connect a projects folder")
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .padding(.vertical, DesignTokens.Spacing.xxs)
            } else if ordered.pinned == nil && ordered.others.isEmpty {
                Text("No matching workspaces")
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .padding(.vertical, DesignTokens.Spacing.xxs)
            } else {
                if let pinned = ordered.pinned {
                    workspaceRow(project: pinned, isPinnedActive: true)
                }
                ForEach(ordered.others) { project in
                    workspaceRow(project: project, isPinnedActive: false)
                }
            }

            HStack(spacing: DesignTokens.Spacing.xs) {
                Button {
                    state.openProjectDialog()
                } label: {
                    HStack(spacing: DesignTokens.Spacing.xxs) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Add Workspace…")
                            .font(DesignTokens.Typography.metaMedium)
                    }
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .help("Register an existing repository folder (⌘O)")
                .accessibilityLabel("Add Workspace")

                Spacer()

                Button {
                    Task { await state.refreshProjects() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.secondary)
                }
                .buttonStyle(.plain)
                .help("Rescan projects folder from disk")
                .accessibilityLabel("Refresh Workspaces")
            }
            .padding(.top, DesignTokens.Spacing.xxs)
        } header: {
            HStack(spacing: DesignTokens.Spacing.xxs) {
                Text("WORKSPACES")
                    .font(DesignTokens.Typography.sectionHeader)
                Spacer()
                if !state.projects.isEmpty {
                    Text("\(state.projects.count)")
                        .font(DesignTokens.Typography.metaMonospaced)
                        .monospacedDigit()
                        .foregroundStyle(Color.secondary)
                }
            }
        }
    }

    private var workspaceSearchField: some View {
        HStack(spacing: DesignTokens.Spacing.xxs) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondary)
                .accessibilityHidden(true)

            TextField("Filter workspaces…", text: $workspaceSearchText)
                .textFieldStyle(.plain)
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.primary)
                .accessibilityLabel("Filter workspaces")

            if !workspaceSearchText.isEmpty {
                Button {
                    workspaceSearchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear workspace filter")
                .accessibilityLabel("Clear workspace filter")
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, DesignTokens.Spacing.xxs)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.7))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: DesignTokens.borderHairline)
        )
    }

    private func workspaceRow(project: ProjectProfile, isPinnedActive: Bool) -> some View {
        let isSelected = selection == .project(project.id)
        let dot = workspaceDotInfo(for: project, isPinnedActive: isPinnedActive)
        let compactCount = workspaceCompactCount(for: project)

        return HStack(spacing: DesignTokens.Spacing.xs) {
            Circle()
                .fill(dot.color)
                .frame(width: DesignTokens.Dimensions.statusDotSize, height: DesignTokens.Dimensions.statusDotSize)
                .overlay {
                    if dot.isPulsing {
                        Circle()
                            .stroke(dot.color.opacity(0.45), lineWidth: 2)
                            .scaleEffect(1.5)
                    }
                }
                .help(dot.help)
                .accessibilityHidden(true)

            Text(project.name)
                .font(isPinnedActive ? DesignTokens.Typography.rowTitle : DesignTokens.Typography.body)
                .fontWeight(isPinnedActive ? .semibold : .regular)
                .foregroundStyle(itemTextColor(isSelected: isSelected))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: DesignTokens.Spacing.xxs)

            if project.isMissingOnDisk {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected && controlActiveState != .inactive ? Color.white : DesignTokens.Colors.statusWarning)
                    .help("Folder not found on disk at \(project.path)")
                    .accessibilityLabel("Missing on disk")
            } else if let compactCount {
                Text(compactCount)
                    .font(DesignTokens.Typography.metaMonospaced)
                    .monospacedDigit()
                    .foregroundStyle(badgeForegroundColor(isSelected: isSelected))
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .tag(NavigationSection.project(project.id))
        .accessibilityLabel("\(project.name)\(project.isMissingOnDisk ? ", missing on disk" : "")\(compactCount.map { ", \($0)" } ?? "")")
        .contextMenu {
            Button {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: project.path)
            } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }
            .disabled(project.isMissingOnDisk)

            Button {
                state.openTerminal(for: project.path)
            } label: {
                Label("Open in Terminal", systemImage: "terminal")
            }
            .disabled(project.isMissingOnDisk)

            Button {
                state.syncProject(project)
            } label: {
                Label("Sync Workspace", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(project.isMissingOnDisk)

            Divider()

            Button(role: .destructive) {
                Task { await state.removeProject(id: project.id) }
            } label: {
                Label("Remove from Manager", systemImage: "trash")
            }
        }
    }

    // MARK: - Section 2: LIBRARY

    private var librarySection: some View {
        Section {
            navItem(
                title: "MCP Servers",
                icon: "server.rack",
                countText: libraryCountLabel(global: state.globalServerIds.count, total: state.servers.count),
                section: .libraryMCPs,
                helpText: "Manage MCP servers globally and per workspace (⌘1)"
            )
            navItem(
                title: "Skills",
                icon: "sparkles",
                countText: libraryCountLabel(global: state.globalSkillIds.count, total: state.skills.count),
                section: .librarySkills,
                helpText: "Manage SKILL.md library globally and per workspace (⌘2)"
            )
            navItem(
                title: "Plugins",
                icon: "puzzlepiece.extension",
                countText: libraryCountLabel(global: state.globalPluginIds.count, total: state.plugins.count),
                section: .libraryPlugins,
                helpText: "Manage plugin bundles globally and per workspace (⌘3)"
            )
        } header: {
            Text("LIBRARY")
                .font(DesignTokens.Typography.sectionHeader)
        }
    }

    // MARK: - Section 3: HEALTH

    private var healthSection: some View {
        let isSelected = selection == .health || selection == .syncLogs
        let attention = healthAttentionCount
        return Section {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "heart.text.square")
                    .font(.system(size: 13))
                    .foregroundStyle(itemIconColor(isSelected: isSelected))
                    .frame(width: DesignTokens.Dimensions.iconFrameWidth)

                Text("Health & Activity")
                    .font(DesignTokens.Typography.rowTitle)
                    .foregroundStyle(itemTextColor(isSelected: isSelected))
                    .lineLimit(1)

                Spacer(minLength: DesignTokens.Spacing.xxs)

                if attention > 0 {
                    Text("\(attention)")
                        .font(DesignTokens.Typography.metaMonospaced)
                        .monospacedDigit()
                        .foregroundStyle(isSelected && controlActiveState != .inactive ? Color.white : DesignTokens.Colors.statusWarning)
                        .padding(.horizontal, DesignTokens.Spacing.xs)
                        .padding(.vertical, 1)
                        .background(
                            isSelected && controlActiveState != .inactive
                                ? Color.white.opacity(0.24)
                                : DesignTokens.Colors.statusWarningBg
                        )
                        .clipShape(Capsule())
                        .accessibilityLabel("\(attention) items needing attention")
                }
            }
            .contentShape(Rectangle())
            .tag(NavigationSection.health)
            .help("Live Agent Pulse, Context Diet, Guardrails & Sync Activity (⌘4)")
        } header: {
            Text("HEALTH")
                .font(DesignTokens.Typography.sectionHeader)
        }
    }

    // MARK: - Helpers

    private func navItem(
        title: String,
        icon: String,
        countText: String,
        section: NavigationSection,
        helpText: String
    ) -> some View {
        let isSelected = selection == section
        return HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(itemIconColor(isSelected: isSelected))
                .frame(width: DesignTokens.Dimensions.iconFrameWidth)

            Text(title)
                .font(DesignTokens.Typography.rowTitle)
                .foregroundStyle(itemTextColor(isSelected: isSelected))
                .lineLimit(1)

            Spacer(minLength: DesignTokens.Spacing.xxs)

            Text(countText)
                .font(DesignTokens.Typography.metaMonospaced)
                .monospacedDigit()
                .foregroundStyle(badgeForegroundColor(isSelected: isSelected))
        }
        .contentShape(Rectangle())
        .tag(section)
        .help(helpText)
    }

    private func libraryCountLabel(global: Int, total: Int) -> String {
        guard total > 0 else { return "0" }
        if global > 0 {
            return "\(global)/\(total)"
        }
        return "\(total)"
    }

    private func workspaceCompactCount(for project: ProjectProfile) -> String? {
        let activeMCPs = state.globalServerIds.union(project.enabledMCPServerIds).count
        if activeMCPs > 0 {
            return "\(activeMCPs) MCP"
        }
        let localSkillsCount = state.localSkills(for: project).count
        let activeSkills = state.globalSkillIds.union(project.enabledSkillIds).count + localSkillsCount
        if activeSkills > 0 {
            return "\(activeSkills) Sk"
        }
        let activePlugins = state.globalPluginIds.union(project.enabledPluginIds).count
        if activePlugins > 0 {
            return "\(activePlugins) Pl"
        }
        return nil
    }

    private func workspaceDotInfo(
        for project: ProjectProfile,
        isPinnedActive: Bool
    ) -> (color: Color, isPulsing: Bool, help: String) {
        if project.isMissingOnDisk {
            return (DesignTokens.Colors.statusWarning, false, "Workspace folder is missing on disk")
        }

        let matchingPulses = state.activePulses.filter { pulse in
            pulse.projectPath == project.path || pulse.projectName == project.name
        }
        if matchingPulses.contains(where: { $0.status == .waitingForApproval }) {
            return (DesignTokens.Colors.statusWarning, true, "Agent session waiting for approval in \(project.name)")
        }
        if matchingPulses.contains(where: { $0.status == .running }) {
            return (DesignTokens.Colors.statusSuccess, true, "Active agent session running in \(project.name)")
        }

        if let audit = state.projectSafetyAudits[project.id] {
            if audit.overallStatus == .failed {
                return (DesignTokens.Colors.statusError, false, "Workspace safety audit failed")
            }
            if audit.overallStatus == .warning && !project.enabledMCPServerIds.isEmpty {
                return (DesignTokens.Colors.statusWarning, false, "Workspace requires sync or gitignore protection")
            }
        }

        if isPinnedActive {
            return (DesignTokens.Colors.statusSuccess, false, "Active workspace")
        }

        let hasLocalSkills = !(state.projectLocalSkills[project.id]?.isEmpty ?? true)
        let hasScoped = !project.enabledMCPServerIds.isEmpty
            || !project.enabledSkillIds.isEmpty
            || !project.enabledPluginIds.isEmpty
            || hasLocalSkills
        if hasScoped {
            return (Color.accentColor, false, "Workspace has project-scoped resources")
        }
        return (DesignTokens.Colors.statusInactive, false, "Inherits Global Core")
    }

    private func itemTextColor(isSelected: Bool) -> Color {
        guard isSelected else { return Color.primary }
        return controlActiveState == .inactive ? Color.primary : Color.white
    }

    private func itemIconColor(isSelected: Bool) -> Color {
        guard isSelected else { return Color.accentColor }
        return controlActiveState == .inactive ? Color.accentColor : Color.white
    }

    private func badgeForegroundColor(isSelected: Bool) -> Color {
        guard isSelected else { return Color.secondary }
        return controlActiveState == .inactive ? Color.secondary : Color.white.opacity(0.85)
    }
}
