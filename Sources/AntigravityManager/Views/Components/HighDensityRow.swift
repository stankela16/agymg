import SwiftUI
import AppKit

// MARK: - Scope Badge & Menu Models

public enum HighDensityScopeBadge: Equatable, Sendable {
    case global
    case project(String? = nil)
    case projectCount(Int)
    case repoSkill
    case vault
    case builtin

    public var label: String {
        switch self {
        case .global:
            return "Global"
        case .project(let customLabel):
            return customLabel ?? "Project"
        case .projectCount(let count):
            return count == 1 ? "1 project" : "\(count) projects"
        case .repoSkill:
            return "Repo Skill"
        case .vault:
            return "Vault"
        case .builtin:
            return "Built-in"
        }
    }

    public var foregroundColor: Color {
        switch self {
        case .global:
            return Color(nsColor: .systemOrange)
        case .project, .projectCount:
            return Color.accentColor
        case .repoSkill:
            return Color(nsColor: .systemGreen)
        case .vault:
            return Color.secondary
        case .builtin:
            return Color(nsColor: .systemPurple)
        }
    }

    public var backgroundColor: Color {
        switch self {
        case .global:
            return Color(nsColor: .systemOrange).opacity(0.12)
        case .project, .projectCount:
            return Color.accentColor.opacity(0.12)
        case .repoSkill:
            return Color(nsColor: .systemGreen).opacity(0.12)
        case .vault:
            return Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
        case .builtin:
            return Color(nsColor: .systemPurple).opacity(0.12)
        }
    }

    public var helpText: String {
        switch self {
        case .global:
            return "Enabled in Global Core across all workspaces"
        case .project:
            return "Enabled exclusively in this project's Project Scope"
        case .projectCount(let count):
            return "Enabled in \(count) \(count == 1 ? "project" : "projects")"
        case .repoSkill:
            return "Committed directly inside this repository (Repo Skill)"
        case .vault:
            return "Stored in Master Vault (currently inactive)"
        case .builtin:
            return "Built-in system skill"
        }
    }
}

public struct HighDensityScopeMenuAction: Identifiable {
    public let id: String
    public let title: String
    public let systemImage: String?
    public let isChecked: Bool
    public let isDestructive: Bool
    public let action: @MainActor () -> Void

    public init(
        id: String,
        title: String,
        systemImage: String? = nil,
        isChecked: Bool = false,
        isDestructive: Bool = false,
        action: @escaping @MainActor () -> Void
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.isChecked = isChecked
        self.isDestructive = isDestructive
        self.action = action
    }
}

public struct HighDensityRowWarning: Equatable, Sendable {
    public enum Severity: Equatable, Sendable {
        case warning
        case error
    }

    public let severity: Severity
    public let tooltip: String
    public let accessibilityLabel: String

    public init(severity: Severity, tooltip: String, accessibilityLabel: String? = nil) {
        self.severity = severity
        self.tooltip = tooltip
        self.accessibilityLabel = accessibilityLabel ?? (severity == .error ? "Error: \(tooltip)" : "Warning: \(tooltip)")
    }

    public static func from(_ health: MCPServerHealthStatus?) -> HighDensityRowWarning? {
        guard let health else { return nil }
        let message = health.detail.isEmpty ? health.summary : "\(health.summary) — \(health.detail)"
        switch health.state {
        case .error:
            return HighDensityRowWarning(severity: .error, tooltip: message)
        case .warning:
            return HighDensityRowWarning(severity: .warning, tooltip: message)
        case .healthy, .unknown:
            return nil
        }
    }
}

public struct HighDensityRowAction: Identifiable {
    public let id: String
    public let icon: String
    public let label: String
    public let tooltip: String
    public let role: ButtonRole?
    public let action: @MainActor () -> Void

    public init(
        id: String,
        icon: String,
        label: String,
        tooltip: String,
        role: ButtonRole? = nil,
        action: @escaping @MainActor () -> Void
    ) {
        self.id = id
        self.icon = icon
        self.label = label
        self.tooltip = tooltip
        self.role = role
        self.action = action
    }

    public static func edit(_ action: @escaping @MainActor () -> Void) -> HighDensityRowAction {
        HighDensityRowAction(
            id: "edit",
            icon: "pencil",
            label: "Edit",
            tooltip: "Edit configuration",
            action: action
        )
    }

    public static func inspect(_ action: @escaping @MainActor () -> Void) -> HighDensityRowAction {
        HighDensityRowAction(
            id: "inspect",
            icon: "info.circle",
            label: "Inspect",
            tooltip: "Inspect details",
            action: action
        )
    }

    public static func reveal(_ action: @escaping @MainActor () -> Void) -> HighDensityRowAction {
        HighDensityRowAction(
            id: "reveal",
            icon: "folder",
            label: "Reveal in Finder",
            tooltip: "Reveal in Finder",
            action: action
        )
    }

    public static func demoteToProject(_ action: @escaping @MainActor () -> Void) -> HighDensityRowAction {
        HighDensityRowAction(
            id: "demote-to-project",
            icon: "arrow.down.right.circle",
            label: "Move to Project-only",
            tooltip: "Remove from Global Core and keep enabled only in this project",
            action: action
        )
    }

    public static func delete(_ action: @escaping @MainActor () -> Void) -> HighDensityRowAction {
        HighDensityRowAction(
            id: "delete",
            icon: "trash",
            label: "Delete",
            tooltip: "Delete resource",
            role: .destructive,
            action: action
        )
    }
}

// MARK: - High-Density Resource Row

/// Native OrbStack/Linear-style high-density resource row (`36–40pt` height, compact `32pt`).
/// Designed for reuse across Master Vault / Library (MCPs, Skills, Plugins) and Project Workspaces.
/// Respects ADR-0001: switches for Global resources are never locked in Project views and pair cleanly
/// with a one-click "Move to Project-only" action.
public struct HighDensityRow: View {
    public let status: SemanticStatus
    public let title: String
    public let subtitle: String?
    public let transportBadge: String?
    public let scope: HighDensityScopeBadge?
    public let scopeMenuActions: [HighDensityScopeMenuAction]
    public let calls30d: Int?
    public let isDormant: Bool
    public let footprintTokens: Int?
    public let warning: HighDensityRowWarning?
    public let isOn: Binding<Bool>?
    public let toggleHelp: String?
    public let isSelected: Bool
    public let isCompact: Bool
    public let onTap: (@MainActor () -> Void)?
    public let onEdit: (@MainActor () -> Void)?
    public let onInspect: (@MainActor () -> Void)?
    public let onReveal: (@MainActor () -> Void)?
    public let onDemoteToProject: (@MainActor () -> Void)?
    public let extraActions: [HighDensityRowAction]

    @State private var isHovered: Bool = false

    public init(
        status: SemanticStatus,
        title: String,
        subtitle: String? = nil,
        transportBadge: String? = nil,
        scope: HighDensityScopeBadge? = nil,
        scopeMenuActions: [HighDensityScopeMenuAction] = [],
        calls30d: Int? = nil,
        isDormant: Bool = false,
        footprintTokens: Int? = nil,
        warning: HighDensityRowWarning? = nil,
        isOn: Binding<Bool>? = nil,
        toggleHelp: String? = nil,
        isSelected: Bool = false,
        isCompact: Bool = false,
        onTap: (@MainActor () -> Void)? = nil,
        onEdit: (@MainActor () -> Void)? = nil,
        onInspect: (@MainActor () -> Void)? = nil,
        onReveal: (@MainActor () -> Void)? = nil,
        onDemoteToProject: (@MainActor () -> Void)? = nil,
        extraActions: [HighDensityRowAction] = []
    ) {
        self.status = status
        self.title = title
        self.subtitle = subtitle
        self.transportBadge = transportBadge
        self.scope = scope
        self.scopeMenuActions = scopeMenuActions
        self.calls30d = calls30d
        self.isDormant = isDormant
        self.footprintTokens = footprintTokens
        self.warning = warning
        self.isOn = isOn
        self.toggleHelp = toggleHelp
        self.isSelected = isSelected
        self.isCompact = isCompact
        self.onTap = onTap
        self.onEdit = onEdit
        self.onInspect = onInspect
        self.onReveal = onReveal
        self.onDemoteToProject = onDemoteToProject
        self.extraActions = extraActions
    }

    private var resolvedHoverActions: [HighDensityRowAction] {
        var list: [HighDensityRowAction] = []
        if let onEdit {
            list.append(.edit(onEdit))
        }
        if let onInspect {
            list.append(.inspect(onInspect))
        }
        if let onReveal {
            list.append(.reveal(onReveal))
        }
        list.append(contentsOf: extraActions)
        return list
    }

    private var effectiveScopeMenuActions: [HighDensityScopeMenuAction] {
        if !scopeMenuActions.isEmpty {
            return scopeMenuActions
        }
        if scope == .global, let onDemoteToProject {
            return [
                HighDensityScopeMenuAction(
                    id: "move-project-only",
                    title: "Move to Project-only",
                    systemImage: "arrow.down.right.circle",
                    action: onDemoteToProject
                )
            ]
        }
        return []
    }

    public var body: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            StatusIndicatorDot(status: status, size: DesignTokens.Dimensions.statusDotSize)

            titleAndMetadataSlot

            Spacer(minLength: DesignTokens.Spacing.xs)

            if isHovered && !resolvedHoverActions.isEmpty {
                hoverActionsBar
                    .transition(.opacity)
            }

            if let warning {
                warningIndicator(warning)
            }

            if let scope {
                scopeBadgeSlot(scope)
            }

            if let calls30d {
                callsBadge(calls30d)
            }

            if let footprintTokens {
                footprintLabel(footprintTokens)
            }

            if let isOn {
                toggleControl(isOn)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.vertical, DesignTokens.Spacing.xxs)
        .frame(minHeight: isCompact ? DesignTokens.Dimensions.compactRowHeight : 38)
        .highDensityRowSurface(isHovered: isHovered, isSelected: isSelected)
        .contentShape(Rectangle())
        .onTapGesture {
            onTap?()
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .contextMenu {
            contextMenuContent
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Slots

    @ViewBuilder
    private var titleAndMetadataSlot: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Text(title)
                .font(isCompact ? DesignTokens.Typography.rowTitleCompact : DesignTokens.Typography.rowTitle)
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            if let transportBadge, !transportBadge.isEmpty {
                Text(transportBadge)
                    .font(DesignTokens.Typography.metaMonospaced)
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, DesignTokens.Spacing.xs)
                    .padding(.vertical, DesignTokens.Spacing.xxs)
                    .background(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                    .lineLimit(1)
                    .fixedSize()
            }

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(DesignTokens.Typography.rowSubtitle)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .layoutPriority(1)
    }

    @ViewBuilder
    private var hoverActionsBar: some View {
        HStack(spacing: DesignTokens.Spacing.xxs) {
            ForEach(resolvedHoverActions) { item in
                Button(role: item.role) {
                    item.action()
                } label: {
                    Image(systemName: item.icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(
                            item.role == .destructive
                                ? Color(nsColor: .systemRed)
                                : Color.secondary
                        )
                        .frame(width: 24, height: 24)
                        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.8))
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(item.tooltip)
                .accessibilityLabel("\(item.label) \(title)")
            }
        }
    }

    @ViewBuilder
    private func warningIndicator(_ warning: HighDensityRowWarning) -> some View {
        let iconName = warning.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill"
        let iconColor = warning.severity == .error ? Color(nsColor: .systemRed) : Color(nsColor: .systemOrange)

        Image(systemName: iconName)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(iconColor)
            .frame(width: DesignTokens.Dimensions.iconFrameWidth)
            .help(warning.tooltip)
            .accessibilityLabel(warning.accessibilityLabel)
    }

    @ViewBuilder
    private func scopeBadgeSlot(_ scope: HighDensityScopeBadge) -> some View {
        let menuItems = effectiveScopeMenuActions
        if !menuItems.isEmpty {
            Menu {
                ForEach(menuItems) { item in
                    Button(role: item.isDestructive ? .destructive : nil) {
                        item.action()
                    } label: {
                        HStack {
                            if item.isChecked {
                                Image(systemName: "checkmark")
                            } else if let icon = item.systemImage {
                                Image(systemName: icon)
                            }
                            Text(item.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: DesignTokens.Spacing.xxs) {
                    Text(scope.label)
                        .font(DesignTokens.Typography.metaMedium)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .imageScale(.small)
                }
                .foregroundStyle(scope.foregroundColor)
                .padding(.horizontal, DesignTokens.Spacing.xs)
                .padding(.vertical, DesignTokens.Spacing.xxs)
                .background(scope.backgroundColor)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("\(scope.helpText) — click for scope options")
            .accessibilityLabel("Scope: \(scope.label)")
        } else {
            Text(scope.label)
                .font(DesignTokens.Typography.metaMedium)
                .foregroundStyle(scope.foregroundColor)
                .padding(.horizontal, DesignTokens.Spacing.xs)
                .padding(.vertical, DesignTokens.Spacing.xxs)
                .background(scope.backgroundColor)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
                .fixedSize()
                .help(scope.helpText)
                .accessibilityLabel("Scope: \(scope.label)")
        }
    }

    @ViewBuilder
    private func callsBadge(_ calls: Int) -> some View {
        let label = "\(calls)x"
        let fgColor: Color = isDormant
            ? Color(nsColor: .systemOrange)
            : (calls > 0 ? Color.secondary : Color(nsColor: .tertiaryLabelColor))
        let bgColor: Color = isDormant
            ? Color(nsColor: .systemOrange).opacity(0.12)
            : Color.clear
        let helpCopy = isDormant
            ? "0 invocations in the 30-day Observation Window (Dormant Resource)"
            : "\(calls) \(calls == 1 ? "invocation" : "invocations") in the 30-day Observation Window"

        Text(label)
            .font(DesignTokens.Typography.metaMonospaced)
            .monospacedDigit()
            .foregroundStyle(fgColor)
            .padding(.horizontal, isDormant ? DesignTokens.Spacing.xs : 0)
            .padding(.vertical, isDormant ? DesignTokens.Spacing.xxs : 0)
            .background(bgColor)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
            .frame(minWidth: 32, alignment: .trailing)
            .help(helpCopy)
            .accessibilityLabel(helpCopy)
    }

    @ViewBuilder
    private func footprintLabel(_ tokens: Int) -> some View {
        let formatted = "~\(ResourceFootprint.formatTokens(tokens))"
        Text(formatted)
            .font(DesignTokens.Typography.metaMonospaced)
            .monospacedDigit()
            .foregroundStyle(Color.secondary)
            .frame(minWidth: 44, alignment: .trailing)
            .help("Estimated Context Footprint: ~\(tokens) tokens")
            .accessibilityLabel("Context footprint approximately \(tokens) tokens")
    }

    @ViewBuilder
    private func toggleControl(_ binding: Binding<Bool>) -> some View {
        let defaultHelp: String = {
            if let toggleHelp { return toggleHelp }
            if scope == .global {
                return binding.wrappedValue
                    ? "Disable \(title) in Global Core"
                    : "Enable \(title) in Global Core"
            }
            return binding.wrappedValue ? "Disable \(title)" : "Enable \(title)"
        }()

        Toggle(isOn: binding) {
            Text(title)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .labelsHidden()
        .help(defaultHelp)
        .accessibilityLabel("Toggle \(title)")
        .accessibilityValue(binding.wrappedValue ? "Enabled" : "Disabled")
    }

    @ViewBuilder
    private var contextMenuContent: some View {
        if let onEdit {
            Button {
                onEdit()
            } label: {
                Label("Edit Configuration", systemImage: "pencil")
            }
        }
        if let onInspect {
            Button {
                onInspect()
            } label: {
                Label("Inspect Details", systemImage: "info.circle")
            }
        }
        if let onReveal {
            Button {
                onReveal()
            } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }
        }
        if let onDemoteToProject {
            Divider()
            Button {
                onDemoteToProject()
            } label: {
                Label("Move to Project-only", systemImage: "arrow.down.right.circle")
            }
        }
        if !extraActions.isEmpty {
            Divider()
            ForEach(extraActions) { item in
                Button(role: item.role) {
                    item.action()
                } label: {
                    Label(item.label, systemImage: item.icon)
                }
            }
        }
    }
}
