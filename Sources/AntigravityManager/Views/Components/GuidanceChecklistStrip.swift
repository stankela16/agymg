import SwiftUI

/// Zero-box endowed-progress checklist strip backed by `AppState` and `GuidanceStore`.
/// Starts collapsed as a slim single-line bar and expands inline with flat 0.5pt hairlines.
public struct GuidanceChecklistStrip: View {
    @Bindable var state: AppState
    public let store: GuidanceStore
    public let onAction: ((FeatureGuideAction) -> Void)?
    public let onOpenInspector: (() -> Void)?

    @Environment(\.openSettings) private var openSettings
    @State private var isExpanded: Bool
    @State private var isDismissHovered: Bool = false

    public init(
        state: AppState,
        store: GuidanceStore = .shared,
        initiallyExpanded: Bool = false,
        onAction: ((FeatureGuideAction) -> Void)? = nil,
        onOpenInspector: (() -> Void)? = nil
    ) {
        self.state = state
        self.store = store
        self._isExpanded = State(initialValue: initiallyExpanded)
        self.onAction = onAction
        self.onOpenInspector = onOpenInspector
    }

    public var body: some View {
        if store.isChecklistDismissed {
            EmptyView()
        } else {
            let items = store.milestones(for: state)
            let completed = items.filter(\.isCompleted).count
            let total = items.count
            let isAllCompleted = total > 0 && completed >= total

            VStack(alignment: .leading, spacing: 0) {
                if isAllCompleted {
                    completedHeader(total: total)
                } else {
                    progressHeader(completed: completed, total: total)

                    if isExpanded {
                        hairlineDivider
                        expandedRows(items: items)
                        hairlineDivider
                        expandedFooter
                    }
                }
            }
            .background(DesignTokens.controlBackground)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous)
                    .strokeBorder(DesignTokens.separator, lineWidth: DesignTokens.borderHairline)
            )
        }
    }

    // MARK: - Collapsed / Active Header

    private func progressHeader(completed: Int, total: Int) -> some View {
        let fraction = total > 0 ? CGFloat(completed) / CGFloat(total) : 0

        return HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: "checklist")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)

            Text("Getting the most out of agymg")
                .font(DesignTokens.Typography.rowTitleCompact)
                .foregroundStyle(Color.primary)

            Text("·")
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(DesignTokens.inkTertiary)
                .accessibilityHidden(true)

            Text("\(completed)/\(total)")
                .font(DesignTokens.Typography.metaMonospaced)
                .monospacedDigit()
                .foregroundStyle(Color.secondary)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(DesignTokens.surfaceContainer)
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: max(0, 56 * fraction))
            }
            .frame(width: 56, height: DesignTokens.Spacing.xxs)
            .accessibilityHidden(true)

            Spacer(minLength: DesignTokens.Spacing.xs)

            Button {
                withAnimation(DesignTokens.snappySpring) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: DesignTokens.Spacing.xxs) {
                    Text(isExpanded ? "Collapse" : "Explore")
                        .font(DesignTokens.Typography.metaMedium)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(isExpanded ? "Collapse checklist" : "Expand getting-started checklist")
            .accessibilityLabel(isExpanded ? "Collapse getting-started checklist" : "Expand getting-started checklist")

            dismissButton
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.vertical, DesignTokens.Spacing.xs)
    }

    // MARK: - Completed Summary Header (5/5)

    private func completedHeader(total: Int) -> some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.statusSuccess)
                .accessibilityHidden(true)

            Text("All \(total) essentials explored · Open Guide anytime with ⇧⌘/")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(Color.primary)
                .lineLimit(1)

            Spacer(minLength: DesignTokens.Spacing.xs)

            Button("Open Guide") {
                WindowRouter.shared.requestFeatureGuide(tab: .howItWorks, openControlCenterIfNeeded: false)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Open Feature Guide & Playbooks (⇧⌘/)")
            .accessibilityLabel("Open Feature Guide")

            Button("Hide") {
                withAnimation(DesignTokens.snappySpring) {
                    store.dismissChecklist()
                }
            }
            .buttonStyle(.plain)
            .font(DesignTokens.Typography.metaMedium)
            .foregroundStyle(Color.secondary)
            .help("Hide checklist — restore anytime in Settings -> General")
            .accessibilityLabel("Hide completed checklist")
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.vertical, DesignTokens.Spacing.xs)
    }

    // MARK: - Expanded Flat Hairline Rows

    private func expandedRows(items: [GuidanceChecklistItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    hairlineDivider
                }

                HStack(alignment: .center, spacing: DesignTokens.Spacing.sm) {
                    Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(
                            item.isCompleted ? DesignTokens.Colors.statusSuccess : DesignTokens.inkTertiary
                        )
                        .frame(width: DesignTokens.Spacing.md, alignment: .center)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                        Text(item.title)
                            .font(DesignTokens.Typography.rowTitleCompact)
                            .foregroundStyle(item.isCompleted ? Color.secondary : Color.primary)

                        Text(item.subtitle)
                            .font(DesignTokens.Typography.rowSubtitle)
                            .foregroundStyle(Color.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: DesignTokens.Spacing.xs)

                    if item.isCompleted {
                        Text("Done")
                            .font(DesignTokens.Typography.metaMedium)
                            .foregroundStyle(DesignTokens.Colors.statusSuccess)
                            .accessibilityLabel("\(item.title), completed")
                    } else {
                        Button(item.actionLabel) {
                            handleAction(item.action)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(item.subtitle)
                        .accessibilityLabel("\(item.actionLabel): \(item.title)")
                    }
                }
                .padding(.horizontal, DesignTokens.Spacing.sm)
                .padding(.vertical, DesignTokens.Spacing.xs)
            }
        }
    }

    private var expandedFooter: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Text("Want a full walkthrough of scopes, playbooks, and CLI 2.0?")
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)

            Spacer(minLength: DesignTokens.Spacing.xs)

            Button("Open Feature Guide (⇧⌘/)") {
                WindowRouter.shared.requestFeatureGuide(tab: .howItWorks, openControlCenterIfNeeded: false)
            }
            .buttonStyle(.plain)
            .font(DesignTokens.Typography.metaMedium)
            .foregroundStyle(Color.accentColor)
            .help("Open Feature Guide & Playbooks (⇧⌘/)")
            .accessibilityLabel("Open Feature Guide")
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.vertical, DesignTokens.Spacing.xs)
    }

    private var dismissButton: some View {
        Button {
            withAnimation(DesignTokens.snappySpring) {
                store.dismissChecklist()
            }
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isDismissHovered ? Color.primary : Color.secondary)
                .frame(width: 20, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous)
                        .fill(isDismissHovered ? DesignTokens.Colors.hoverBackground : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .onHover { isDismissHovered = $0 }
        .help("Hide checklist — restore anytime in Settings -> General")
        .accessibilityLabel("Dismiss getting-started checklist")
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(DesignTokens.hairline)
            .frame(height: DesignTokens.borderHairline)
    }

    private func handleAction(_ action: FeatureGuideAction) {
        if let onAction {
            onAction(action)
            return
        }
        action.perform(
            state: state,
            onOpenInspector: onOpenInspector,
            onOpenSettings: {
                openSettings()
            }
        )
    }
}
