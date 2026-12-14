import SwiftUI
import AppKit

public struct MenuBarServerRow: View {
    @Bindable var state: AppState
    let server: MCPServerDefinition
    let projectId: String?
    let isExpanded: Bool
    let onToggleExpand: (() -> Void)?
    @State private var isHovered: Bool = false
    @State private var isCopied: Bool = false

    public init(
        state: AppState,
        server: MCPServerDefinition,
        projectId: String? = nil,
        isExpanded: Bool = false,
        onToggleExpand: (() -> Void)? = nil
    ) {
        self.state = state
        self.server = server
        self.projectId = projectId
        self.isExpanded = isExpanded
        self.onToggleExpand = onToggleExpand
    }

    private var project: ProjectProfile? {
        guard let projectId else { return nil }
        return state.projects.first(where: { $0.id == projectId })
    }

    private var isGlobal: Bool {
        state.globalServerIds.contains(server.id)
    }

    private var isProjectEnabled: Bool {
        project?.enabledMCPServerIds.contains(server.id) ?? false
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

    private var healthStatus: MCPServerHealthStatus? {
        state.mcpHealthByServerId[server.id]
    }

    private var hasHealthAlert: Bool {
        guard let healthStatus else { return false }
        return healthStatus.state == .error || healthStatus.state == .warning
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
            .help(isExpanded ? "Collapse \(server.name) details" : "Inspect \(server.name) endpoint, footprint, and health")
            .accessibilityLabel("\(server.name), \(isExpanded ? "collapse details" : "inspect details")")
        } else {
            headerLabel
        }
    }

    private var headerLabel: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Circle()
                .fill(statusDotColor)
                .frame(width: DesignTokens.Dimensions.statusDotSize, height: DesignTokens.Dimensions.statusDotSize)
                .help(statusDotHelp)
                .accessibilityHidden(true)

            Text(server.name)
                .font(DesignTokens.Typography.rowTitleCompact)
                .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            if let health = healthStatus, health.state == .error || health.state == .warning {
                Image(systemName: health.state == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(health.state == .error ? Color(nsColor: .systemRed) : Color(nsColor: .systemOrange))
                    .help("\(health.summary): \(health.detail)")
                    .accessibilityLabel("\(health.state == .error ? "Error" : "Warning"): \(health.summary)")
            }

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
                let stats = state.contextUsage.mcpStats(for: server.id)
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
                        ? "Dormant: 0 calls in the last 30 days (\(stats.totalCalls30d)x across all projects)"
                        : "\(calls) \(calls == 1 ? "call" : "calls") in the last 30 days")
                    .accessibilityLabel(calls == 0 ? "Dormant, 0 calls in 30 days" : "\(calls) calls in 30 days")
            }

            toggleControl
        }
        .fixedSize(horizontal: true, vertical: false)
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

    private var statusDotColor: Color {
        if let health = healthStatus, health.state == .error {
            return Color(nsColor: .systemRed)
        }
        if isEnabled {
            if let health = healthStatus, health.state == .warning {
                return Color(nsColor: .systemOrange)
            }
            return Color(nsColor: .systemGreen)
        }
        return Color(nsColor: .tertiaryLabelColor).opacity(0.5)
    }

    private var statusDotHelp: String {
        if let health = healthStatus, health.state == .error {
            return "Error: \(health.summary)"
        }
        if isEnabled {
            if let health = healthStatus, health.state == .warning {
                return "Warning: \(health.summary)"
            }
            return isInheritedGlobal ? "Enabled globally" : "Enabled"
        }
        return "Disabled"
    }

    // MARK: - Inline Detail Tray

    private var expandedDetailView: some View {
        let footprint = state.contextUsage.mcpFootprint(for: server.id)

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Text(server.transportLabel)
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, DesignTokens.Spacing.xxs)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))

                Text(server.category)
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                if footprint.claudeStartupTokens > 0 || footprint.toolCount > 0 {
                    let toolsPrefix = footprint.toolCount > 0 ? "\(footprint.toolCount)t · " : ""
                    let tokensText = footprint.claudeStartupTokens > 0
                        ? "~\(ResourceFootprint.formatTokens(footprint.claudeStartupTokens)) tok"
                        : ""
                    Text("\(toolsPrefix)\(tokensText)")
                        .font(DesignTokens.Typography.metaMonospaced)
                        .foregroundStyle(Color.secondary)
                        .help("Estimated Context Footprint: ~\(footprint.antigravityStartupTokens) tok (Antigravity) / ~\(footprint.claudeStartupTokens) tok (Claude Code)")
                }
            }

            HStack(alignment: .top, spacing: DesignTokens.Spacing.xs) {
                Text(server.displayEndpoint)
                    .font(DesignTokens.Typography.code)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                Button {
                    copyEndpoint()
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isCopied ? Color(nsColor: .systemGreen) : Color.secondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("Copy server endpoint")
                .accessibilityLabel("Copy endpoint for \(server.name)")
            }
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .padding(.vertical, DesignTokens.Spacing.xxs)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))

            if let health = healthStatus, health.state == .error || health.state == .warning {
                let alertColor = health.state == .error ? Color(nsColor: .systemRed) : Color(nsColor: .systemOrange)
                let alertBg = health.state == .error ? DesignTokens.Colors.statusErrorBg : DesignTokens.Colors.statusWarningBg

                HStack(alignment: .top, spacing: DesignTokens.Spacing.xxs) {
                    Image(systemName: health.state == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(alertColor)
                        .accessibilityHidden(true)

                    Text("\(health.summary): \(health.detail)")
                        .font(DesignTokens.Typography.meta)
                        .foregroundStyle(alertColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, DesignTokens.Spacing.xs)
                .padding(.vertical, DesignTokens.Spacing.xxs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alertBg)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
            }

            HStack(spacing: DesignTokens.Spacing.xs) {
                if isInheritedGlobal, let pId = projectId {
                    Button {
                        state.demoteGlobalResourceToProjects(kind: .mcp, id: server.id, projectIds: [pId])
                    } label: {
                        Label("Project-only", systemImage: "arrow.down.right.circle")
                            .font(DesignTokens.Typography.metaMedium)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Remove \(server.name) from Global Core and keep enabled only in \(project?.name ?? "this project")")
                    .accessibilityLabel("Move \(server.name) to Project-only")
                }

                Button {
                    state.navigationSelection = .libraryMCPs
                    PendingViewRequests.shared.requestEditServer(server)
                    WindowRouter.triggerOpen()
                } label: {
                    Label("Edit", systemImage: "pencil")
                        .font(DesignTokens.Typography.metaMedium)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Edit \(server.name) in Control Center")
                .accessibilityLabel("Edit \(server.name)")

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, DesignTokens.Spacing.xs)
    }

    private func copyEndpoint() {
        let text = server.serverUrl ?? server.summary
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation(DesignTokens.snappySpring) { isCopied = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            withAnimation(DesignTokens.snappySpring) { isCopied = false }
        }
    }

    // MARK: - Toggle Control (ADR-0001 Parity)

    @ViewBuilder
    private var toggleControl: some View {
        if isInheritedGlobal {
            Toggle("", isOn: Binding(
                get: { true },
                set: { newValue in
                    if !newValue {
                        state.disableGlobalServerFromProject(id: server.id)
                    }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help("Disable \(server.name) in Global Core (applies to all workspaces)")
            .accessibilityLabel("Toggle \(server.name) globally")
        } else if let pId = projectId {
            Toggle("", isOn: Binding(
                get: { isProjectEnabled },
                set: { _ in state.toggleProjectServer(projectId: pId, serverId: server.id) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help(isProjectEnabled
                ? "Disable \(server.name) for this project"
                : "Enable \(server.name) for \(project?.name ?? "this project")")
            .accessibilityLabel("Toggle \(server.name) for project")
        } else {
            Toggle("", isOn: Binding(
                get: { isGlobal },
                set: { _ in state.toggleGlobalServer(id: server.id) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help(isGlobal
                ? "Disable \(server.name) in Global Core"
                : "Enable \(server.name) in Global Core")
            .accessibilityLabel("Toggle \(server.name) in Global Core")
        }
    }

    @ViewBuilder
    private var contextMenuContent: some View {
        Button {
            copyEndpoint()
        } label: {
            Label("Copy Endpoint", systemImage: "doc.on.doc")
        }

        if isInheritedGlobal, let pId = projectId {
            Button {
                state.demoteGlobalResourceToProjects(kind: .mcp, id: server.id, projectIds: [pId])
            } label: {
                Label("Move to Project-only", systemImage: "arrow.down.right.circle")
            }
        }

        Divider()

        Button {
            state.navigationSelection = .libraryMCPs
            PendingViewRequests.shared.requestEditServer(server)
            WindowRouter.triggerOpen()
        } label: {
            Label("Edit in Control Center", systemImage: "pencil")
        }
    }
}
