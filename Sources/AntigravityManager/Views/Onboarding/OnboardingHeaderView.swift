import SwiftUI

public struct OnboardingHeaderView: View {
    public let mcpCount: Int
    public let skillCount: Int
    public let pluginCount: Int

    public init(mcpCount: Int = 0, skillCount: Int = 0, pluginCount: Int = 0) {
        self.mcpCount = mcpCount
        self.skillCount = skillCount
        self.pluginCount = pluginCount
    }

    private var hasDetectedVaultResources: Bool {
        mcpCount > 0 || skillCount > 0 || pluginCount > 0
    }

    private var vaultReadySummary: String {
        var parts: [String] = []
        if mcpCount > 0 {
            parts.append("\(mcpCount) MCP \(mcpCount == 1 ? "server" : "servers")")
        }
        if skillCount > 0 {
            parts.append("\(skillCount) \(skillCount == 1 ? "skill" : "skills")")
        }
        if pluginCount > 0 {
            parts.append("\(pluginCount) \(pluginCount == 1 ? "plugin" : "plugins")")
        }
        return "\(parts.joined(separator: " · ")) ready"
    }

    public var body: some View {
        VStack(spacing: DesignTokens.Spacing.sm) {
            AppLogoView(size: 56, cornerRadius: 12)

            VStack(spacing: DesignTokens.Spacing.xs) {
                Text("Welcome to agymg")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(DesignTokens.ink)

                Text("Choose your projects folder (like ~/Developer) so agymg can isolate MCP servers and skills per repository.")
                    .font(.system(size: 13))
                    .foregroundStyle(DesignTokens.inkSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 500)
            }

            if hasDetectedVaultResources {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Circle()
                        .fill(DesignTokens.Colors.statusSuccess)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(vaultReadySummary)
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(DesignTokens.ink)
                }
                .padding(.horizontal, DesignTokens.Spacing.sm)
                .padding(.vertical, DesignTokens.Spacing.xxs)
                .background(DesignTokens.Colors.statusSuccessBg)
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(DesignTokens.Colors.statusSuccess.opacity(0.28), lineWidth: DesignTokens.borderHairline)
                )
                .accessibilityLabel("Vault ready: \(vaultReadySummary)")
            }
        }
    }
}
