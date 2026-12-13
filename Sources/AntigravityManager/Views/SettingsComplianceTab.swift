import SwiftUI
import AppKit

/// Clean native macOS About tab (retains `SettingsComplianceTab` type name for compatibility).
public struct SettingsComplianceTab: View {
    private static let repositoryURL = URL(string: "https://github.com/stankela16/agymg")

    public init() {}

    public var body: some View {
        VStack(spacing: DesignTokens.Spacing.md) {
            Spacer(minLength: DesignTokens.Spacing.md)

            AppLogoView(size: 64, cornerRadius: 14)

            VStack(spacing: DesignTokens.Spacing.xxs) {
                Text("agymg")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(DesignTokens.ink)

                Text("Version \(PathConstants.appVersion)")
                    .font(DesignTokens.Typography.metaMonospaced)
                    .foregroundStyle(DesignTokens.inkSecondary)
            }

            Text("Native macOS Control Plane for Antigravity, Claude Code & OpenCode")
                .font(DesignTokens.Typography.rowTitle)
                .foregroundStyle(DesignTokens.ink)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(DesignTokens.Colors.statusSuccess)
                Text("100% local · Zero telemetry · Zero cloud sync")
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(DesignTokens.inkSecondary)
            }
            .padding(.horizontal, DesignTokens.Spacing.sm)
            .padding(.vertical, DesignTokens.Spacing.xs)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: DesignTokens.borderHairline)
            )

            HStack(spacing: DesignTokens.Spacing.sm) {
                Button {
                    if let url = Self.repositoryURL {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label("GitHub Repository", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .help("Open the agymg GitHub repository in your browser")
                .accessibilityLabel("Open GitHub Repository")

                Button {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: PathConstants.vaultDirectory.path)
                } label: {
                    Label("Reveal Vault", systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .help("Reveal ~/.gemini/manager-vault in Finder")
                .accessibilityLabel("Reveal Vault in Finder")
            }
            .padding(.top, DesignTokens.Spacing.xs)

            Spacer(minLength: DesignTokens.Spacing.md)

            Text("Open source under the MIT License")
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(DesignTokens.inkTertiary)
                .padding(.bottom, DesignTokens.Spacing.md)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, DesignTokens.Spacing.xl)
    }
}
