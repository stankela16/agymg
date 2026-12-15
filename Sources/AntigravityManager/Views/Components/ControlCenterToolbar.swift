import SwiftUI
import AppKit

/// Unified macOS toolbar for the Control Center window.
/// Replaces the 5 redundant status indicators with a single clickable status pill
/// plus power-user actions (`+ Import`, `Quick`, `Sync`, `Inspector`).
public struct ControlCenterToolbar: ToolbarContent {
    @Bindable var state: AppState
    @Binding var isInspectorPresented: Bool

    public init(state: AppState, isInspectorPresented: Binding<Bool>) {
        self.state = state
        self._isInspectorPresented = isInspectorPresented
    }

    private struct StatusPresentation {
        let label: String
        let dotColor: Color
        let backgroundColor: Color
        let tooltip: String
    }

    private var statusPresentation: StatusPresentation {
        if state.isSyncing {
            return StatusPresentation(
                label: "Syncing…",
                dotColor: DesignTokens.Colors.statusSyncing,
                backgroundColor: DesignTokens.Colors.statusSyncingBg,
                tooltip: "Synchronizing Master Vault and workspaces to disk — click to open Health & Activity"
            )
        }

        let guardrailCount = state.guardrailIssues.count
        let driftCount = state.driftIssues.count
        let vaultWarningCount = state.vaultLoadWarning == nil ? 0 : 1
        let waitingCount = state.waitingApprovalPulses.count
        let totalIssues = guardrailCount + driftCount + vaultWarningCount

        let hasCritical = state.guardrailIssues.contains { $0.severity == .critical }
            || state.driftIssues.contains { $0.severity == .error }
            || state.vaultLoadWarning != nil

        if totalIssues > 0 {
            let color = hasCritical ? DesignTokens.Colors.statusError : DesignTokens.Colors.statusWarning
            let bg = hasCritical ? DesignTokens.Colors.statusErrorBg : DesignTokens.Colors.statusWarningBg
            let suffix = totalIssues == 1 ? "issue" : "issues"
            return StatusPresentation(
                label: "\(totalIssues) \(suffix)",
                dotColor: color,
                backgroundColor: bg,
                tooltip: "\(totalIssues) health or sync \(suffix) detected — click to review in Health & Activity"
            )
        }

        if waitingCount > 0 {
            let suffix = waitingCount == 1 ? "agent waiting" : "agents waiting"
            return StatusPresentation(
                label: "\(waitingCount) waiting",
                dotColor: DesignTokens.Colors.statusWarning,
                backgroundColor: DesignTokens.Colors.statusWarningBg,
                tooltip: "\(waitingCount) \(suffix) for approval — click to view Live Agent Pulse"
            )
        }

        let syncNote: String
        if let lastSync = state.lastSyncDate {
            syncNote = "Last synced at \(lastSync.formatted(date: .omitted, time: .shortened))"
        } else {
            syncNote = "\(state.servers.count) MCPs · \(state.skills.count) skills · \(state.projects.count) workspaces"
        }
        return StatusPresentation(
            label: "Synced",
            dotColor: DesignTokens.Colors.statusSuccess,
            backgroundColor: DesignTokens.Colors.statusSuccessBg,
            tooltip: "Vault and workspaces are healthy (\(syncNote)) — click to open Health & Activity"
        )
    }

    private var inspectorNeedsAttention: Bool {
        if case .project(let projectId) = state.navigationSelection,
           let audit = state.projectSafetyAudits[projectId] {
            return audit.overallStatus == .failed || audit.overallStatus == .warning
        }
        return !state.guardrailIssues.isEmpty || !state.driftIssues.isEmpty
    }

    public var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            statusPillButton

            Button {
                WindowRouter.shared.requestOmniImport(openControlCenterIfNeeded: false)
            } label: {
                Label("Import", systemImage: "plus")
            }
            .help("Import MCP server or skill (⌘I)")
            .accessibilityLabel("Import MCP server or skill")

            Button {
                WindowRouter.shared.toggleQuickSwitcher()
            } label: {
                HStack(spacing: DesignTokens.Spacing.xxs) {
                    Image(systemName: "bolt.horizontal.circle")
                    Text("Quick")
                        .font(DesignTokens.Typography.metaMedium)
                }
            }
            .help("Open Quick Switcher HUD (\(GlobalHotkeyManager.shared.shortcut.displayString) or ⌘K)")
            .accessibilityLabel("Open Quick Switcher")

            Button {
                state.syncAll()
            } label: {
                HStack(spacing: DesignTokens.Spacing.xxs) {
                    if state.isSyncing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    Text(state.isSyncing ? "Syncing…" : "Sync")
                }
            }
            .disabled(state.isSyncing)
            .help("Synchronize all workspaces and Master Vault to disk (⌘R)")
            .accessibilityLabel("Sync All Workspaces")

            Button {
                withAnimation(DesignTokens.snappySpring) {
                    isInspectorPresented.toggle()
                }
            } label: {
                Label("Inspector", systemImage: "sidebar.right")
                    .overlay(alignment: .topTrailing) {
                        if inspectorNeedsAttention && !isInspectorPresented {
                            Circle()
                                .fill(DesignTokens.Colors.statusWarning)
                                .frame(width: 6, height: 6)
                                .offset(x: 2, y: -2)
                        }
                    }
            }
            .help(isInspectorPresented ? "Hide Inspector panel (⌥⌘I)" : "Show Inspector panel (⌥⌘I)")
            .accessibilityLabel(isInspectorPresented ? "Hide Inspector" : "Show Inspector")

            Button {
                WindowRouter.shared.requestFeatureGuide(tab: .howItWorks, openControlCenterIfNeeded: false)
            } label: {
                Label("Guide", systemImage: "questionmark.circle")
            }
            .help("Feature Guide & Shortcuts (⇧⌘/)")
            .accessibilityLabel("Feature Guide and Shortcuts")
        }
    }

    private var statusPillButton: some View {
        let status = statusPresentation
        return Button {
            state.navigationSelection = .health
        } label: {
            HStack(spacing: DesignTokens.Spacing.xxs) {
                Circle()
                    .fill(status.dotColor)
                    .frame(width: DesignTokens.Dimensions.statusDotSize, height: DesignTokens.Dimensions.statusDotSize)
                Text(status.label)
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(status.dotColor)
                    .monospacedDigit()
            }
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .padding(.vertical, DesignTokens.Spacing.xxs)
            .background(status.backgroundColor)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(status.tooltip)
        .accessibilityLabel("Status: \(status.label). Open Health and Activity.")
    }
}
