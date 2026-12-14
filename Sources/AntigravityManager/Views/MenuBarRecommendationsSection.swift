import SwiftUI
import AppKit

/// Sleek 1-line expandable stack recommendations strip (`N suggested for <stack> · [Review ▾]`).
/// Uses neutral macOS semantic surfaces (no orange multi-card walls).
public struct MenuBarRecommendationsSection: View {
    @Bindable var state: AppState
    let projectId: String
    let recommendations: [ResourceRecommendation]
    let stackLabels: [String]
    let onExpandedChange: ((Bool) -> Void)?
    @State private var isExpanded: Bool
    @State private var inspectedKey: String? = nil

    public init(
        state: AppState,
        projectId: String,
        recommendations: [ResourceRecommendation],
        stackLabels: [String] = [],
        initiallyExpanded: Bool = true,
        onExpandedChange: ((Bool) -> Void)? = nil
    ) {
        self.state = state
        self.projectId = projectId
        self.recommendations = recommendations
        self.stackLabels = stackLabels
        self.onExpandedChange = onExpandedChange
        self._isExpanded = State(initialValue: initiallyExpanded)
    }

    private var stackSummaryText: String {
        if stackLabels.isEmpty {
            return "this stack"
        }
        return stackLabels.prefix(2).joined(separator: " · ")
    }

    private var dismissedCount: Int {
        state.dismissedRecommendationCount(for: projectId)
    }

    private var essentialRecommendations: [ResourceRecommendation] {
        recommendations.filter { $0.priority == .high }
    }

    public var body: some View {
        Group {
            if !recommendations.isEmpty {
                expandableStrip
            } else if dismissedCount > 0 {
                restoreOnlyStrip
            }
        }
        .onChange(of: projectId) { _, _ in
            inspectedKey = nil
        }
        .onChange(of: isExpanded) { _, expanded in
            onExpandedChange?(expanded && !recommendations.isEmpty)
        }
        .onChange(of: recommendations.isEmpty) { _, empty in
            if empty && isExpanded {
                isExpanded = false
                onExpandedChange?(false)
            }
        }
    }

    // MARK: - 1-Line Expandable Strip

    private var expandableStrip: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Button {
                    withAnimation(DesignTokens.snappySpring) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)

                        Text("\(recommendations.count) suggested for \(stackSummaryText)")
                            .font(DesignTokens.Typography.metaMedium)
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: DesignTokens.Spacing.xxs)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isExpanded
                    ? "Collapse stack recommendations"
                    : "Review \(recommendations.count) suggested tool\(recommendations.count == 1 ? "" : "s") for \(stackSummaryText)")
                .accessibilityLabel("\(recommendations.count) suggested for \(stackSummaryText)")

                if isExpanded {
                    batchEnableButton
                }

                Button {
                    withAnimation(DesignTokens.snappySpring) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(isExpanded ? "Hide" : "Review")
                            .font(DesignTokens.Typography.metaMedium)
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .imageScale(.small)
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, DesignTokens.Spacing.xs)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help(isExpanded ? "Collapse recommendations" : "Review suggested resources before enabling")
                .accessibilityLabel(isExpanded ? "Hide suggestions" : "Review suggestions")
            }
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .padding(.vertical, DesignTokens.Spacing.xxs)
            .frame(minHeight: 30)

            if isExpanded {
                Divider()
                    .background(Color(nsColor: .separatorColor).opacity(0.6))

                expandedRecommendationsList
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: DesignTokens.borderHairline)
        )
    }

    @ViewBuilder
    private var batchEnableButton: some View {
        if !essentialRecommendations.isEmpty && essentialRecommendations.count < recommendations.count {
            Button {
                state.enableRecommendations(essentialRecommendations, for: projectId)
            } label: {
                Text("Essential (\(essentialRecommendations.count))")
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, DesignTokens.Spacing.xs)
                    .padding(.vertical, 2)
                    .background(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Enable \(essentialRecommendations.count) essential stack tools: \(essentialRecommendations.map(\.name).joined(separator: ", "))")
            .accessibilityLabel("Enable \(essentialRecommendations.count) essential recommendations")
        } else if recommendations.count > 1 {
            Button {
                state.enableAllRecommendations(for: projectId)
            } label: {
                Text("Enable All")
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, DesignTokens.Spacing.xs)
                    .padding(.vertical, 2)
                    .background(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Enable all \(recommendations.count) suggested tools")
            .accessibilityLabel("Enable all \(recommendations.count) recommendations")
        }
    }

    private var expandedRecommendationsList: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            if recommendations.count > 3 {
                ScrollView {
                    VStack(spacing: DesignTokens.Spacing.xxs) {
                        ForEach(recommendations, id: \.uniqueKey) { rec in
                            recommendationRow(rec)
                        }
                    }
                    .padding(.vertical, DesignTokens.Spacing.xxs)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: 120)
            } else {
                VStack(spacing: DesignTokens.Spacing.xxs) {
                    ForEach(recommendations, id: \.uniqueKey) { rec in
                        recommendationRow(rec)
                    }
                }
                .padding(.vertical, DesignTokens.Spacing.xxs)
            }

            if dismissedCount > 0 {
                HStack {
                    Spacer(minLength: 0)
                    restoreDismissedButton
                }
                .padding(.bottom, DesignTokens.Spacing.xxs)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
    }

    private var restoreOnlyStrip: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: "sparkles")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.secondary)
                .accessibilityHidden(true)

            Text("\(dismissedCount) dismissed suggestion\(dismissedCount == 1 ? "" : "s")")
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)
                .lineLimit(1)

            Spacer(minLength: 0)

            restoreDismissedButton
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, DesignTokens.Spacing.xxs)
        .frame(minHeight: 28)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: DesignTokens.borderHairline)
        )
    }

    private var restoreDismissedButton: some View {
        Button {
            state.resetDismissedRecommendations(for: projectId)
        } label: {
            Text("Restore \(dismissedCount) dismissed")
                .font(DesignTokens.Typography.metaMedium)
                .foregroundStyle(Color.accentColor)
        }
        .buttonStyle(.plain)
        .help("Restore \(dismissedCount) dismissed suggestion\(dismissedCount == 1 ? "" : "s") for this project")
        .accessibilityLabel("Restore \(dismissedCount) dismissed suggestions")
    }

    // MARK: - Recommendation Row

    private func recommendationRow(_ rec: ResourceRecommendation) -> some View {
        let isInspected = inspectedKey == rec.uniqueKey

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Button {
                    toggleInspection(for: rec)
                } label: {
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Text(rec.kind.displayLabel)
                            .font(DesignTokens.Typography.metaMonospaced)
                            .foregroundStyle(Color.secondary)
                            .padding(.horizontal, DesignTokens.Spacing.xxs)
                            .padding(.vertical, 2)
                            .background(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                            .fixedSize()

                        Text(rec.name)
                            .font(DesignTokens.Typography.rowTitleCompact)
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Image(systemName: isInspected ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .imageScale(.small)
                            .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                            .accessibilityHidden(true)

                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(rec.reason) — click to inspect details")
                .accessibilityLabel("Inspect \(rec.name) suggestion")

                Button {
                    state.enableRecommendedResource(rec, for: projectId)
                } label: {
                    Text("Enable")
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, DesignTokens.Spacing.xs)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Enable \(rec.name) (\(rec.kind.displayLabel)) for this project")
                .accessibilityLabel("Enable \(rec.name)")

                Button {
                    state.dismissRecommendation(rec, for: projectId)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("Dismiss \(rec.name) suggestion")
                .accessibilityLabel("Dismiss \(rec.name)")
            }
            .frame(minHeight: 30)

            if isInspected {
                recommendationDetailPanel(for: rec)
            }
        }
        .task(id: "\(rec.uniqueKey)-\(isInspected)") {
            if isInspected, rec.kind == .skill, let skill = resolvedSkill(for: rec) {
                state.loadSkillPreviewIfNeeded(for: skill)
            }
        }
    }

    @ViewBuilder
    private func recommendationDetailPanel(for rec: ResourceRecommendation) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            Text(rec.reason)
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)

            switch rec.kind {
            case .skill:
                if let skill = resolvedSkill(for: rec) {
                    if let preview = state.skillPreviews[skill.id], !preview.isEmpty {
                        Text(preview)
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(Color.primary)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        HStack(spacing: DesignTokens.Spacing.xs) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("Loading preview…")
                                .font(DesignTokens.Typography.meta)
                                .foregroundStyle(Color.secondary)
                        }
                    }

                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Button {
                            state.openSkillInControlCenter(skill)
                        } label: {
                            Label("Edit", systemImage: "pencil")
                                .font(DesignTokens.Typography.metaMedium)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Open \(skill.name) in Control Center Skill Editor")

                        Button {
                            NSWorkspace.shared.selectFile(skill.path, inFileViewerRootedAtPath: "")
                        } label: {
                            Image(systemName: "folder")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Reveal \(skill.id) in Finder")
                        .accessibilityLabel("Reveal \(skill.name) in Finder")
                    }
                }

            case .plugin:
                if let plugin = state.plugins.first(where: { $0.id == rec.id }), !plugin.description.isEmpty {
                    Text(plugin.description)
                        .font(DesignTokens.Typography.meta)
                        .foregroundStyle(Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }

            case .mcp:
                if let server = state.servers.first(where: { $0.id == rec.id }) {
                    Text(server.displayEndpoint)
                        .font(DesignTokens.Typography.code)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(DesignTokens.Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .underPageBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
    }

    private func resolvedSkill(for rec: ResourceRecommendation) -> SkillDefinition? {
        state.skills.first(where: { $0.id == rec.id })
            ?? (state.projectLocalSkills[projectId] ?? []).first(where: { $0.id == rec.id })
    }

    private func toggleInspection(for rec: ResourceRecommendation) {
        withAnimation(DesignTokens.snappySpring) {
            inspectedKey = (inspectedKey == rec.uniqueKey) ? nil : rec.uniqueKey
        }
        if rec.kind == .skill, let skill = resolvedSkill(for: rec) {
            state.loadSkillPreviewIfNeeded(for: skill)
        }
    }
}
