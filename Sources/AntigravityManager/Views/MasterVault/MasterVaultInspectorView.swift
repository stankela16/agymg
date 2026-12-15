import SwiftUI
import AppKit

/// Clean Inspector panel for Library views.
/// Displays details for the currently inspected MCP server, Skill, or Plugin alongside live Vault diagnostics.
public struct MasterVaultInspectorView: View {
    @Bindable var state: AppState
    public let inspectedResource: InspectedLibraryResource?
    public let onEditServer: ((MCPServerDefinition) -> Void)?
    public let onEditSkill: ((SkillDefinition) -> Void)?

    public init(
        state: AppState,
        inspectedResource: InspectedLibraryResource? = nil,
        onEditServer: ((MCPServerDefinition) -> Void)? = nil,
        onEditSkill: ((SkillDefinition) -> Void)? = nil
    ) {
        self.state = state
        self.inspectedResource = inspectedResource
        self.onEditServer = onEditServer
        self.onEditSkill = onEditSkill
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            if let inspectedResource, hasResolvableResource(inspectedResource) {
                selectedResourceSection(inspectedResource)
            } else {
                emptySelectionPromptCard
            }
            vaultDiagnosticsCard
            vaultOverviewCard
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Empty Selection Prompt Card

    private var emptySelectionPromptCard: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text("Row Inspector")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(Color.primary)
                Spacer()
                Button("Feature Guide") {
                    WindowRouter.shared.requestFeatureGuide(tab: .features, openControlCenterIfNeeded: false)
                }
                .buttonStyle(.plain)
                .font(DesignTokens.Typography.metaMedium)
                .foregroundStyle(Color.accentColor)
                .help("Open Feature Guide to explore all capabilities (⇧⌘/)")
                .accessibilityLabel("Open Feature Guide")
            }

            Text("Click any MCP server, skill, or plugin row to inspect its token cost, environment keys, and enabled workspaces.")
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }

    private func hasResolvableResource(_ resource: InspectedLibraryResource) -> Bool {
        switch resource {
        case .server(let serverId):
            return state.servers.contains(where: { $0.id == serverId })
        case .skill(let skillId):
            return state.skills.contains(where: { $0.id == skillId })
                || state.builtinSkills.contains(where: { $0.id == skillId })
        case .plugin(let pluginId):
            return state.plugins.contains(where: { $0.id == pluginId })
        }
    }

    // MARK: - Selected Resource Inspection

    @ViewBuilder
    private func selectedResourceSection(_ resource: InspectedLibraryResource) -> some View {
        switch resource {
        case .server(let serverId):
            if let server = state.servers.first(where: { $0.id == serverId }) {
                serverInspectorCard(server)
            }
        case .skill(let skillId):
            if let skill = state.skills.first(where: { $0.id == skillId })
                ?? state.builtinSkills.first(where: { $0.id == skillId }) {
                skillInspectorCard(skill)
            }
        case .plugin(let pluginId):
            if let plugin = state.plugins.first(where: { $0.id == pluginId }) {
                pluginInspectorCard(plugin)
            }
        }
    }

    private func serverInspectorCard(_ server: MCPServerDefinition) -> some View {
        let isGlobal = state.globalServerIds.contains(server.id)
        let scopedProjects = state.projects.filter { $0.enabledMCPServerIds.contains(server.id) }
        let health = state.mcpHealthByServerId[server.id]
        let stats = state.contextUsage.mcpStats(for: server.id)
        let footprint = state.contextUsage.mcpFootprint(for: server.id)
        let envKeys = server.config["env"]?.objectValue?.keys.sorted() ?? []
        let headerKeys = server.config["headers"]?.objectValue?.keys.sorted() ?? []

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "server.rack")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(server.name)
                    .font(DesignTokens.Typography.sectionTitle)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Spacer()
                if let onEditServer {
                    Button {
                        onEditServer(server)
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.borderless)
                    .help("Edit MCP server configuration")
                    .accessibilityLabel("Edit \(server.name)")
                }
            }

            keyValueRow("ID", value: server.id, monospaced: true)
            keyValueRow("Transport", value: server.transportLabel)
            keyValueRow("Category", value: server.category)
            keyValueRow("Endpoint", value: server.displayEndpoint, monospaced: true)
            keyValueRow("Scope", value: isGlobal ? "Global Core" : (scopedProjects.isEmpty ? "Vault Only" : "\(scopedProjects.count) projects"))
            keyValueRow("30d Calls", value: "\(stats.totalCalls30d)x", monospaced: true)
            if footprint.claudeStartupTokens > 0 {
                keyValueRow(
                    "Est. Tokens",
                    value: "~\(ResourceFootprint.formatTokens(footprint.claudeStartupTokens)) (\(footprint.toolCount) tools)",
                    monospaced: true
                )
            }

            if !envKeys.isEmpty {
                keyValueRow("Env Keys", value: envKeys.joined(separator: ", "), monospaced: true)
            }
            if !headerKeys.isEmpty {
                keyValueRow("Headers", value: headerKeys.joined(separator: ", "), monospaced: true)
            }

            if let health, health.state == .error || health.state == .warning {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.xxs) {
                    Image(systemName: health.state == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(health.state == .error ? DesignTokens.Colors.statusError : DesignTokens.Colors.statusWarning)
                    Text("\(health.summary): \(health.detail)")
                        .font(DesignTokens.Typography.meta)
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(DesignTokens.Spacing.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(health.state == .error ? DesignTokens.Colors.statusErrorBg : DesignTokens.Colors.statusWarningBg)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
            }

            if !scopedProjects.isEmpty {
                Divider()
                Text("Enabled Workspaces")
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(Color.secondary)
                ForEach(scopedProjects) { project in
                    HStack(spacing: DesignTokens.Spacing.xxs) {
                        Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                        Text(project.name)
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }

    private func skillInspectorCard(_ skill: SkillDefinition) -> some View {
        let isGlobal = state.globalSkillIds.contains(skill.id)
        let scopedProjects = state.projects.filter { $0.enabledSkillIds.contains(skill.id) }
        let stats = state.contextUsage.skillStats(for: skill.id)
        let footprint = state.contextUsage.skillFootprint(for: skill.id)

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(skill.name)
                    .font(DesignTokens.Typography.sectionTitle)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Spacer()
                if let onEditSkill {
                    Button {
                        onEditSkill(skill)
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.borderless)
                    .help("Edit SKILL.md")
                    .accessibilityLabel("Edit \(skill.name)")
                }
            }

            if !skill.description.isEmpty {
                Text(skill.description)
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            keyValueRow("ID", value: skill.id, monospaced: true)
            keyValueRow("Category", value: skill.category)
            keyValueRow("Scope", value: isGlobal ? "Global Core" : (scopedProjects.isEmpty ? "Vault Only" : "\(scopedProjects.count) projects"))
            keyValueRow("30d Calls", value: "\(stats.totalCalls30d)x", monospaced: true)
            if footprint.antigravityStartupTokens > 0 {
                keyValueRow("Startup Cost", value: "~\(ResourceFootprint.formatTokens(footprint.antigravityStartupTokens)) tok", monospaced: true)
            }

            Button {
                NSWorkspace.shared.selectFile(skill.path, inFileViewerRootedAtPath: "")
            } label: {
                Label("Reveal Skill Folder", systemImage: "folder")
                    .font(DesignTokens.Typography.metaMedium)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Reveal \(skill.id) folder in Finder")
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }

    private func pluginInspectorCard(_ plugin: PluginDefinition) -> some View {
        let isGlobal = state.globalPluginIds.contains(plugin.id)
        let scopedProjects = state.projects.filter { $0.enabledPluginIds.contains(plugin.id) }
        let bundledMCPs = state.contextUsage.bundledMCPIds(forPlugin: plugin.id)
        let calls30d = PluginUsageHelper.calls30d(
            for: plugin.id,
            projectId: nil,
            in: state.contextUsage
        )

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(plugin.name)
                    .font(DesignTokens.Typography.sectionTitle)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Spacer()
            }

            if !plugin.description.isEmpty {
                Text(plugin.description)
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            keyValueRow("ID", value: plugin.id, monospaced: true)
            if let version = plugin.version, !version.isEmpty {
                keyValueRow("Version", value: version, monospaced: true)
            }
            keyValueRow("Contents", value: [plugin.hasMCP ? "MCP" : nil, plugin.hasSkills ? "Skills" : nil].compactMap { $0 }.joined(separator: " + "))
            keyValueRow("Scope", value: isGlobal ? "Global Core" : (scopedProjects.isEmpty ? "Vault Only" : "\(scopedProjects.count) projects"))
            keyValueRow("30d Calls", value: "\(calls30d)x", monospaced: true)
            if !bundledMCPs.isEmpty {
                keyValueRow("Bundled MCPs", value: bundledMCPs.joined(separator: ", "), monospaced: true)
            }

            Button {
                NSWorkspace.shared.selectFile(plugin.path, inFileViewerRootedAtPath: "")
            } label: {
                Label("Reveal Plugin Folder", systemImage: "folder")
                    .font(DesignTokens.Typography.metaMedium)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Reveal \(plugin.id) plugin folder in Finder")
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }

    // MARK: - Vault Diagnostics & Overview Cards

    private var vaultDiagnosticsCard: some View {
        let totalServers = state.servers.count
        let healthValues = Array(state.mcpHealthByServerId.values)
        let errorCount = healthValues.filter { $0.state == .error }.count
        let warnCount = healthValues.filter { $0.state == .warning }.count
        let healthyCount = max(0, totalServers - errorCount - warnCount)
        let guardrailCount = state.guardrailIssues.count
        let driftCount = state.driftIssues.count

        let badgeColor: Color = errorCount > 0 || state.guardrailIssues.contains(where: { $0.severity == .critical })
            ? DesignTokens.Colors.statusError
            : ((warnCount > 0 || driftCount > 0 || guardrailCount > 0) ? DesignTokens.Colors.statusWarning : DesignTokens.Colors.statusSuccess)

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "heart.text.square")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(badgeColor)
                Text("Vault Health")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(Color.primary)
                Spacer()
                Button {
                    Task {
                        await state.refreshDiagnostics()
                        await state.refreshGuardrails()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.secondary)
                }
                .buttonStyle(.plain)
                .help("Re-run MCP health, drift, and guardrail checks")
                .accessibilityLabel("Refresh Vault Health")
            }

            keyValueRow("MCP Health", value: "\(healthyCount)/\(totalServers) OK", monospaced: true)
            keyValueRow("Guardrails", value: guardrailCount == 0 ? "Clean" : "\(guardrailCount) open", monospaced: true)
            keyValueRow("Config Drift", value: driftCount == 0 ? "In sync" : "\(driftCount) issues", monospaced: true)
            keyValueRow("Last Sync", value: state.lastSyncDate?.formatted(date: .omitted, time: .shortened) ?? "Not synced", monospaced: true)

            if driftCount > 0 {
                Button {
                    state.syncAll()
                } label: {
                    Label("Reconcile Drift (Sync All)", systemImage: "arrow.triangle.2.circlepath")
                        .font(DesignTokens.Typography.metaMedium)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Synchronize Master Vault to fix configuration drift")
            } else if guardrailCount > 0 {
                Button {
                    state.navigationSelection = .health
                } label: {
                    Label("Review in Health", systemImage: "stethoscope")
                        .font(DesignTokens.Typography.metaMedium)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Open Health & Activity to inspect and fix guardrail issues")
            }
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }

    private var vaultOverviewCard: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "externaldrive.badge.checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("Master Vault")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(Color.primary)
                Spacer()
                Button {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: PathConstants.vaultDirectory.path)
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary)
                }
                .buttonStyle(.plain)
                .help("Reveal Master Vault folder in Finder")
                .accessibilityLabel("Reveal Master Vault")
            }

            keyValueRow("Location", value: displayVaultRootPath, monospaced: true)
            keyValueRow("Global Core", value: "\(state.globalServerIds.count) MCP · \(state.globalSkillIds.count) Sk · \(state.globalPluginIds.count) Pl", monospaced: true)
            keyValueRow("Workspaces", value: "\(state.projects.count) registered", monospaced: true)
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }

    private func keyValueRow(_ key: String, value: String, monospaced: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.xs) {
            Text(key)
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)
            Spacer(minLength: DesignTokens.Spacing.xxs)
            Text(value)
                .font(monospaced ? DesignTokens.Typography.metaMonospaced : DesignTokens.Typography.metaMedium)
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var displayVaultRootPath: String {
        let rawPath = PathConstants.vaultDirectory.path
        if rawPath.contains("AntigravityTestAirlock") {
            return "~/.gemini/manager-vault"
        }
        return (rawPath as NSString).abbreviatingWithTildeInPath
    }
}
