import SwiftUI

/// Optional Project Inspector panel (`⌥⌘I`).
/// Replaces the static 3-step tutorial diagram with live Target Sync Status
/// (Antigravity / Claude Code / OpenCode), Git & Safety Audits, Linked Skills,
/// and the lazy `RuntimeManifestPreviewView`.
/// Keeps zero `@State` properties on the root view so headless `.body` benchmarks remain sub-millisecond.
public struct ProjectIsolationSidebarView: View {
    public let project: ProjectProfile
    public let state: AppState
    public let onLinkSkillTap: (() -> Void)?

    public init(project: ProjectProfile, state: AppState, onLinkSkillTap: (() -> Void)? = nil) {
        self.project = project
        self.state = state
        self.onLinkSkillTap = onLinkSkillTap
    }

    private var audit: ProjectSafetyAudit {
        state.safetyAudit(for: project)
    }

    public var body: some View {
        let currentAudit = audit
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            ProjectTargetSyncStatusCard(
                project: project,
                audit: currentAudit,
                lastSyncDate: state.lastSyncDate
            )
            gitSafetyAuditCard(audit: currentAudit)
            linkedSkillsCard
            ProjectManifestDisclosureCard(project: project, state: state)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: project.id) {
            await state.refreshSafetyAudit(for: project)
        }
        .task(id: state.lastSyncDate) {
            await state.refreshSafetyAudit(for: project)
        }
    }

    // MARK: - Git & Safety Audits

    private func canRemediateViaSync(audit: ProjectSafetyAudit) -> Bool {
        guard audit.pathCheck.status == .passed else { return false }
        if audit.manifestCheck.status != .passed || audit.symlinkCheck.status != .passed {
            return true
        }
        if !project.enabledMCPServerIds.isEmpty && audit.gitignoreCheck.status != .passed {
            return true
        }
        return false
    }

    private func gitSafetyAuditCard(audit: ProjectSafetyAudit) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(statusColor(for: audit.overallStatus))
                    .accessibilityHidden(true)
                Text("Git & Safety Audits")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(Color.primary)
                Spacer()
                statusBadge(for: audit.overallStatus)
            }

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                ForEach(audit.items) { item in
                    auditRow(item)
                }
            }

            if canRemediateViaSync(audit: audit) {
                Button {
                    state.syncProject(project)
                } label: {
                    Label("Sync & Protect", systemImage: "arrow.triangle.2.circlepath")
                        .font(DesignTokens.Typography.metaMedium)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, DesignTokens.Spacing.xxs)
                .help("Run project sync to reconcile manifests and git exclude protection")
            }
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }

    private func auditRow(_ item: ProjectSafetyAudit.AuditItem) -> some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.xs) {
            Image(systemName: icon(for: item.status))
                .font(.system(size: 11))
                .foregroundStyle(statusColor(for: item.status))
                .frame(width: 14, height: 14)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(Color.primary)
                Text(item.detail)
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .help(item.detail)
    }

    // MARK: - Linked Skills Summary

    private var linkedSkillsCard: some View {
        let sortedSkills = project.enabledSkillIds.sorted()
        let remainingCount = max(0, sortedSkills.count - 5)

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text("Scoped Skills (\(sortedSkills.count))")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(Color.primary)
                Spacer()
                Button("+ Link Skill") {
                    onLinkSkillTap?()
                }
                .buttonStyle(.plain)
                .font(DesignTokens.Typography.metaMedium)
                .foregroundStyle(Color.accentColor)
                .help("Open Skills tab for this workspace")
            }

            if sortedSkills.isEmpty {
                Text("No project-scoped skills enabled.")
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
            } else {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    ForEach(Array(sortedSkills.prefix(5)), id: \.self) { skillId in
                        HStack(spacing: DesignTokens.Spacing.xs) {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 6, height: 6)
                            Text(skillId)
                                .font(DesignTokens.Typography.code)
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)
                            Spacer()
                        }
                    }

                    if remainingCount > 0 {
                        Button("+\(remainingCount) more skill\(remainingCount == 1 ? "" : "s")…") {
                            onLinkSkillTap?()
                        }
                        .buttonStyle(.plain)
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(Color.accentColor)
                        .help("Show all \(sortedSkills.count) scoped skills")
                    }
                }
            }
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }

    // MARK: - Helpers

    private func statusBadge(for status: ProjectSafetyAudit.AuditStatus) -> some View {
        Text(status.title)
            .font(DesignTokens.Typography.metaMedium)
            .foregroundStyle(statusColor(for: status))
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .padding(.vertical, 2)
            .background(statusColor(for: status).opacity(0.12))
            .clipShape(Capsule())
    }

    private func statusColor(for status: ProjectSafetyAudit.AuditStatus) -> Color {
        switch status {
        case .passed: return DesignTokens.Colors.statusSuccess
        case .warning: return DesignTokens.Colors.statusWarning
        case .failed: return DesignTokens.Colors.statusError
        case .checking: return Color.secondary
        }
    }

    private func icon(for status: ProjectSafetyAudit.AuditStatus) -> String {
        switch status {
        case .passed: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .failed: return "xmark.circle.fill"
        case .checking: return "hourglass"
        }
    }
}

// MARK: - Isolated Stateful Subviews

private struct ProjectTargetSyncStatusCard: View {
    let project: ProjectProfile
    let audit: ProjectSafetyAudit
    let lastSyncDate: Date?

    @State private var isOpenCodeConfigPresent: Bool = false

    private var statusColorForAudit: Color {
        switch audit.overallStatus {
        case .passed: return DesignTokens.Colors.statusSuccess
        case .warning: return DesignTokens.Colors.statusWarning
        case .failed: return DesignTokens.Colors.statusError
        case .checking: return Color.secondary
        }
    }

    var body: some View {
        let agyHealthy = audit.manifestCheck.status == .passed && audit.symlinkCheck.status == .passed
        let hasScopedMCPs = !project.enabledMCPServerIds.isEmpty
        let hasScopedSkills = !project.enabledSkillIds.isEmpty
        let hasScopedPlugins = !project.enabledPluginIds.isEmpty

        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text("Target Sync Status")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(Color.primary)
                Spacer()
                Text(audit.overallStatus.title)
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(statusColorForAudit)
                    .padding(.horizontal, DesignTokens.Spacing.xs)
                    .padding(.vertical, 2)
                    .background(statusColorForAudit.opacity(0.12))
                    .clipShape(Capsule())
            }

            targetRow(
                name: "Antigravity",
                detail: hasScopedMCPs || hasScopedPlugins
                    ? ".agents/plugins/agy-manager + .agents/skills"
                    : ".agents/skills",
                isActive: agyHealthy,
                statusText: agyHealthy ? "Synced" : audit.overallStatus.title,
                statusColor: agyHealthy ? DesignTokens.Colors.statusSuccess : statusColorForAudit
            )

            targetRow(
                name: "Claude Code",
                detail: hasScopedMCPs || hasScopedSkills
                    ? "~/.claude.json + .claude/skills"
                    : "~/.claude.json",
                isActive: audit.pathCheck.status == .passed,
                statusText: audit.pathCheck.status == .passed ? "Synced" : "Pending",
                statusColor: audit.pathCheck.status == .passed ? DesignTokens.Colors.statusSuccess : DesignTokens.Colors.statusWarning
            )

            targetRow(
                name: "OpenCode",
                detail: isOpenCodeConfigPresent ? "opencode.json + .agents/skills" : "Not configured locally",
                isActive: isOpenCodeConfigPresent,
                statusText: isOpenCodeConfigPresent ? "Synced" : "Optional",
                statusColor: isOpenCodeConfigPresent ? DesignTokens.Colors.statusSuccess : Color.secondary
            )
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
        .task(id: project.id) {
            await refreshOpenCodePresence()
        }
        .task(id: lastSyncDate) {
            await refreshOpenCodePresence()
        }
    }

    private func refreshOpenCodePresence() async {
        let projectPath = project.path
        let globalOpenCodePath = PathConstants.openCodeConfigFile.path
        let exists = await Task.detached(priority: .utility) {
            let fm = FileManager.default
            let localOpenCode = URL(fileURLWithPath: projectPath).appendingPathComponent("opencode.json").path
            return fm.fileExists(atPath: localOpenCode) || fm.fileExists(atPath: globalOpenCodePath)
        }.value
        guard !Task.isCancelled else { return }
        isOpenCodeConfigPresent = exists
    }

    private func targetRow(
        name: String,
        detail: String,
        isActive: Bool,
        statusText: String,
        statusColor: Color
    ) -> some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Circle()
                .fill(statusColor)
                .frame(width: DesignTokens.Dimensions.statusDotSize, height: DesignTokens.Dimensions.statusDotSize)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(DesignTokens.Typography.rowTitleCompact)
                    .foregroundStyle(Color.primary)
                Text(detail)
                    .font(DesignTokens.Typography.code)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: DesignTokens.Spacing.xxs)

            Text(statusText)
                .font(DesignTokens.Typography.metaMedium)
                .foregroundStyle(isActive ? statusColor : Color.secondary)
        }
        .padding(.vertical, 2)
    }
}

private struct ProjectManifestDisclosureCard: View {
    let project: ProjectProfile
    let state: AppState

    @State private var isExpanded: Bool = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            RuntimeManifestPreviewView(project: project, state: state)
                .padding(.top, DesignTokens.Spacing.xs)
        } label: {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                Text("Runtime Manifest")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(Color.primary)
                Spacer()
                Text("\(project.enabledMCPServerIds.count) MCP")
                    .font(DesignTokens.Typography.metaMonospaced)
                    .foregroundStyle(Color.secondary)
            }
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }
}
