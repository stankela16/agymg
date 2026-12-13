import SwiftUI
import AppKit

/// Compact, zero-noise ambient strip rendered at the top of the MenuBar Popover
/// ONLY when live agent sessions, actionable guardrail issues, or a vault load warning exist.
public struct MenuBarPulseStrip: View {
    @Bindable var state: AppState
    @State private var isExpandedPulses: Bool = false
    @State private var isApplyingFixes: Bool = false
    @State private var isPulsingAttention: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let defaultVisiblePulseLimit = 2

    public init(state: AppState) {
        self.state = state
    }

    // MARK: - Pure State Queries (Zero I/O)

    public static func actionableGuardrailIssues(in state: AppState) -> [GuardrailIssue] {
        state.guardrailIssues.filter {
            $0.severity == .critical || $0.severity == .warning || $0.fixKind != nil
        }
    }

    public static func hasContent(for state: AppState) -> Bool {
        !state.activePulses.isEmpty
            || !actionableGuardrailIssues(in: state).isEmpty
            || state.vaultLoadWarning != nil
    }

    public static func estimatedHeight(for state: AppState) -> CGFloat {
        guard hasContent(for: state) else { return 0 }
        var total: CGFloat = 0
        var sections = 0

        if !state.activePulses.isEmpty {
            let visibleCount = min(state.activePulses.count, defaultVisiblePulseLimit)
            total += CGFloat(visibleCount) * 32
            if state.activePulses.count > defaultVisiblePulseLimit {
                total += 24
            }
            sections += 1
        }
        if !actionableGuardrailIssues(in: state).isEmpty {
            total += 32
            sections += 1
        }
        if state.vaultLoadWarning != nil {
            total += 32
            sections += 1
        }
        if sections > 1 {
            total += CGFloat(sections - 1) * DesignTokens.Spacing.xxs
        }
        return total + DesignTokens.Spacing.xs
    }

    private var sortedPulses: [AgentSessionPulse] {
        state.activePulses.sorted { lhs, rhs in
            if lhs.status.sortPriority != rhs.status.sortPriority {
                return lhs.status.sortPriority < rhs.status.sortPriority
            }
            if lhs.lastActivity != rhs.lastActivity {
                return lhs.lastActivity > rhs.lastActivity
            }
            return lhs.id < rhs.id
        }
    }

    private var actionableIssues: [GuardrailIssue] {
        Self.actionableGuardrailIssues(in: state)
    }

    private var safeFixableCount: Int {
        state.guardrailIssues.filter { $0.fixKind != nil }.count
    }

    private var hasCriticalIssue: Bool {
        actionableIssues.contains { $0.severity == .critical }
    }

    private var hasWaitingPulse: Bool {
        sortedPulses.contains { $0.status == .waitingForApproval }
    }

    public var body: some View {
        let pulses = sortedPulses
        let issues = actionableIssues
        let warning = state.vaultLoadWarning

        if !pulses.isEmpty || !issues.isEmpty || warning != nil {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                if let warning {
                    vaultWarningBar(warning)
                }

                if !pulses.isEmpty {
                    pulsesSection(pulses)
                }

                if !issues.isEmpty {
                    guardrailBar(issues: issues)
                }
            }
            .onAppear {
                updateAttentionPulseAnimation()
            }
            .onChange(of: hasWaitingPulse) { _, _ in
                updateAttentionPulseAnimation()
            }
        }
    }

    private func updateAttentionPulseAnimation() {
        guard !PathConstants.isRunningUnderTests, !reduceMotion, hasWaitingPulse else {
            isPulsingAttention = false
            return
        }
        withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
            isPulsingAttention = true
        }
    }

    // MARK: - Live Agent Pulses

    private func pulsesSection(_ pulses: [AgentSessionPulse]) -> some View {
        let visible = isExpandedPulses ? pulses : Array(pulses.prefix(Self.defaultVisiblePulseLimit))
        let overflowCount = max(0, pulses.count - Self.defaultVisiblePulseLimit)

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            ForEach(visible) { pulse in
                pulseRow(pulse)
            }

            if overflowCount > 0 {
                HStack {
                    Button {
                        withAnimation(DesignTokens.snappySpring) {
                            isExpandedPulses.toggle()
                        }
                    } label: {
                        Text(isExpandedPulses ? "Show fewer sessions" : "+\(overflowCount) more")
                            .font(DesignTokens.Typography.metaMedium)
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, DesignTokens.Spacing.xs)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(isExpandedPulses
                        ? "Collapse active agent sessions to top 2"
                        : "Show \(overflowCount) additional active agent session\(overflowCount == 1 ? "" : "s")")
                    .accessibilityLabel(isExpandedPulses ? "Show fewer agent sessions" : "Show \(overflowCount) more agent sessions")

                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func pulseRow(_ pulse: AgentSessionPulse) -> some View {
        let isWaiting = pulse.status == .waitingForApproval
        let accentColor = pulseStatusColor(pulse.status)
        let rowBg = isWaiting
            ? Color(nsColor: .systemOrange).opacity(0.10)
            : Color(nsColor: .controlBackgroundColor)
        let borderColor = isWaiting
            ? Color(nsColor: .systemOrange).opacity(0.32)
            : Color(nsColor: .separatorColor).opacity(0.75)

        return HStack(spacing: DesignTokens.Spacing.xs) {
            ZStack {
                if isWaiting {
                    Circle()
                        .fill(accentColor.opacity(isPulsingAttention ? 0.35 : 0.14))
                        .frame(width: 12, height: 12)
                }
                Circle()
                    .fill(accentColor)
                    .frame(width: DesignTokens.Dimensions.statusDotSize, height: DesignTokens.Dimensions.statusDotSize)
            }
            .frame(width: 12, height: 12)
            .accessibilityHidden(true)

            Text(shortHarnessTag(pulse.harness))
                .font(DesignTokens.Typography.metaMonospaced)
                .foregroundStyle(isWaiting ? Color(nsColor: .systemOrange) : Color.secondary)
                .padding(.horizontal, DesignTokens.Spacing.xxs)
                .padding(.vertical, 2)
                .background(
                    isWaiting
                        ? Color(nsColor: .systemOrange).opacity(0.14)
                        : Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
                )
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                .fixedSize()

            Text(pulse.projectName)
                .font(DesignTokens.Typography.rowTitleCompact)
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: DesignTokens.Spacing.xxs)

            if let pct = pulse.estimatedContextPercent {
                Text("\(pct)%")
                    .font(DesignTokens.Typography.metaMonospaced)
                    .monospacedDigit()
                    .foregroundStyle(contextPercentColor(pct))
                    .fixedSize()
                    .help("Estimated session context utilization: \(pct)%")
            }

            Button {
                _ = state.focusAgentPulse(pulse)
                WindowRouter.dismissPopover()
            } label: {
                Text("Focus")
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(isWaiting ? Color.white : Color.accentColor)
                    .padding(.horizontal, DesignTokens.Spacing.xs)
                    .padding(.vertical, 2)
                    .background(
                        isWaiting
                            ? Color(nsColor: .systemOrange)
                            : Color.accentColor.opacity(0.12)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Focus \(pulse.harness.displayName) session for \(pulse.projectName)")
            .accessibilityLabel("Focus \(pulse.harness.displayName) in \(pulse.projectName)")
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, DesignTokens.Spacing.xxs)
        .frame(minHeight: 30)
        .background(rowBg)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                .strokeBorder(borderColor, lineWidth: DesignTokens.borderHairline)
        )
        .help("\(pulse.harness.displayName) · \(pulse.status.rawValue) — \(pulse.lastActionSummary)")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(pulse.harness.displayName) \(pulse.status.rawValue) in \(pulse.projectName)")
    }

    private func shortHarnessTag(_ harness: AgentHarness) -> String {
        switch harness {
        case .antigravity: return "Agy"
        case .claudeCode: return "Claude"
        case .openCode: return "OpenCode"
        }
    }

    private func pulseStatusColor(_ status: AgentPulseStatus) -> Color {
        switch status {
        case .waitingForApproval: return Color(nsColor: .systemOrange)
        case .running: return Color(nsColor: .systemGreen)
        case .completed: return Color(nsColor: .systemGreen).opacity(0.55)
        case .idle: return Color(nsColor: .tertiaryLabelColor)
        }
    }

    private func contextPercentColor(_ percent: Int) -> Color {
        if percent >= 90 { return Color(nsColor: .systemRed) }
        if percent >= 75 { return Color(nsColor: .systemOrange) }
        return Color.secondary
    }

    // MARK: - Guardrail Health Strip

    private func guardrailBar(issues: [GuardrailIssue]) -> some View {
        let count = issues.count
        let accent: Color = hasCriticalIssue ? Color(nsColor: .systemRed) : Color(nsColor: .systemOrange)
        let bg: Color = hasCriticalIssue ? DesignTokens.Colors.statusErrorBg : DesignTokens.Colors.statusWarningBg
        let summaryTooltip = issues.prefix(3).map { "\($0.category.rawValue): \($0.title)" }.joined(separator: "\n")

        return HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: hasCriticalIssue ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accent)
                .accessibilityHidden(true)

            Text("\(count) health \(count == 1 ? "issue" : "issues")")
                .font(DesignTokens.Typography.metaMedium)
                .foregroundStyle(Color.primary)
                .lineLimit(1)

            Spacer(minLength: DesignTokens.Spacing.xxs)

            if safeFixableCount > 0 {
                Button {
                    guard !isApplyingFixes else { return }
                    isApplyingFixes = true
                    Task { @MainActor in
                        _ = await state.applyAllSafeGuardrailFixes()
                        isApplyingFixes = false
                    }
                } label: {
                    HStack(spacing: DesignTokens.Spacing.xxs) {
                        if isApplyingFixes {
                            ProgressView()
                                .controlSize(.mini)
                        }
                        Text("Fix Safe")
                            .font(DesignTokens.Typography.metaMedium)
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, DesignTokens.Spacing.xs)
                    .padding(.vertical, 2)
                    .background(accent)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isApplyingFixes)
                .fixedSize()
                .help("Apply \(safeFixableCount) safe automatic fix\(safeFixableCount == 1 ? "" : "es")")
                .accessibilityLabel("Fix \(safeFixableCount) safe health issues")
            }

            Button {
                state.navigationSelection = .health
                WindowRouter.triggerOpen()
            } label: {
                Text("Open Health")
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, DesignTokens.Spacing.xs)
                    .padding(.vertical, 2)
                    .background(Color(nsColor: .controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: DesignTokens.borderHairline)
                    )
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Inspect all health guardrail issues in Control Center")
            .accessibilityLabel("Open Health Diagnostics")
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, DesignTokens.Spacing.xxs)
        .frame(minHeight: 30)
        .background(bg)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                .strokeBorder(accent.opacity(0.28), lineWidth: DesignTokens.borderHairline)
        )
        .help(summaryTooltip)
    }

    // MARK: - Vault Integrity Warning Bar

    private func vaultWarningBar(_ warning: String) -> some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(nsColor: .systemRed))
                .accessibilityHidden(true)

            Text(warning)
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: DesignTokens.Spacing.xxs)

            Button {
                state.navigationSelection = .health
                WindowRouter.triggerOpen()
            } label: {
                Text("Health")
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Open Health diagnostics to review vault warning")
            .accessibilityLabel("Open Health for Vault warning")

            Button {
                Task { @MainActor in
                    await state.dismissVaultLoadWarning()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("Dismiss vault warning")
            .accessibilityLabel("Dismiss vault load warning")
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, DesignTokens.Spacing.xxs)
        .frame(minHeight: 30)
        .background(DesignTokens.Colors.statusErrorBg)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                .strokeBorder(Color(nsColor: .systemRed).opacity(0.28), lineWidth: DesignTokens.borderHairline)
        )
        .help(warning)
    }
}
