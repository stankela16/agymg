import SwiftUI

/// Legacy sidebar engine footer retained solely for backward-compatible test compilation.
/// Removed from the live v2.0 `ControlCenterSidebar` in favor of the single toolbar status pill.
public struct VaultEngineFooterView: View {
    var state: AppState? = nil

    public init(state: AppState? = nil) {
        self.state = state
    }

    private var statusBadge: (label: String, color: Color, background: Color) {
        guard let state else {
            return ("Ready", DesignTokens.Colors.statusSuccess, DesignTokens.Colors.statusSuccessBg)
        }
        if state.isSyncing {
            return ("Syncing", DesignTokens.Colors.statusSyncing, DesignTokens.Colors.statusSyncingBg)
        }
        let activeServerIds = state.globalServerIds.union(state.projects.flatMap(\.enabledMCPServerIds))
        let activeHealth = state.mcpHealthByServerId.filter { activeServerIds.contains($0.key) }.values
        let auditFailed = state.projectSafetyAudits.values.filter { $0.overallStatus == .failed }.count
        let mcpErrors = activeHealth.filter { $0.state == .error }.count
        let driftErrors = state.driftIssues.filter { $0.severity == .error }.count
        let totalErrors = auditFailed + mcpErrors + driftErrors
        if totalErrors > 0 {
            return ("\(totalErrors) err", DesignTokens.Colors.statusError, DesignTokens.Colors.statusErrorBg)
        }

        let auditWarn = state.projects.filter { proj in
            !proj.enabledMCPServerIds.isEmpty && state.projectSafetyAudits[proj.id]?.overallStatus == .warning
        }.count
        let mcpWarnings = activeHealth.filter { $0.state == .warning }.count
        let driftWarnings = state.driftIssues.filter { $0.severity == .warning }.count
        let totalWarnings = auditWarn + mcpWarnings + driftWarnings
        if totalWarnings > 0 {
            return ("\(totalWarnings) warn", DesignTokens.Colors.statusWarning, DesignTokens.Colors.statusWarningBg)
        }
        return ("Ready", DesignTokens.Colors.statusSuccess, DesignTokens.Colors.statusSuccessBg)
    }

    public var body: some View {
        let status = statusBadge
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            HStack {
                Text("Master Vault")
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(Color.primary)
                Spacer()
                Text(status.label)
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(status.color)
                    .padding(.horizontal, DesignTokens.Spacing.xs)
                    .padding(.vertical, 2)
                    .background(status.background)
                    .clipShape(Capsule())
            }

            Text("~/.gemini/manager-vault/")
                .font(DesignTokens.Typography.code)
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
        .padding(DesignTokens.Spacing.xs)
    }
}
