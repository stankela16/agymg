import SwiftUI

/// Redesigned Project Workspace view:
/// Slim 1-line header + compact collapsible context & recommendation strips + segmented switcher
/// so high-density resource toggles appear immediately above the fold.
public struct ProjectDetailView: View {
    @Bindable var state: AppState
    let projectId: String
    private let initialProject: ProjectProfile
    @Binding var deletionTarget: DeletionTarget?
    @Binding var editingSkill: SkillDefinition?
    @Binding var editingServer: MCPServerDefinition?
    @State private var selectedTab: Int = 0

    public init(
        state: AppState,
        project: ProjectProfile,
        deletionTarget: Binding<DeletionTarget?>,
        editingSkill: Binding<SkillDefinition?>,
        editingServer: Binding<MCPServerDefinition?> = .constant(nil)
    ) {
        self.state = state
        self.projectId = project.id
        self.initialProject = project
        self._deletionTarget = deletionTarget
        self._editingSkill = editingSkill
        self._editingServer = editingServer
    }

    private var project: ProjectProfile {
        state.projects.first(where: { $0.id == projectId }) ?? initialProject
    }

    public static func shouldShowWorkspaceInspectorTip(
        project: ProjectProfile,
        safetyAudit: ProjectSafetyAudit?,
        store: GuidanceStore = .shared
    ) -> Bool {
        guard !store.rememberedInspectorOpen, store.isTipVisible(.workspaceInspector) else {
            return false
        }
        let hasEnabledResources = !project.enabledMCPServerIds.isEmpty
            || !project.enabledSkillIds.isEmpty
            || !project.enabledPluginIds.isEmpty
        let hasAuditWarning = safetyAudit?.overallStatus == .warning
            || safetyAudit?.overallStatus == .failed
        return hasEnabledResources || hasAuditWarning
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
                ProjectHeaderView(state: state, project: project)

                ProjectContextAuditStrip(state: state, project: project)

                if Self.shouldShowWorkspaceInspectorTip(
                    project: project,
                    safetyAudit: state.projectSafetyAudits[project.id]
                ) {
                    InlineGuidanceTipStrip(
                        icon: "sidebar.right",
                        message: "Open the right Inspector (⌥⌘I) to see exact Antigravity, Claude Code, and OpenCode config files written for this workspace and run Git safety audits.",
                        actionLabel: "Show Inspector",
                        onAction: {
                            if !GuidanceStore.shared.rememberedInspectorOpen {
                                WindowRouter.shared.requestToggleInspector()
                            }
                            GuidanceStore.shared.dismissTip(.workspaceInspector)
                        },
                        onDismiss: {
                            GuidanceStore.shared.dismissTip(.workspaceInspector)
                        }
                    )
                }

                ProjectRecommendationsCard(
                    state: state,
                    projectId: project.id,
                    initiallyExpanded: false
                )

                ProjectStatsBar(
                    state: state,
                    project: project,
                    selectedTab: $selectedTab
                )
                .padding(.top, DesignTokens.Spacing.xxs)

                Group {
                    switch selectedTab {
                    case 0:
                        ProjectServersTab(
                            state: state,
                            projectId: project.id,
                            deletionTarget: $deletionTarget,
                            editingServer: $editingServer
                        )
                    case 1:
                        ProjectSkillsTab(
                            state: state,
                            projectId: project.id,
                            deletionTarget: $deletionTarget,
                            editingSkill: $editingSkill
                        )
                    default:
                        ProjectPluginsTab(
                            state: state,
                            projectId: project.id,
                            deletionTarget: $deletionTarget
                        )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(DesignTokens.Spacing.md)
        }
        .background(DesignTokens.windowBackground)
        .onAppear {
            if let tab = state.requestedProjectTab {
                selectedTab = tab
                state.requestedProjectTab = nil
            }
        }
        .onChange(of: state.requestedProjectTab) { _, newTab in
            if let tab = newTab {
                selectedTab = tab
                state.requestedProjectTab = nil
            }
        }
    }
}
