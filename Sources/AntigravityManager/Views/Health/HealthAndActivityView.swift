import SwiftUI
import AppKit

/// Unified Health & Activity dashboard (`⌘4`) combining:
/// 1. Live Agent Pulse (Antigravity, Claude Code, OpenCode)
/// 2. Context Diet & Tool Ceiling (Antigravity 100-tool bar, Claude deferred search, dormant pruning)
/// 3. Proactive Guardrails (7 categories grouped by severity + 1-click safe fixes)
/// 4. Recent Sync Activity (compact log + Open Log File / Clear)
public struct HealthAndActivityView: View {
    @Bindable var state: AppState

    @State private var selectedContextScopeId: String = "__global__"
    @State private var expandedLogIds: Set<UUID> = []
    @State private var isFixingAllGuardrails: Bool = false
    @State private var fixingIssueIds: Set<String> = []
    @State private var showClearLogsConfirmation: Bool = false

    public init(state: AppState) {
        self.state = state
    }

    private var selectedContextProject: ProjectProfile? {
        guard selectedContextScopeId != "__global__" else { return nil }
        return state.projects.first { $0.id == selectedContextScopeId }
    }

    private var activeSummary: WorkspaceContextSummary {
        state.contextSummary(for: selectedContextProject)
    }

    private var hasScannedSessions: Bool {
        state.contextUsage.scannedSessionsCount > 0
    }

    /// Global-wide dormancy summary across ALL workspaces (never scoped to a single project).
    public static func globalDormancySummary(for state: AppState) -> WorkspaceContextSummary {
        state.contextUsage.summary(
            for: nil,
            globalServerIds: state.globalServerIds,
            globalSkillIds: state.globalSkillIds,
            globalPluginIds: state.globalPluginIds
        )
    }

    /// Returns the IDs of Global Core resources that have 0 calls across ALL workspaces over the
    /// 30-day window (empty until at least 1 session has been scanned).
    public static func globallyDormantResourceIds(
        for state: AppState
    ) -> (mcpIds: [String], skillIds: [String], pluginIds: [String]) {
        guard state.contextUsage.scannedSessionsCount > 0 else {
            return ([], [], [])
        }
        let globalSummary = globalDormancySummary(for: state)
        return (
            globalSummary.dormantGlobalMCPIds,
            globalSummary.dormantGlobalSkillIds,
            globalSummary.dormantGlobalPluginIds
        )
    }

    private var fixableGuardrails: [GuardrailIssue] {
        state.guardrailIssues.filter { $0.fixKind != nil }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                if let warning = state.vaultLoadWarning {
                    vaultIntegrityBanner(warning)
                }

                liveAgentPulseSection
                contextDietSection
                proactiveGuardrailsSection
                recentSyncActivitySection
            }
            .padding(DesignTokens.Spacing.md)
        }
        .background(DesignTokens.windowBackground)
        .onAppear {
            GuidanceStore.shared.markMilestone(.checkedHealthOrInspector)
            if let activeId = state.selectedProjectId,
               state.projects.contains(where: { $0.id == activeId }) {
                selectedContextScopeId = activeId
            }
        }
        .confirmationDialog(
            "Clear sync activity log?",
            isPresented: $showClearLogsConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear Activity", role: .destructive) {
                state.clearSyncHistory()
                expandedLogIds.removeAll()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears the in-memory session history. The persistent log file on disk is kept intact.")
        }
    }

    // MARK: - Vault Integrity Banner

    private func vaultIntegrityBanner(_ warning: String) -> some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.statusError)
                .accessibilityHidden(true)

            Text(warning)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(Color.primary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: DesignTokens.Spacing.xs)

            Button("Reveal Vault") {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: PathConstants.vaultDirectory.path)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button("Dismiss") {
                Task { await state.dismissVaultLoadWarning() }
            }
            .buttonStyle(.borderless)
            .font(DesignTokens.Typography.metaMedium)
        }
        .padding(DesignTokens.Spacing.sm)
        .background(DesignTokens.Colors.statusErrorBg)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous)
                .strokeBorder(DesignTokens.Colors.statusError.opacity(0.35), lineWidth: DesignTokens.borderStandard)
        )
    }

    // MARK: - 1. Live Agent Pulse

    private var liveAgentPulseSection: some View {
        let pulses = state.activePulses
        let waitingCount = state.waitingApprovalPulses.count
        let runningCount = state.runningPulses.count

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(waitingCount > 0 ? DesignTokens.Colors.statusWarning : Color.accentColor)
                        .accessibilityHidden(true)

                    Text("Live Agent Pulse")
                        .font(DesignTokens.Typography.sectionTitle)
                        .foregroundStyle(Color.primary)

                    if waitingCount > 0 {
                        statusPill(
                            "\(waitingCount) waiting",
                            color: DesignTokens.Colors.statusWarning,
                            background: DesignTokens.Colors.statusWarningBg
                        )
                    }
                    if runningCount > 0 {
                        statusPill(
                            "\(runningCount) running",
                            color: DesignTokens.Colors.statusSuccess,
                            background: DesignTokens.Colors.statusSuccessBg
                        )
                    }

                    Spacer()

                    Button {
                        Task { await state.refreshAgentPulses() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                            .font(DesignTokens.Typography.metaMedium)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Scan recent Antigravity, Claude Code, and OpenCode sessions")
                    .accessibilityLabel("Refresh Live Agent Pulse")
                }

                Text("Live status of Antigravity, Claude Code, and OpenCode sessions — jump straight to any agent waiting for approval.")
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if pulses.isEmpty {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Image(systemName: "moon.zzz")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.secondary)
                        .accessibilityHidden(true)
                    Text("No active Antigravity, Claude Code, or OpenCode sessions in the last 15 minutes.")
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(Color.secondary)
                    Spacer()
                }
                .padding(DesignTokens.Spacing.sm)
                .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
            } else {
                VStack(spacing: 2) {
                    ForEach(pulses) { pulse in
                        agentPulseRow(pulse)
                    }
                }
                .padding(DesignTokens.Spacing.xxs)
                .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
            }
        }
    }

    private func agentPulseRow(_ pulse: AgentSessionPulse) -> some View {
        let dotColor: Color = {
            switch pulse.status {
            case .waitingForApproval: return DesignTokens.Colors.statusWarning
            case .running: return DesignTokens.Colors.statusSuccess
            case .completed: return Color.accentColor
            case .idle: return DesignTokens.Colors.statusInactive
            }
        }()

        return HStack(spacing: DesignTokens.Spacing.xs) {
            Circle()
                .fill(dotColor)
                .frame(width: DesignTokens.Dimensions.statusDotSize, height: DesignTokens.Dimensions.statusDotSize)
                .accessibilityHidden(true)

            HStack(spacing: DesignTokens.Spacing.xxs) {
                Image(systemName: pulse.harness.symbolName)
                    .font(.system(size: 11, weight: .medium))
                Text(pulse.harness.displayName)
                    .font(DesignTokens.Typography.metaMedium)
            }
            .foregroundStyle(Color.secondary)
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .padding(.vertical, 2)
            .background(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Text(pulse.projectName)
                        .font(DesignTokens.Typography.rowTitle)
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)

                    Text(pulse.status.rawValue)
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(dotColor)
                }

                Text(pulse.lastActionSummary)
                    .font(DesignTokens.Typography.rowSubtitle)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: DesignTokens.Spacing.xs)

            if let pct = pulse.estimatedContextPercent {
                Text("\(pct)% ctx")
                    .font(DesignTokens.Typography.metaMonospaced)
                    .monospacedDigit()
                    .foregroundStyle(pct >= 80 ? DesignTokens.Colors.statusWarning : Color.secondary)
                    .padding(.horizontal, DesignTokens.Spacing.xs)
                    .padding(.vertical, 2)
                    .background(pct >= 80 ? DesignTokens.Colors.statusWarningBg : Color(nsColor: .underPageBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                    .help("Estimated context window usage: \(pct)%")
            }

            Text(pulse.lastActivity.formatted(date: .omitted, time: .shortened))
                .font(DesignTokens.Typography.metaMonospaced)
                .monospacedDigit()
                .foregroundStyle(DesignTokens.inkTertiary)

            Button("Focus Window") {
                _ = state.focusAgentPulse(pulse)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Bring \(pulse.harness.displayName) window to front")
            .accessibilityLabel("Focus \(pulse.harness.displayName) window for \(pulse.projectName)")
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.vertical, DesignTokens.Spacing.xs)
    }

    // MARK: - 2. Context Diet & Tool Ceiling

    private var contextDietSection: some View {
        let summary = activeSummary
        let toolRatio = min(1.0, Double(summary.antigravityToolCount) / Double(max(1, summary.antigravityToolLimit)))
        let toolBarColor: Color = summary.isOverToolCeiling
            ? DesignTokens.Colors.statusError
            : (summary.isNearToolCeiling ? DesignTokens.Colors.statusWarning : DesignTokens.Colors.statusSuccess)
        let healthColor: Color = {
            switch summary.health {
            case .clean: return DesignTokens.Colors.statusSuccess
            case .heavy: return DesignTokens.Colors.statusWarning
            case .bloated: return DesignTokens.Colors.statusError
            }
        }()
        let healthBg: Color = {
            switch summary.health {
            case .clean: return DesignTokens.Colors.statusSuccessBg
            case .heavy: return DesignTokens.Colors.statusWarningBg
            case .bloated: return DesignTokens.Colors.statusErrorBg
            }
        }()

        let scanned = hasScannedSessions
        let globalDormant = Self.globallyDormantResourceIds(for: state)
        let dormantGlobalCount = globalDormant.mcpIds.count
            + globalDormant.skillIds.count
            + globalDormant.pluginIds.count
        let visibleTotalDormant = scanned ? summary.totalDormantCount : 0
        let visibleProjectDormant = scanned ? summary.dormantProjectTotalCount : 0

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Image(systemName: "gauge.with.dots.needle.33percent")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(healthColor)
                        .accessibilityHidden(true)

                    Text("Context Diet & Tool Ceiling")
                        .font(DesignTokens.Typography.sectionTitle)
                        .foregroundStyle(Color.primary)

                    statusPill(summary.health.badgeLabel, color: healthColor, background: healthBg)

                    InfoPopoverButton(
                        title: "Context Diet & Tool Ceiling",
                        summary: "Tracks active startup tools and token overhead across Global Core or any workspace so agents stay fast and dependable.",
                        points: [
                            InfoPopoverPoint(
                                icon: "gauge.with.dots.needle.33percent",
                                heading: "Antigravity 100-Tool Limit",
                                detail: "Antigravity drops or fails to load MCP tools beyond 100 active tools. Move repo-specific servers out of Global Core."
                            ),
                            InfoPopoverPoint(
                                icon: "text.magnifyingglass",
                                heading: "Claude Code Deferred Search",
                                detail: "When eager MCP schemas exceed 10k tokens, Claude Code defers tool definitions on demand to protect your context window."
                            ),
                            InfoPopoverPoint(
                                icon: "clock.arrow.circlepath",
                                heading: "Safe Non-Destructive Dormant Pruning",
                                detail: "Flags active tools with 0 calls over the last 30 days so you can uncheck unused ones in one click."
                            )
                        ],
                        reassuranceNote: "Disabling dormant tools only unchecks them from active scopes — everything remains safely stored in your Master Vault.",
                        guideTab: .playbooks,
                        helpText: "Learn about the 100-tool limit, Claude Code Deferred Search, and safe dormant pruning"
                    )

                    Spacer()

                    Picker("Scope", selection: $selectedContextScopeId) {
                        Text("Global Core").tag("__global__")
                        if !state.projects.isEmpty {
                            Divider()
                            ForEach(state.projects) { project in
                                Text(project.name).tag(project.id)
                            }
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 180)
                    .help("Inspect context footprint for Global Core or a specific workspace")
                    .accessibilityLabel("Context Diet Scope")

                    Button {
                        Task { await state.refreshContextUsage() }
                    } label: {
                        if state.isRefreshingContextUsage {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(state.isRefreshingContextUsage)
                    .help("Re-scan 30-day session transcripts (\(state.contextUsage.scannedSessionsCount) sessions indexed)")
                    .accessibilityLabel("Refresh context analytics")
                }

                Text("Track startup tool counts and tokens, and uncheck tools unused over the last 30 days.")
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
                // Antigravity 100-Tool Ceiling Bar
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    HStack {
                        Text("Antigravity Active Tool Ceiling")
                            .font(DesignTokens.Typography.metaMedium)
                            .foregroundStyle(Color.primary)
                        Spacer()
                        Text("\(summary.antigravityToolCount) / \(summary.antigravityToolLimit) tools")
                            .font(DesignTokens.Typography.metaMonospaced)
                            .monospacedDigit()
                            .foregroundStyle(toolBarColor)
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                            Capsule()
                                .fill(toolBarColor)
                                .frame(width: max(toolRatio > 0 ? 6 : 0, geo.size.width * toolRatio))
                        }
                    }
                    .frame(height: 6)

                    if summary.isOverToolCeiling {
                        Text("Over the 100-tool limit — Antigravity may fail to load or drop MCP tools. Move unused MCPs out of Global Core.")
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(DesignTokens.Colors.statusError)
                    } else if summary.isNearToolCeiling {
                        Text("Approaching the 100-tool ceiling. Keep workspace MCP sets lean.")
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(DesignTokens.Colors.statusWarning)
                    }
                }

                Divider()

                // Metrics strip
                HStack(spacing: DesignTokens.Spacing.sm) {
                    dietMetricTile(
                        title: "Antigravity Startup",
                        value: "~\(summary.formattedAntigravityTokens) tok",
                        detail: "\(summary.activeMCPCount) MCP · \(summary.activeSkillCount) Sk · \(summary.activePluginCount) Pl"
                    )

                    dietMetricTile(
                        title: "Claude Code Startup",
                        value: "~\(summary.formattedClaudeTokens) tok",
                        detail: summary.isClaudeToolSearchDeferred
                            ? "Deferred Tool Search active (eager ~\(summary.formattedClaudeEagerTokens))"
                            : "Eager schema loading (<10k threshold)"
                    )

                    dietMetricTile(
                        title: "Dormant (30d)",
                        value: scanned ? "\(visibleTotalDormant)" : "—",
                        detail: scanned
                            ? "0 calls across \(state.contextUsage.scannedSessionsCount) sessions"
                            : "Waiting for session usage scan (0 sessions indexed)",
                        accent: visibleTotalDormant > 0 ? DesignTokens.Colors.statusWarning : nil
                    )
                }

                // 1-Click Dormant Pruning Actions (guarded on scannedSessionsCount > 0)
                if scanned && (visibleProjectDormant > 0 || dormantGlobalCount > 0 || visibleTotalDormant > 0) {
                    Divider()
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Text("Dormant breakdown: \(summary.dormantGlobalMCPIds.count + summary.dormantProjectMCPIds.count) MCP · \(summary.dormantGlobalSkillIds.count + summary.dormantProjectSkillIds.count) Skills · \(summary.dormantGlobalPluginIds.count + summary.dormantProjectPluginIds.count) Plugins")
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)

                        Spacer()

                        if let project = selectedContextProject, visibleProjectDormant > 0 {
                            Button {
                                state.disableDormantProjectResources(projectId: project.id)
                            } label: {
                                Label("Disable Project Dormant (\(visibleProjectDormant))", systemImage: "wand.and.stars")
                                    .font(DesignTokens.Typography.metaMedium)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .help("Disable dormant Project Scope resources in \(project.name)")
                        }

                        if dormantGlobalCount > 0 {
                            Button {
                                disableDormantGlobalResources()
                            } label: {
                                Label("Disable Global Dormant (\(dormantGlobalCount))", systemImage: "minus.circle")
                                    .font(DesignTokens.Typography.metaMedium)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Remove Global Core resources with 0 calls across all workspaces in 30d")
                        }
                    }
                }
            }
            .padding(DesignTokens.Spacing.sm)
            .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
        }
    }

    private func dietMetricTile(title: String, value: String, detail: String, accent: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            Text(title)
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)
            Text(value)
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(accent ?? Color.primary)
            Text(detail)
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(DesignTokens.inkTertiary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DesignTokens.Spacing.xs)
        .background(Color(nsColor: .underPageBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
    }

    private func disableDormantGlobalResources() {
        let dormant = Self.globallyDormantResourceIds(for: state)
        var disabledCount = 0
        var touchedMCP = false

        for mcpId in dormant.mcpIds where state.globalServerIds.contains(mcpId) {
            state.toggleGlobalServer(id: mcpId)
            disabledCount += 1
            touchedMCP = true
        }
        for skillId in dormant.skillIds where state.globalSkillIds.contains(skillId) {
            state.toggleGlobalSkill(id: skillId)
            disabledCount += 1
        }
        for pluginId in dormant.pluginIds where state.globalPluginIds.contains(pluginId) {
            if state.plugins.first(where: { $0.id == pluginId })?.hasMCP == true {
                touchedMCP = true
            }
            state.toggleGlobalPlugin(id: pluginId)
            disabledCount += 1
        }

        if disabledCount > 0 {
            state.showPopoverFeedback(
                message: "Disabled \(disabledCount) dormant global resource\(disabledCount == 1 ? "" : "s")",
                detail: touchedMCP
                    ? "Removed unused Global Core tools · start a new chat for MCP changes"
                    : "Removed unused Global Core tools (0 calls across all workspaces in 30d)",
                requiresChatReload: touchedMCP
            )
        }
    }

    // MARK: - 3. Proactive Guardrails

    private var proactiveGuardrailsSection: some View {
        let issues = state.guardrailIssues
        let driftIssues = state.driftIssues
        let criticalIssues = issues.filter { $0.severity == .critical }
        let warningIssues = issues.filter { $0.severity == .warning }
        let infoIssues = issues.filter { $0.severity == .info }

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Image(systemName: issues.isEmpty && driftIssues.isEmpty ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(
                            !criticalIssues.isEmpty
                                ? DesignTokens.Colors.statusError
                                : ((!issues.isEmpty || !driftIssues.isEmpty) ? DesignTokens.Colors.statusWarning : DesignTokens.Colors.statusSuccess)
                        )
                        .accessibilityHidden(true)

                    Text("Proactive Guardrails")
                        .font(DesignTokens.Typography.sectionTitle)
                        .foregroundStyle(Color.primary)

                    if !issues.isEmpty {
                        statusPill(
                            "\(issues.count) open",
                            color: !criticalIssues.isEmpty ? DesignTokens.Colors.statusError : DesignTokens.Colors.statusWarning,
                            background: !criticalIssues.isEmpty ? DesignTokens.Colors.statusErrorBg : DesignTokens.Colors.statusWarningBg
                        )
                    }

                    InfoPopoverButton(
                        title: "Proactive Guardrails",
                        summary: "Audits harness configs, OAuth tokens, hooks, symlinks, and permissions automatically so broken tools are caught early.",
                        points: [
                            InfoPopoverPoint(
                                icon: "wand.and.stars",
                                heading: "Safe Managed Auto-Fix",
                                detail: "Auto-Fix only updates safe managed config entries, permissions, or duplicate plugin MCPs — never your project source code."
                            ),
                            InfoPopoverPoint(
                                icon: "clock.arrow.2.circlepath",
                                heading: "Automatic Config Backups",
                                detail: "Snapshots are created before sync and remediation in ~/.gemini/manager-vault/backups/ so every change is reversible."
                            )
                        ],
                        reassuranceNote: "Non-destructive: checks requiring manual review only provide a safe Reveal in Finder shortcut.",
                        guideTab: .features,
                        helpText: "Learn how Proactive Guardrails and Auto-Fix work safely"
                    )

                    Spacer()

                    if !fixableGuardrails.isEmpty {
                        Button {
                            isFixingAllGuardrails = true
                            Task {
                                _ = await state.applyAllSafeGuardrailFixes()
                                isFixingAllGuardrails = false
                            }
                        } label: {
                            HStack(spacing: DesignTokens.Spacing.xxs) {
                                if isFixingAllGuardrails {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "wand.and.stars")
                                }
                                Text("Fix All Safe (\(fixableGuardrails.count))")
                                    .font(DesignTokens.Typography.metaMedium)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(isFixingAllGuardrails)
                        .help("Apply all safe non-destructive fixes with automatic backups")
                    }

                    Button {
                        Task {
                            await state.refreshGuardrails()
                            await state.refreshDiagnostics()
                        }
                    } label: {
                        HStack(spacing: DesignTokens.Spacing.xxs) {
                            if state.isScanningGuardrails {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text("Re-scan")
                                .font(DesignTokens.Typography.metaMedium)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(state.isScanningGuardrails)
                    .help("Re-scan OAuth tokens, hooks, file permissions, symlinks, stale projects, and duplicate MCPs")
                    .accessibilityLabel("Re-scan Guardrails")
                }

                Text("Automatic hygiene checks for duplicate plugin MCPs, broken hooks, expired OAuth tokens, and config drift.")
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if issues.isEmpty && driftIssues.isEmpty {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(DesignTokens.Colors.statusSuccess)
                        .accessibilityHidden(true)
                    Text("All clear — OAuth tokens, hooks, file permissions, symlinks, and harness configs passed all checks.")
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(Color.secondary)
                    Spacer()
                }
                .padding(DesignTokens.Spacing.sm)
                .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
            } else {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                    if !criticalIssues.isEmpty {
                        guardrailGroup(title: "Critical", severity: .critical, issues: criticalIssues)
                    }
                    if !warningIssues.isEmpty {
                        guardrailGroup(title: "Warnings", severity: .warning, issues: warningIssues)
                    }
                    if !infoIssues.isEmpty {
                        guardrailGroup(title: "Info", severity: .info, issues: infoIssues)
                    }
                    if !driftIssues.isEmpty {
                        driftSummaryCard(driftIssues)
                    }
                }
            }
        }
    }

    private func guardrailGroup(title: String, severity: GuardrailSeverity, issues: [GuardrailIssue]) -> some View {
        let color = severityColor(severity)
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Text("\(title) (\(issues.count))")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(color)
                Spacer()
            }
            .padding(.horizontal, DesignTokens.Spacing.xs)

            VStack(spacing: 2) {
                ForEach(issues) { issue in
                    guardrailIssueRow(issue)
                }
            }
            .padding(DesignTokens.Spacing.xxs)
            .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
        }
    }

    private func guardrailIssueRow(_ issue: GuardrailIssue) -> some View {
        let color = severityColor(issue.severity)
        let isFixing = fixingIssueIds.contains(issue.id)

        return HStack(alignment: .top, spacing: DesignTokens.Spacing.xs) {
            Image(systemName: issue.severity == .critical ? "xmark.octagon.fill" : (issue.severity == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
                .padding(.top, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Text(issue.title)
                        .font(DesignTokens.Typography.rowTitleCompact)
                        .foregroundStyle(Color.primary)

                    Text(issue.category.rawValue)
                        .font(DesignTokens.Typography.meta)
                        .foregroundStyle(color)
                        .padding(.horizontal, DesignTokens.Spacing.xs)
                        .padding(.vertical, 1)
                        .background(color.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                }

                Text(issue.detail)
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !issue.affectedPath.isEmpty {
                    Text(abbreviatePath(issue.affectedPath))
                        .font(DesignTokens.Typography.code)
                        .foregroundStyle(DesignTokens.inkTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: DesignTokens.Spacing.xs)

            if issue.fixKind != nil {
                Button {
                    fixingIssueIds.insert(issue.id)
                    Task {
                        _ = await state.applyGuardrailFix(issue)
                        fixingIssueIds.remove(issue.id)
                    }
                } label: {
                    if isFixing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text("Fix")
                            .font(DesignTokens.Typography.metaMedium)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isFixing || isFixingAllGuardrails)
                .help("Apply safe remediation for \(issue.title)")
                .accessibilityLabel("Fix \(issue.title)")
            } else if !issue.affectedPath.isEmpty {
                Button {
                    NSWorkspace.shared.selectFile(issue.affectedPath, inFileViewerRootedAtPath: "")
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Reveal affected file in Finder")
                .accessibilityLabel("Reveal \(issue.title) in Finder")
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.vertical, DesignTokens.Spacing.xs)
    }

    private func driftSummaryCard(_ driftIssues: [DriftIssue]) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.statusWarning)
                Text("Configuration Drift (\(driftIssues.count))")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(Color.primary)
                Spacer()
                Button("Sync All") {
                    state.syncAll()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(state.isSyncing)
                .help("Reconcile drifted harness configs with Master Vault")
            }

            ForEach(driftIssues.prefix(5)) { issue in
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Text(issue.target)
                        .font(DesignTokens.Typography.metaMonospaced)
                        .foregroundStyle(Color.primary)
                    Text(issue.detail)
                        .font(DesignTokens.Typography.meta)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                    Spacer()
                }
            }
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }

    // MARK: - 4. Recent Sync Activity

    private var recentSyncActivitySection: some View {
        let entries = Array(state.syncHistory.prefix(30))
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)

                    Text("Recent Sync Activity")
                        .font(DesignTokens.Typography.sectionTitle)
                        .foregroundStyle(Color.primary)

                    if !state.syncHistory.isEmpty {
                        Text("\(state.syncHistory.count)")
                            .font(DesignTokens.Typography.metaMonospaced)
                            .monospacedDigit()
                            .foregroundStyle(Color.secondary)
                    }

                    Spacer()

                    Button {
                        openPersistentLogFile()
                    } label: {
                        Label("Open Log File", systemImage: "doc.text")
                            .font(DesignTokens.Typography.metaMedium)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Reveal persistent agymg.log in Finder")
                    .accessibilityLabel("Open Log File")

                    Button(role: .destructive) {
                        showClearLogsConfirmation = true
                    } label: {
                        Label("Clear", systemImage: "trash")
                            .font(DesignTokens.Typography.metaMedium)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(state.syncHistory.isEmpty)
                    .help("Clear recent session sync history")
                    .accessibilityLabel("Clear sync activity")
                }

                Text("Live audit log of config writes across your Master Vault and workspaces.")
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if entries.isEmpty {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Image(systemName: "tray")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.secondary)
                        .accessibilityHidden(true)
                    Text("No sync events recorded in this session yet.")
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(Color.secondary)
                    Spacer()
                }
                .padding(DesignTokens.Spacing.sm)
                .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
            } else {
                LazyVStack(spacing: 2) {
                    ForEach(entries) { entry in
                        syncActivityRow(entry)
                    }
                }
                .padding(DesignTokens.Spacing.xxs)
                .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
            }
        }
    }

    private func syncActivityRow(_ entry: SyncLogEntry) -> some View {
        let isExpanded = expandedLogIds.contains(entry.id)
        let hasDetails = !(entry.details?.isEmpty ?? true)

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                guard hasDetails else { return }
                withAnimation(DesignTokens.snappySpring) {
                    if isExpanded {
                        expandedLogIds.remove(entry.id)
                    } else {
                        expandedLogIds.insert(entry.id)
                    }
                }
            } label: {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Image(systemName: entry.status.icon)
                        .font(.system(size: 12))
                        .foregroundStyle(entry.status.color)
                        .frame(width: 16)

                    Text(entry.formattedTimestamp)
                        .font(DesignTokens.Typography.metaMonospaced)
                        .monospacedDigit()
                        .foregroundStyle(DesignTokens.inkTertiary)

                    Text(entry.targetName)
                        .font(DesignTokens.Typography.rowTitleCompact)
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)

                    Text(entry.message)
                        .font(DesignTokens.Typography.meta)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: DesignTokens.Spacing.xs)

                    if let dur = entry.formattedDuration {
                        Text(dur)
                            .font(DesignTokens.Typography.metaMonospaced)
                            .monospacedDigit()
                            .foregroundStyle(DesignTokens.inkTertiary)
                    }

                    if hasDetails {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DesignTokens.inkTertiary)
                    }
                }
                .padding(.horizontal, DesignTokens.Spacing.sm)
                .padding(.vertical, DesignTokens.Spacing.xs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded, let details = entry.details, !details.isEmpty {
                Text(details)
                    .font(DesignTokens.Typography.code)
                    .foregroundStyle(Color.secondary)
                    .padding(DesignTokens.Spacing.xs)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(nsColor: .underPageBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                    .padding(.horizontal, DesignTokens.Spacing.sm)
                    .padding(.bottom, DesignTokens.Spacing.xs)
            }
        }
    }

    // MARK: - Helpers

    private func statusPill(_ title: String, color: Color, background: Color) -> some View {
        Text(title)
            .font(DesignTokens.Typography.metaMedium)
            .foregroundStyle(color)
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .padding(.vertical, 2)
            .background(background)
            .clipShape(Capsule())
    }

    private func severityColor(_ severity: GuardrailSeverity) -> Color {
        switch severity {
        case .critical: return DesignTokens.Colors.statusError
        case .warning: return DesignTokens.Colors.statusWarning
        case .info: return Color.accentColor
        }
    }

    private func abbreviatePath(_ rawPath: String) -> String {
        MCPServerDefinition.abbreviatingHome(rawPath)
    }

    private func openPersistentLogFile() {
        let logURL = PathConstants.vaultLogFile
        if FileManager.default.fileExists(atPath: logURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([logURL])
        } else {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: PathConstants.vaultDirectory.path)
        }
    }
}
