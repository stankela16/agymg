import SwiftUI

/// Ultra-slim 1-line collapsible context audit strip for `ProjectDetailView`.
/// Collapsed format: `Heavy · ~14k tok · 42/100 tools · 3 dormant [Prune] [Details ▾]`
/// Keeps Project resource toggles immediately above the fold.
public struct ProjectContextAuditStrip: View {
    @Bindable var state: AppState
    public let project: ProjectProfile

    @State private var isExpanded: Bool = false

    public init(state: AppState, project: ProjectProfile) {
        self.state = state
        self.project = project
    }

    private struct DormantItem: Identifiable {
        let id: String
        let resourceId: String
        let name: String
        let kind: ManagedResourceKind
        let isGlobal: Bool
        let totalCalls: Int
        let usedProjectCount: Int
        let tokens: Int
    }

    private var summary: WorkspaceContextSummary {
        state.contextSummary(for: project)
    }

    private var healthColor: Color {
        switch summary.health {
        case .clean: return DesignTokens.Colors.statusSuccess
        case .heavy: return DesignTokens.Colors.statusWarning
        case .bloated: return DesignTokens.Colors.statusError
        }
    }

    private var healthBackground: Color {
        switch summary.health {
        case .clean: return DesignTokens.Colors.statusSuccessBg
        case .heavy: return DesignTokens.Colors.statusWarningBg
        case .bloated: return DesignTokens.Colors.statusErrorBg
        }
    }

    private var dormantItems: [DormantItem] {
        var items: [DormantItem] = []

        for mcpId in summary.dormantGlobalMCPIds + summary.dormantProjectMCPIds {
            let isGlobal = state.globalServerIds.contains(mcpId)
            let name = state.servers.first(where: { $0.id == mcpId })?.name ?? mcpId
            let stats = state.contextUsage.mcpStats(for: mcpId)
            let fp = state.contextUsage.mcpFootprint(for: mcpId)
            items.append(DormantItem(
                id: "mcp:\(mcpId)",
                resourceId: mcpId,
                name: name,
                kind: .mcp,
                isGlobal: isGlobal,
                totalCalls: stats.totalCalls30d,
                usedProjectCount: stats.usedProjectIds.count,
                tokens: fp.claudeStartupTokens
            ))
        }

        for skillId in summary.dormantGlobalSkillIds + summary.dormantProjectSkillIds {
            let isGlobal = state.globalSkillIds.contains(skillId)
            let name = state.skills.first(where: { $0.id == skillId })?.name ?? skillId
            let stats = state.contextUsage.skillStats(for: skillId)
            let fp = state.contextUsage.skillFootprint(for: skillId)
            items.append(DormantItem(
                id: "skill:\(skillId)",
                resourceId: skillId,
                name: name,
                kind: .skill,
                isGlobal: isGlobal,
                totalCalls: stats.totalCalls30d,
                usedProjectCount: stats.usedProjectIds.count,
                tokens: fp.antigravityStartupTokens
            ))
        }

        return items.sorted { lhs, rhs in
            if lhs.tokens != rhs.tokens { return lhs.tokens > rhs.tokens }
            return lhs.name < rhs.name
        }
    }

    public var body: some View {
        let s = summary
        VStack(alignment: .leading, spacing: 0) {
            collapsedBar(summary: s)

            if isExpanded {
                Divider()
                    .padding(.horizontal, DesignTokens.Spacing.sm)
                expandedDetails(summary: s)
            }
        }
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }

    private func collapsedBar(summary s: WorkspaceContextSummary) -> some View {
        let toolColor: Color = s.isOverToolCeiling
            ? DesignTokens.Colors.statusError
            : (s.isNearToolCeiling ? DesignTokens.Colors.statusWarning : Color.secondary)

        return HStack(spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xxs) {
                Circle()
                    .fill(healthColor)
                    .frame(width: DesignTokens.Dimensions.statusDotSize, height: DesignTokens.Dimensions.statusDotSize)
                Text(s.health.badgeLabel)
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(healthColor)
            }
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .padding(.vertical, 2)
            .background(healthBackground)
            .clipShape(Capsule())

            Text("~\(s.formattedClaudeTokens) tok")
                .font(DesignTokens.Typography.metaMonospaced)
                .monospacedDigit()
                .foregroundStyle(Color.primary)
                .help("Claude Code startup tokens: ~\(s.formattedClaudeTokens) · Antigravity startup: ~\(s.formattedAntigravityTokens)")

            Text("·")
                .foregroundStyle(DesignTokens.inkTertiary)

            Text("\(s.antigravityToolCount)/\(s.antigravityToolLimit) tools")
                .font(DesignTokens.Typography.metaMonospaced)
                .monospacedDigit()
                .foregroundStyle(toolColor)
                .help("Active Antigravity MCP tool count against the \(s.antigravityToolLimit)-tool ceiling")

            if s.totalDormantCount > 0 {
                Text("·")
                    .foregroundStyle(DesignTokens.inkTertiary)

                Text("\(s.totalDormantCount) dormant")
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(DesignTokens.Colors.statusWarning)
                    .help("\(s.totalDormantCount) active resource(s) had 0 invocations in the last 30 days")
            }

            Spacer(minLength: DesignTokens.Spacing.xs)

            if s.dormantProjectTotalCount > 0 {
                Button("Prune") {
                    state.disableDormantProjectResources(projectId: project.id)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .help("Disable \(s.dormantProjectTotalCount) dormant Project Scope resource(s) in \(project.name)")
                .accessibilityLabel("Prune \(s.dormantProjectTotalCount) dormant project resources")
            }

            Button {
                Task { await state.refreshContextUsage() }
            } label: {
                if state.isRefreshingContextUsage {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary)
                }
            }
            .buttonStyle(.plain)
            .disabled(state.isRefreshingContextUsage)
            .help("Refresh 30-day usage analytics (\(state.contextUsage.scannedSessionsCount) sessions scanned)")
            .accessibilityLabel("Refresh context analytics")

            Button {
                withAnimation(DesignTokens.snappySpring) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 3) {
                    Text(isExpanded ? "Hide" : "Details")
                        .font(DesignTokens.Typography.metaMedium)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .imageScale(.small)
                }
                .foregroundStyle(Color.secondary)
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Collapse context details" : "Expand context breakdown and dormant list")
            .accessibilityLabel(isExpanded ? "Hide context details" : "Show context details")
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.vertical, DesignTokens.Spacing.xs)
    }

    private func expandedDetails(summary s: WorkspaceContextSummary) -> some View {
        let items = dormantItems
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.md) {
                Text("Antigravity: ~\(s.formattedAntigravityTokens) tok")
                    .font(DesignTokens.Typography.metaMonospaced)
                    .foregroundStyle(Color.secondary)

                Text(
                    s.isClaudeToolSearchDeferred
                        ? "Claude Code: ~\(s.formattedClaudeTokens) tok (Tool Search deferred from ~\(s.formattedClaudeEagerTokens))"
                        : "Claude Code: ~\(s.formattedClaudeTokens) tok"
                )
                .font(DesignTokens.Typography.metaMonospaced)
                .foregroundStyle(Color.secondary)

                Spacer()
            }

            if !items.isEmpty {
                VStack(spacing: 2) {
                    ForEach(items.prefix(5)) { item in
                        HStack(spacing: DesignTokens.Spacing.xs) {
                            Image(systemName: item.kind == .mcp ? "server.rack" : "sparkles")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.secondary)
                                .frame(width: 14)

                            Text(item.name)
                                .font(DesignTokens.Typography.rowTitleCompact)
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)

                            Text(item.isGlobal ? "Global" : "Project")
                                .font(DesignTokens.Typography.meta)
                                .foregroundStyle(item.isGlobal ? DesignTokens.Colors.statusWarning : Color.accentColor)
                                .padding(.horizontal, DesignTokens.Spacing.xs)
                                .padding(.vertical, 1)
                                .background((item.isGlobal ? DesignTokens.Colors.statusWarning : Color.accentColor).opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))

                            if item.tokens > 0 {
                                Text("~\(ResourceFootprint.formatTokens(item.tokens)) tok")
                                    .font(DesignTokens.Typography.metaMonospaced)
                                    .foregroundStyle(DesignTokens.inkTertiary)
                            }

                            Spacer()

                            if item.isGlobal && item.usedProjectCount > 0 {
                                Button("Used Projects Only") {
                                    state.moveGlobalResourceToUsedProjects(kind: item.kind, id: item.resourceId)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .help("Remove from Global Core and keep only in the \(item.usedProjectCount) project(s) where used")
                            } else {
                                Button("Disable") {
                                    if item.isGlobal {
                                        switch item.kind {
                                        case .mcp: state.disableGlobalServerFromProject(id: item.resourceId)
                                        case .skill: state.disableGlobalSkillFromProject(id: item.resourceId)
                                        case .plugin: state.disableGlobalPluginFromProject(id: item.resourceId)
                                        }
                                    } else {
                                        switch item.kind {
                                        case .mcp: state.toggleProjectServer(projectId: project.id, serverId: item.resourceId)
                                        case .skill: state.toggleProjectSkill(projectId: project.id, skillId: item.resourceId)
                                        case .plugin: state.toggleProjectPlugin(projectId: project.id, pluginId: item.resourceId)
                                        }
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .help("Disable \(item.name)")
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    if items.count > 5 {
                        Text("+\(items.count - 5) more dormant resources — view all in Health & Activity (⌘4)")
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(DesignTokens.inkTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.vertical, DesignTokens.Spacing.xs)
    }
}
