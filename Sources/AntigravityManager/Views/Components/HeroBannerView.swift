import SwiftUI
import AppKit

public struct HeroBannerStatItem: Identifiable, Sendable {
    public let id: String
    public let label: String
    public let value: String
    public let icon: String
    public let tint: Color
    public let subtitle: String

    public init(
        id: String = UUID().uuidString,
        label: String,
        value: String,
        icon: String,
        tint: Color = DesignTokens.primary,
        subtitle: String = "Master Vault"
    ) {
        self.id = id
        self.label = label
        self.value = value
        self.icon = icon
        self.tint = tint
        self.subtitle = subtitle
    }
}

/// Legacy banner component retained for backward compatibility with older views/tests.
/// Removed from the live v2.0 Control Center UI; all fake daemon labels and hardcoded gauges are stripped.
public struct HeroBannerView: View {
    public let title: String
    public let subtitle: String?
    public let tagText: String?
    public let iconName: String
    public let iconGradient: LinearGradient
    public let revealPath: String?
    public let stats: [HeroBannerStatItem]

    @State private var isPathCopied = false

    public init(
        title: String,
        subtitle: String? = nil,
        tagText: String? = nil,
        iconName: String = "folder.fill",
        iconGradient: LinearGradient = DesignTokens.Gradients.brandAccent,
        revealPath: String? = nil,
        stats: [HeroBannerStatItem] = []
    ) {
        self.title = title
        self.subtitle = subtitle
        self.tagText = tagText
        self.iconName = iconName
        self.iconGradient = iconGradient
        self.revealPath = revealPath
        self.stats = stats
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                Image(systemName: iconName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.primary)

                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(DesignTokens.Typography.body)
                            .foregroundStyle(Color.secondary)
                    }
                }

                Spacer()

                if let revealPath {
                    pathPill(path: revealPath)
                }
            }

            if !stats.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 140), spacing: DesignTokens.Spacing.sm)],
                    spacing: DesignTokens.Spacing.sm
                ) {
                    ForEach(stats) { statTile(item: $0) }
                }
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.top, DesignTokens.Spacing.md)
    }

    private func pathPill(path: String) -> some View {
        HStack(spacing: DesignTokens.Spacing.xxs) {
            Image(systemName: "folder")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondary)
            Text(path)
                .font(DesignTokens.Typography.code)
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(path, forType: .string)
                withAnimation(DesignTokens.snappySpring) { isPathCopied = true }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_400_000_000)
                    withAnimation(DesignTokens.snappySpring) { isPathCopied = false }
                }
            } label: {
                Image(systemName: isPathCopied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11))
                    .foregroundStyle(isPathCopied ? DesignTokens.Colors.statusSuccess : Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Copy directory path")
            .accessibilityLabel("Copy directory path")
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, DesignTokens.Spacing.xxs)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.pillRadius)
    }

    private func statTile(item: HeroBannerStatItem) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            HStack {
                Text(item.label)
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(Color.secondary)
                Spacer()
                Image(systemName: item.icon)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
            }
            Text(item.value)
                .font(.system(size: 16, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Color.primary)
            Text(item.subtitle)
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(DesignTokens.inkTertiary)
                .lineLimit(1)
        }
        .padding(DesignTokens.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }
}
