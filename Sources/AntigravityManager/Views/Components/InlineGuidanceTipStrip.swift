import SwiftUI

/// Slim, single-row dismissible inline tip strip with flat hairline styling.
/// Use at most one active tip per view to surface timely guidance without visual clutter.
public struct InlineGuidanceTipStrip: View {
    public let icon: String
    public let message: String
    public let actionLabel: String?
    public let onAction: (() -> Void)?
    public let onDismiss: () -> Void

    @State private var isDismissHovered: Bool = false

    public init(
        icon: String = "lightbulb",
        message: String,
        actionLabel: String? = nil,
        onAction: (() -> Void)? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.icon = icon
        self.message = message
        self.actionLabel = actionLabel
        self.onAction = onAction
        self.onDismiss = onDismiss
    }

    public var body: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: DesignTokens.Spacing.xl, height: DesignTokens.Spacing.xl)
                .background(DesignTokens.brandTint)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
                .accessibilityHidden(true)

            Text(message)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(Color.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: DesignTokens.Spacing.xs)

            if let actionLabel, let onAction {
                Button(actionLabel) {
                    onAction()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(actionLabel)
                .accessibilityLabel(actionLabel)
            }

            Button {
                onDismiss()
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
            .help("Dismiss tip")
            .accessibilityLabel("Dismiss tip")
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.vertical, DesignTokens.Spacing.xs)
        .background(DesignTokens.controlBackground)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous)
                .strokeBorder(DesignTokens.separator, lineWidth: DesignTokens.borderHairline)
        )
    }
}
