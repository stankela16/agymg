import SwiftUI
import AppKit

public struct MenuBarSkillRow: View {
    @Bindable var state: AppState
    let skill: SkillDefinition
    let projectId: String?
    let isLocalProjectSkill: Bool
    let isExpanded: Bool
    let onToggleExpand: (() -> Void)?
    @State private var isHovered: Bool = false

    public init(
        state: AppState,
        skill: SkillDefinition,
        projectId: String? = nil,
        isLocalProjectSkill: Bool = false,
        isExpanded: Bool = false,
        onToggleExpand: (() -> Void)? = nil
    ) {
        self.state = state
        self.skill = skill
        self.projectId = projectId
        self.isLocalProjectSkill = isLocalProjectSkill
        self.isExpanded = isExpanded
        self.onToggleExpand = onToggleExpand
    }

    private var project: ProjectProfile? {
        guard let projectId else { return nil }
        return state.projects.first(where: { $0.id == projectId })
    }

    private var isGlobal: Bool {
        state.globalSkillIds.contains(skill.id)
    }

    private var isProjectEnabled: Bool {
        if isLocalProjectSkill { return true }
        return project?.enabledSkillIds.contains(skill.id) ?? false
    }

    private var isEnabled: Bool {
        if projectId != nil {
            return isGlobal || isProjectEnabled
        } else {
            return isGlobal
        }
    }

    private var isInheritedGlobal: Bool {
        projectId != nil && isGlobal && !isLocalProjectSkill
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                rowHeaderButton
                trailingMetadataAndToggle
            }
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .frame(minHeight: DesignTokens.Dimensions.rowHeight)

            if isExpanded {
                Divider()
                    .background(Color(nsColor: .separatorColor).opacity(0.6))
                    .padding(.horizontal, DesignTokens.Spacing.xs)

                expandedDetailView
            }
        }
        .highDensityRowSurface(isHovered: isHovered, isSelected: isExpanded)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            contextMenuContent
        }
        .task(id: isExpanded) {
            if isExpanded {
                state.loadSkillPreviewIfNeeded(for: skill)
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Single-Line Header

    @ViewBuilder
    private var rowHeaderButton: some View {
        if let onToggleExpand {
            Button(action: onToggleExpand) {
                headerRowLabel
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Collapse \(skill.name) details" : "Inspect \(skill.name) instructions and footprint")
            .accessibilityLabel("\(skill.name), \(isExpanded ? "collapse details" : "inspect details")")
        } else {
            headerRowLabel
        }
    }

    private var headerRowLabel: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Circle()
                .fill(isEnabled ? Color(nsColor: .systemGreen) : Color(nsColor: .tertiaryLabelColor).opacity(0.5))
                .frame(width: DesignTokens.Dimensions.statusDotSize, height: DesignTokens.Dimensions.statusDotSize)
                .accessibilityHidden(true)

            Text(skill.name)
                .font(DesignTokens.Typography.rowTitleCompact)
                .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            if onToggleExpand != nil && (isHovered || isExpanded) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .imageScale(.small)
                    .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                    .accessibilityHidden(true)
            }

            Spacer(minLength: DesignTokens.Spacing.xxs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var trailingMetadataAndToggle: some View {
        HStack(spacing: DesignTokens.Spacing.xxs) {
            scopeBadge

            if isEnabled, !isLocalProjectSkill, state.contextUsage.scannedSessionsCount > 0 {
                let stats = state.contextUsage.skillStats(for: skill.id)
                let calls = projectId.map { stats.calls(inProject: $0) } ?? stats.totalCalls30d
                Text("\(calls)x")
                    .font(DesignTokens.Typography.metaMonospaced)
                    .monospacedDigit()
                    .foregroundStyle(calls == 0 ? Color(nsColor: .systemOrange) : Color.secondary)
                    .padding(.horizontal, calls == 0 ? DesignTokens.Spacing.xxs : 2)
                    .padding(.vertical, 2)
                    .background(calls == 0 ? Color(nsColor: .systemOrange).opacity(0.12) : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                    .fixedSize()
                    .help(calls == 0
                        ? "Dormant: 0 invocations in the last 30 days (\(stats.totalCalls30d)x across all projects)"
                        : "\(calls) \(calls == 1 ? "invocation" : "invocations") in the last 30 days")
                    .accessibilityLabel(calls == 0 ? "Dormant, 0 invocations in 30 days" : "\(calls) invocations in 30 days")
            }

            toggleControl
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private var scopeBadge: some View {
        if isLocalProjectSkill {
            Text("LOCAL")
                .font(DesignTokens.Typography.metaMonospaced)
                .foregroundStyle(Color(nsColor: .systemGreen))
                .padding(.horizontal, DesignTokens.Spacing.xxs)
                .padding(.vertical, 2)
                .background(Color(nsColor: .systemGreen).opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                .fixedSize()
                .help("Committed repository skill inside .agents/skills or .claude/skills")
        } else if isInheritedGlobal {
            Text("GLOBAL")
                .font(DesignTokens.Typography.metaMonospaced)
                .foregroundStyle(Color(nsColor: .systemOrange))
                .padding(.horizontal, DesignTokens.Spacing.xxs)
                .padding(.vertical, 2)
                .background(Color(nsColor: .systemOrange).opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                .fixedSize()
                .help("Inherited from Global Core (active across all workspaces)")
        } else if projectId != nil && isProjectEnabled {
            Text("PROJ")
                .font(DesignTokens.Typography.metaMonospaced)
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, DesignTokens.Spacing.xxs)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                .fixedSize()
                .help("Enabled locally for this project")
        }
    }

    // MARK: - Inline Detail Tray

    private var expandedDetailView: some View {
        let footprint = state.contextUsage.skillFootprint(for: skill.id)

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Text(skill.category)
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, DesignTokens.Spacing.xxs)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))

                Spacer(minLength: 0)

                if footprint.antigravityStartupTokens > 0 {
                    Text("~\(ResourceFootprint.formatTokens(footprint.antigravityStartupTokens)) / ~\(ResourceFootprint.formatTokens(footprint.onDemandTokens)) tok")
                        .font(DesignTokens.Typography.metaMonospaced)
                        .foregroundStyle(Color.secondary)
                        .help("Startup frontmatter: ~\(footprint.antigravityStartupTokens) tok · Full SKILL.md on demand: ~\(footprint.onDemandTokens) tok")
                }
            }

            if !skill.description.isEmpty {
                Text(skill.description)
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let preview = state.skillPreviews[skill.id], !preview.isEmpty, preview != skill.description {
                Text(preview)
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, DesignTokens.Spacing.xs)
                    .padding(.vertical, DesignTokens.Spacing.xxs)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(nsColor: .controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
            } else if state.skillPreviews[skill.id] == nil {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Loading SKILL.md preview…")
                        .font(DesignTokens.Typography.meta)
                        .foregroundStyle(Color.secondary)
                }
            }

            HStack(spacing: DesignTokens.Spacing.xs) {
                if isInheritedGlobal, let pId = projectId {
                    Button {
                        state.demoteGlobalResourceToProjects(kind: .skill, id: skill.id, projectIds: [pId])
                    } label: {
                        Label("Project-only", systemImage: "arrow.down.right.circle")
                            .font(DesignTokens.Typography.metaMedium)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Remove \(skill.name) from Global Core and keep enabled only in \(project?.name ?? "this project")")
                    .accessibilityLabel("Move \(skill.name) to Project-only")
                }

                Button {
                    state.openSkillInControlCenter(skill)
                } label: {
                    Label("Edit", systemImage: "pencil")
                        .font(DesignTokens.Typography.metaMedium)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Edit SKILL.md in Control Center")
                .accessibilityLabel("Edit \(skill.name)")

                Button {
                    NSWorkspace.shared.selectFile(skill.path, inFileViewerRootedAtPath: "")
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Reveal \(skill.name) folder in Finder")
                .accessibilityLabel("Reveal \(skill.name) in Finder")

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, DesignTokens.Spacing.xs)
    }

    // MARK: - Toggle Control (ADR-0001 Parity)

    @ViewBuilder
    private var toggleControl: some View {
        if isLocalProjectSkill {
            Toggle("", isOn: .constant(true))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .disabled(true)
                .help("\(skill.name) is a local skill committed inside this repository")
                .accessibilityLabel("\(skill.name) local repository skill")
        } else if isInheritedGlobal {
            Toggle("", isOn: Binding(
                get: { true },
                set: { newValue in
                    if !newValue {
                        state.disableGlobalSkillFromProject(id: skill.id)
                    }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help("Disable \(skill.name) in Global Core (applies to all workspaces)")
            .accessibilityLabel("Toggle \(skill.name) globally")
        } else if let pId = projectId {
            Toggle("", isOn: Binding(
                get: { isProjectEnabled },
                set: { _ in state.toggleProjectSkill(projectId: pId, skillId: skill.id) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help(isProjectEnabled
                ? "Disable \(skill.name) for this project"
                : "Enable \(skill.name) for \(project?.name ?? "this project")")
            .accessibilityLabel("Toggle \(skill.name) for project")
        } else {
            Toggle("", isOn: Binding(
                get: { isGlobal },
                set: { _ in state.toggleGlobalSkill(id: skill.id) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help(isGlobal
                ? "Disable \(skill.name) in Global Core"
                : "Enable \(skill.name) in Global Core")
            .accessibilityLabel("Toggle \(skill.name) in Global Core")
        }
    }

    @ViewBuilder
    private var contextMenuContent: some View {
        Button {
            state.openSkillInControlCenter(skill)
        } label: {
            Label("Edit SKILL.md", systemImage: "pencil")
        }

        Button {
            NSWorkspace.shared.selectFile(skill.path, inFileViewerRootedAtPath: "")
        } label: {
            Label("Reveal in Finder", systemImage: "folder")
        }

        if isInheritedGlobal, let pId = projectId {
            Divider()
            Button {
                state.demoteGlobalResourceToProjects(kind: .skill, id: skill.id, projectIds: [pId])
            } label: {
                Label("Move to Project-only", systemImage: "arrow.down.right.circle")
            }
        }
    }
}

// MARK: - MenuBarPluginRow

public struct MenuBarPluginRow: View {
    @Bindable var state: AppState
    let plugin: PluginDefinition
    let projectId: String?
    let isExpanded: Bool
    let onToggleExpand: (() -> Void)?
    @State private var isHovered: Bool = false

    public init(
        state: AppState,
        plugin: PluginDefinition,
        projectId: String? = nil,
        isExpanded: Bool = false,
        onToggleExpand: (() -> Void)? = nil
    ) {
        self.state = state
        self.plugin = plugin
        self.projectId = projectId
        self.isExpanded = isExpanded
        self.onToggleExpand = onToggleExpand
    }

    private var project: ProjectProfile? {
        guard let projectId else { return nil }
        return state.projects.first(where: { $0.id == projectId })
    }

    private var isGlobal: Bool {
        state.globalPluginIds.contains(plugin.id)
    }

    private var isProjectEnabled: Bool {
        project?.enabledPluginIds.contains(plugin.id) ?? false
    }

    private var isEnabled: Bool {
        if projectId != nil {
            return isGlobal || isProjectEnabled
        } else {
            return isGlobal
        }
    }

    private var isInheritedGlobal: Bool {
        projectId != nil && isGlobal
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                rowHeaderButton
                trailingMetadataAndToggle
            }
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .frame(minHeight: DesignTokens.Dimensions.rowHeight)

            if isExpanded {
                Divider()
                    .background(Color(nsColor: .separatorColor).opacity(0.6))
                    .padding(.horizontal, DesignTokens.Spacing.xs)

                expandedDetailView
            }
        }
        .highDensityRowSurface(isHovered: isHovered, isSelected: isExpanded)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            contextMenuContent
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Single-Line Header

    @ViewBuilder
    private var rowHeaderButton: some View {
        if let onToggleExpand {
            Button(action: onToggleExpand) {
                headerLabel
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Collapse \(plugin.name) details" : "Inspect \(plugin.name) package contents")
            .accessibilityLabel("\(plugin.name), \(isExpanded ? "collapse details" : "inspect details")")
        } else {
            headerLabel
        }
    }

    private var headerLabel: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Circle()
                .fill(isEnabled ? Color(nsColor: .systemGreen) : Color(nsColor: .tertiaryLabelColor).opacity(0.5))
                .frame(width: DesignTokens.Dimensions.statusDotSize, height: DesignTokens.Dimensions.statusDotSize)
                .accessibilityHidden(true)

            Text(plugin.name)
                .font(DesignTokens.Typography.rowTitleCompact)
                .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            if onToggleExpand != nil && (isHovered || isExpanded) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .imageScale(.small)
                    .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                    .accessibilityHidden(true)
            }

            Spacer(minLength: DesignTokens.Spacing.xxs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var trailingMetadataAndToggle: some View {
        HStack(spacing: DesignTokens.Spacing.xxs) {
            scopeBadge

            if isEnabled, state.contextUsage.scannedSessionsCount > 0 {
                let calls = resolvedPluginCalls30d
                Text("\(calls)x")
                    .font(DesignTokens.Typography.metaMonospaced)
                    .monospacedDigit()
                    .foregroundStyle(calls == 0 ? Color(nsColor: .systemOrange) : Color.secondary)
                    .padding(.horizontal, calls == 0 ? DesignTokens.Spacing.xxs : 2)
                    .padding(.vertical, 2)
                    .background(calls == 0 ? Color(nsColor: .systemOrange).opacity(0.12) : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                    .fixedSize()
                    .help(calls == 0
                        ? "Dormant: 0 calls in the last 30 days"
                        : "\(calls) \(calls == 1 ? "call" : "calls") in the last 30 days")
                    .accessibilityLabel(calls == 0 ? "Dormant, 0 calls in 30 days" : "\(calls) calls in 30 days")
            }

            toggleControl
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var resolvedPluginCalls30d: Int {
        let stats = state.contextUsage.pluginStats(for: plugin.id)
        var calls = projectId.map { stats.calls(inProject: $0) } ?? stats.totalCalls30d
        if calls == 0 {
            for mcpId in state.contextUsage.bundledMCPIds(forPlugin: plugin.id) {
                let sStats = state.contextUsage.mcpStats(for: mcpId)
                calls += projectId.map { sStats.calls(inProject: $0) } ?? sStats.totalCalls30d
            }
        }
        return calls
    }

    @ViewBuilder
    private var scopeBadge: some View {
        if isInheritedGlobal {
            Text("GLOBAL")
                .font(DesignTokens.Typography.metaMonospaced)
                .foregroundStyle(Color(nsColor: .systemOrange))
                .padding(.horizontal, DesignTokens.Spacing.xxs)
                .padding(.vertical, 2)
                .background(Color(nsColor: .systemOrange).opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                .fixedSize()
                .help("Inherited from Global Core")
        } else if projectId != nil && isProjectEnabled {
            Text("PROJ")
                .font(DesignTokens.Typography.metaMonospaced)
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, DesignTokens.Spacing.xxs)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                .fixedSize()
                .help("Enabled locally for this project")
        }
    }

    // MARK: - Inline Detail Tray

    private var expandedDetailView: some View {
        let footprint = state.contextUsage.pluginFootprint(for: plugin.id)

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                if plugin.hasMCP {
                    Text("MCP")
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, DesignTokens.Spacing.xxs)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                }
                if plugin.hasSkills {
                    Text("Skills")
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(Color(nsColor: .systemPurple))
                        .padding(.horizontal, DesignTokens.Spacing.xxs)
                        .padding(.vertical, 2)
                        .background(Color(nsColor: .systemPurple).opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                }
                Spacer(minLength: 0)
                if footprint.claudeStartupTokens > 0 {
                    let toolsPrefix = footprint.toolCount > 0 ? "\(footprint.toolCount)t · " : ""
                    Text("\(toolsPrefix)~\(ResourceFootprint.formatTokens(footprint.claudeStartupTokens)) tok")
                        .font(DesignTokens.Typography.metaMonospaced)
                        .foregroundStyle(Color.secondary)
                }
            }

            Text(plugin.description.isEmpty ? "Managed plugin bundle in Master Vault." : plugin.description)
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.primary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: DesignTokens.Spacing.xs) {
                if isInheritedGlobal, let pId = projectId {
                    Button {
                        state.demoteGlobalResourceToProjects(kind: .plugin, id: plugin.id, projectIds: [pId])
                    } label: {
                        Label("Project-only", systemImage: "arrow.down.right.circle")
                            .font(DesignTokens.Typography.metaMedium)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Remove \(plugin.name) from Global Core and keep enabled only in \(project?.name ?? "this project")")
                    .accessibilityLabel("Move \(plugin.name) to Project-only")
                }

                Button {
                    state.navigationSelection = .libraryPlugins
                    WindowRouter.triggerOpen()
                } label: {
                    Label("Edit", systemImage: "pencil")
                        .font(DesignTokens.Typography.metaMedium)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Open \(plugin.name) in Control Center")
                .accessibilityLabel("Edit \(plugin.name)")

                Button {
                    NSWorkspace.shared.selectFile(plugin.path, inFileViewerRootedAtPath: "")
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Reveal \(plugin.name) folder in Finder")
                .accessibilityLabel("Reveal \(plugin.name) in Finder")

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, DesignTokens.Spacing.xs)
    }

    // MARK: - Toggle Control (ADR-0001 Parity)

    @ViewBuilder
    private var toggleControl: some View {
        if isInheritedGlobal {
            Toggle("", isOn: Binding(
                get: { true },
                set: { newValue in
                    if !newValue {
                        state.disableGlobalPluginFromProject(id: plugin.id)
                    }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help("Disable \(plugin.name) in Global Core (applies to all workspaces)")
            .accessibilityLabel("Toggle \(plugin.name) globally")
        } else if let pId = projectId {
            Toggle("", isOn: Binding(
                get: { isProjectEnabled },
                set: { _ in state.toggleProjectPlugin(projectId: pId, pluginId: plugin.id) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help(isProjectEnabled
                ? "Disable \(plugin.name) for this project"
                : "Enable \(plugin.name) for \(project?.name ?? "this project")")
            .accessibilityLabel("Toggle \(plugin.name) for project")
        } else {
            Toggle("", isOn: Binding(
                get: { isGlobal },
                set: { _ in state.toggleGlobalPlugin(id: plugin.id) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help(isGlobal
                ? "Disable \(plugin.name) in Global Core"
                : "Enable \(plugin.name) in Global Core")
            .accessibilityLabel("Toggle \(plugin.name) in Global Core")
        }
    }

    @ViewBuilder
    private var contextMenuContent: some View {
        Button {
            state.navigationSelection = .libraryPlugins
            WindowRouter.triggerOpen()
        } label: {
            Label("Open in Control Center", systemImage: "macwindow")
        }

        Button {
            NSWorkspace.shared.selectFile(plugin.path, inFileViewerRootedAtPath: "")
        } label: {
            Label("Reveal in Finder", systemImage: "folder")
        }

        if isInheritedGlobal, let pId = projectId {
            Divider()
            Button {
                state.demoteGlobalResourceToProjects(kind: .plugin, id: plugin.id, projectIds: [pId])
            } label: {
                Label("Move to Project-only", systemImage: "arrow.down.right.circle")
            }
        }
    }
}
