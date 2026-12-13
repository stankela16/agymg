import SwiftUI

public struct OnboardingFeatureList: View {
    public init() {}

    public var body: some View {
        VStack(spacing: DesignTokens.Spacing.xs) {
            OnboardingFeatureRow(
                icon: "folder.badge.gearshape",
                iconColor: DesignTokens.secondary,
                title: "Automatic Repository Discovery",
                description: "Finds your local git repositories and imports existing Antigravity, Claude Code, and OpenCode setups automatically."
            )
            OnboardingFeatureRow(
                icon: "slider.horizontal.3",
                iconColor: DesignTokens.Colors.statusSuccess,
                title: "Per-Project Tool Isolation",
                description: "Enable only the MCP servers and skills each repository needs, keeping context windows lean and git status clean."
            )
            OnboardingFeatureRow(
                icon: "arrow.triangle.2.circlepath",
                iconColor: DesignTokens.tierOrange,
                title: "One Vault, Every Harness",
                description: "Configure tools once in your Master Vault — agymg keeps Antigravity, Claude Code, and OpenCode in sync automatically."
            )
        }
        .frame(maxWidth: 520)
    }
}
