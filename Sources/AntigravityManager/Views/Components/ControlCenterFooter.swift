import SwiftUI

/// Legacy bottom status bar retained solely for backward-compatible test compilation.
/// Removed from the live v2.0 Control Center window in favor of `ControlCenterToolbar`.
public struct ControlCenterFooter: View {
    let state: AppState

    public init(state: AppState) {
        self.state = state
    }

    private var statusDotColor: Color {
        if state.isSyncing {
            return DesignTokens.Colors.statusSyncing
        }
        if state.syncHistory.first?.status == .failure {
            return DesignTokens.Colors.statusError
        }
        return DesignTokens.Colors.statusSuccess
    }

    private var statusBadgeTitle: String {
        if state.isSyncing { return "Syncing" }
        if state.syncHistory.first?.status == .failure { return "Error" }
        return "Synced"
    }

    private var statusBadgeBackground: Color {
        if state.isSyncing { return DesignTokens.Colors.statusSyncingBg }
        if state.syncHistory.first?.status == .failure { return DesignTokens.Colors.statusErrorBg }
        return DesignTokens.Colors.statusSuccessBg
    }

    public var body: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: DesignTokens.Dimensions.statusDotSize, height: DesignTokens.Dimensions.statusDotSize)
                Text("agymg")
                    .font(DesignTokens.Typography.rowTitle)
                    .foregroundStyle(Color.primary)
            }

            Text(statusBadgeTitle)
                .font(DesignTokens.Typography.metaMedium)
                .foregroundStyle(statusDotColor)
                .padding(.horizontal, DesignTokens.Spacing.xs)
                .padding(.vertical, 2)
                .background(statusBadgeBackground)
                .clipShape(Capsule())

            Text("\(state.servers.count) MCPs · \(state.skills.count) Skills · \(state.plugins.count) Plugins · \(state.projects.count) Workspaces")
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)
                .lineLimit(1)

            Spacer()

            if let status = state.statusMessage, !status.isEmpty {
                Text(status)
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else if let lastSync = state.lastSyncDate {
                Text("Synced \(lastSync.formatted(date: .omitted, time: .shortened))")
                    .font(DesignTokens.Typography.metaMonospaced)
                    .foregroundStyle(DesignTokens.inkTertiary)
            }

            Button {
                state.navigationSelection = .health
            } label: {
                Label("Health & Activity", systemImage: "heart.text.square")
                    .font(DesignTokens.Typography.metaMedium)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Open Health & Activity (⌘4)")
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.xs)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.bottom, DesignTokens.Spacing.sm)
    }
}
