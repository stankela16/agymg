import SwiftUI

public struct ProjectFolderOnboardingView: View {
    @Bindable var state: AppState
    @State private var didJustAuthorize: Bool = false
    @State private var connectedFolderPath: String = ""

    public init(state: AppState) {
        self.state = state
    }

    public var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: DesignTokens.Spacing.md)

            if didJustAuthorize {
                connectedConfirmationCard
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.96).combined(with: .opacity),
                        removal: .opacity
                    ))
            } else {
                welcomeContent
                    .transition(.opacity)
            }

            Spacer(minLength: DesignTokens.Spacing.md)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(DesignTokens.Spacing.xl)
        .background(DesignTokens.windowBackground)
    }

    private var welcomeContent: some View {
        VStack(spacing: DesignTokens.Spacing.xl) {
            OnboardingHeaderView(
                mcpCount: state.servers.count,
                skillCount: state.skills.count,
                pluginCount: state.plugins.count
            )

            OnboardingFeatureList()

            OnboardingSetupCard(
                state: state,
                onConnected: { folderDisplayPath in
                    connectedFolderPath = folderDisplayPath
                    withAnimation(DesignTokens.smoothSpring) {
                        didJustAuthorize = true
                    }
                },
                onSkip: {
                    skipOnboarding()
                }
            )
        }
    }

    private var connectedConfirmationCard: some View {
        VStack(spacing: DesignTokens.Spacing.md) {
            ZStack {
                Circle()
                    .fill(DesignTokens.Colors.statusSuccessBg)
                    .frame(width: 64, height: 64)
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(DesignTokens.Colors.statusSuccess)
            }

            VStack(spacing: DesignTokens.Spacing.xxs) {
                Text("Projects Folder Connected")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(DesignTokens.ink)

                Text(connectedSummaryText)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.inkSecondary)
                    .multilineTextAlignment(.center)
            }

            if !state.projects.isEmpty {
                let previewNames = state.projects.prefix(5).map(\.name).joined(separator: ", ")
                let overflow = state.projects.count > 5 ? " +\(state.projects.count - 5) more" : ""
                Text(previewNames + overflow)
                    .font(DesignTokens.Typography.code)
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, DesignTokens.Spacing.sm)
                    .padding(.vertical, DesignTokens.Spacing.xxs)
                    .background(Color.accentColor.opacity(0.10))
                    .clipShape(Capsule())
            }

            Button {
                withAnimation(DesignTokens.smoothSpring) {
                    state.isProjectsFolderAuthorized = true
                }
            } label: {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Text("Open Control Center")
                    Image(systemName: "arrow.right")
                }
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, DesignTokens.Spacing.md)
                .padding(.vertical, DesignTokens.Spacing.xxs)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .help("Finish setup and open Control Center (Return)")
            .accessibilityLabel("Open Control Center")
        }
        .padding(DesignTokens.Spacing.xl)
        .frame(maxWidth: 460)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.md)
    }

    private var connectedSummaryText: String {
        let count = state.projects.count
        let folderLabel = connectedFolderPath.isEmpty ? "your projects folder" : connectedFolderPath
        if count == 0 {
            return "Connected to \(folderLabel). You can import any repository from the sidebar at any time."
        }
        return "Found \(count) \(count == 1 ? "repository" : "repositories") in \(folderLabel), ready for per-project MCP and skill sync."
    }

    private func skipOnboarding() {
        ProjectFolderAccessManager.shared.isAuthorized = true
        withAnimation(DesignTokens.smoothSpring) {
            state.isProjectsFolderAuthorized = true
        }
        Task {
            await state.refreshProjects()
        }
    }
}
