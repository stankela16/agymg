import SwiftUI

/// Compact 1-line collapsible stack recommendations strip for Project View.
/// Uses `initiallyExpanded: false` inside `ProjectDetailView` so resource toggles sit above the fold,
/// while defaulting to `true` when instantiated standalone so legacy visual/layout tests remain green.
public struct ProjectRecommendationsCard: View {
    @Bindable var state: AppState
    let projectId: String
    @State private var isExpanded: Bool

    public init(state: AppState, projectId: String, initiallyExpanded: Bool = true) {
        self.state = state
        self.projectId = projectId
        self._isExpanded = State(initialValue: initiallyExpanded)
    }

    private var recommendations: [ResourceRecommendation] {
        state.projectRecommendations[projectId] ?? []
    }

    private var stackLabels: [String] {
        state.projectStackLabels[projectId] ?? []
    }

    private var dismissedCount: Int {
        state.dismissedRecommendationCount(for: projectId)
    }

    private var essentialRecommendations: [ResourceRecommendation] {
        recommendations.filter { $0.priority == .high }
    }

    private var stackSummaryText: String {
        if stackLabels.isEmpty {
            return "this repo"
        }
        return stackLabels.prefix(2).joined(separator: " / ")
    }

    public var body: some View {
        if !recommendations.isEmpty {
            activeStrip
        } else if dismissedCount > 0 {
            dismissedNoticeStrip
        }
    }

    private var activeStrip: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)

                Text("\(recommendations.count) suggested for \(stackSummaryText)")
                    .font(DesignTokens.Typography.rowTitleCompact)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)

                Spacer(minLength: DesignTokens.Spacing.xs)

                if dismissedCount > 0 {
                    Button("Restore \(dismissedCount)") {
                        state.resetDismissedRecommendations(for: projectId)
                    }
                    .buttonStyle(.plain)
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .help("Restore \(dismissedCount) previously dismissed suggestion(s)")
                }

                if !essentialRecommendations.isEmpty && essentialRecommendations.count < recommendations.count {
                    Button("Enable Essential (\(essentialRecommendations.count))") {
                        state.enableRecommendations(essentialRecommendations, for: projectId)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Enable \(essentialRecommendations.count) essential stack tools")
                }

                if recommendations.count > 1 {
                    Button("Enable All") {
                        state.enableAllRecommendations(for: projectId)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .help("Enable all \(recommendations.count) suggested resources")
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
                }
                .buttonStyle(.plain)
                .help(isExpanded ? "Collapse suggestions" : "Review suggested resources")
                .accessibilityLabel(isExpanded ? "Hide suggestions" : "Review \(recommendations.count) suggestions")
            }
            .padding(.horizontal, DesignTokens.Spacing.sm)
            .padding(.vertical, DesignTokens.Spacing.xs)

            if isExpanded {
                Divider()
                    .padding(.horizontal, DesignTokens.Spacing.sm)

                VStack(spacing: 2) {
                    ForEach(recommendations, id: \.uniqueKey) { rec in
                        recommendationRow(rec)
                    }
                }
                .padding(.horizontal, DesignTokens.Spacing.sm)
                .padding(.vertical, DesignTokens.Spacing.xs)
            }
        }
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }

    private func recommendationRow(_ rec: ResourceRecommendation) -> some View {
        let priorityColor: Color = {
            switch rec.priority {
            case .high: return Color.accentColor
            case .medium: return DesignTokens.Colors.statusWarning
            case .low: return Color.secondary
            }
        }()

        return HStack(spacing: DesignTokens.Spacing.xs) {
            Text(rec.kind.displayLabel)
                .font(DesignTokens.Typography.metaMonospaced)
                .foregroundStyle(priorityColor)
                .padding(.horizontal, DesignTokens.Spacing.xs)
                .padding(.vertical, 1)
                .background(priorityColor.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                .fixedSize()

            Text(rec.name)
                .font(DesignTokens.Typography.rowTitleCompact)
                .foregroundStyle(Color.primary)
                .lineLimit(1)

            Text(rec.reason)
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: DesignTokens.Spacing.xs)

            Button("Enable") {
                state.enableRecommendedResource(rec, for: projectId)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("Enable \(rec.name) for this project")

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
        .padding(.vertical, DesignTokens.Spacing.xxs)
    }

    private var dismissedNoticeStrip: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: "eye.slash")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondary)
                .accessibilityHidden(true)

            Text("\(dismissedCount) stack suggestion\(dismissedCount == 1 ? "" : "s") dismissed")
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)

            Spacer()

            Button("Restore") {
                state.resetDismissedRecommendations(for: projectId)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("Restore dismissed recommendations for this workspace")
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.vertical, DesignTokens.Spacing.xs)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }
}
