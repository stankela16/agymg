import SwiftUI
import AppKit

public struct ControlCenterView: View {
    @Bindable var state: AppState
    @State private var deletionTarget: DeletionTarget? = nil
    @State private var editingSkill: SkillDefinition? = nil
    @State private var editingServer: MCPServerDefinition? = nil
    @Environment(\.openSettings) private var openSettings
    @State private var isNewSkillPresented: Bool = false
    @State private var pendingSkillToEditAfterNewSheet: SkillDefinition? = nil
    @State private var pendingGuideActionAfterDismiss: FeatureGuideAction? = nil
    @State private var inspectedResource: InspectedLibraryResource? = nil
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var isInspectorPresented: Bool

    public init(state: AppState) {
        self.state = state
        self._isInspectorPresented = State(initialValue: GuidanceStore.shared.rememberedInspectorOpen)
    }

    /// Normalizes legacy v1 `NavigationSection` cases onto their active v2 sidebar tags so the
    /// sidebar highlight, foreground contrast, and detail view stay strictly synchronized.
    public static func normalizedSelection(
        for section: NavigationSection,
        state: AppState
    ) -> NavigationSection {
        switch section {
        case .masterVault:
            if state.activeWorkspaceSource != nil,
               let activeId = state.selectedProjectId,
               state.projects.contains(where: { $0.id == activeId }) {
                return .project(activeId)
            }
            return .libraryMCPs
        case .globalCore:
            return .libraryMCPs
        case .systemBuiltins:
            return .librarySkills
        case .plugins:
            return .libraryPlugins
        case .syncLogs:
            return .health
        default:
            return section
        }
    }

    private var effectiveSelection: NavigationSection {
        Self.normalizedSelection(for: state.navigationSelection, state: state)
    }

    public var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            ControlCenterSidebar(state: state, selection: selectionBinding)
        } detail: {
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    ProjectsFolderSetupBanner(state: state)

                    detailContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if let feedback = state.popoverFeedback {
                    feedbackToastBanner(feedback)
                        .padding(DesignTokens.Spacing.md)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(DesignTokens.snappySpring, value: state.popoverFeedback)
            .background(DesignTokens.windowBackground)
            .navigationTitle(navigationTitle)
            .toolbar {
                ControlCenterToolbar(state: state, isInspectorPresented: $isInspectorPresented)
            }
            .inspector(isPresented: $isInspectorPresented) {
                inspectorContent
                    .inspectorColumnWidth(min: 260, ideal: 290, max: 340)
            }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(
            minWidth: DesignTokens.Dimensions.windowMinWidth,
            minHeight: DesignTokens.Dimensions.windowMinHeight
        )
        .sheet(item: $editingSkill) { skill in
            SkillEditorSheet(skill: skill) { _ in state.reloadSkills(syncUpdatedSkillId: skill.id) }
        }
        .sheet(item: $editingServer) { server in
            EditMCPServerSheet(state: state, server: server.id.isEmpty ? nil : server)
        }
        .sheet(isPresented: $isNewSkillPresented, onDismiss: {
            if let created = pendingSkillToEditAfterNewSheet {
                pendingSkillToEditAfterNewSheet = nil
                editingSkill = created
            }
        }) {
            NewSkillSheet(state: state) { created in
                pendingSkillToEditAfterNewSheet = created
            }
        }
        .sheet(isPresented: Bindable(WindowRouter.shared).isOmniImportPresented) {
            OmniImportSheet(
                state: state,
                initialTargetProjectId: activeProjectIdForOmniImport
            )
        }
        .sheet(isPresented: Bindable(WindowRouter.shared).isFeatureGuidePresented, onDismiss: {
            if let pendingAction = pendingGuideActionAfterDismiss {
                pendingGuideActionAfterDismiss = nil
                pendingAction.perform(
                    state: state,
                    onOpenInspector: {
                        withAnimation(DesignTokens.snappySpring) {
                            isInspectorPresented = true
                        }
                    },
                    onOpenSettings: {
                        if !PathConstants.isRunningUnderTests {
                            openSettings()
                        }
                    }
                )
            }
        }) {
            FeatureGuideSheet(
                state: state,
                initialTab: WindowRouter.shared.featureGuideInitialTab,
                onOpenInspector: {
                    withAnimation(DesignTokens.snappySpring) {
                        isInspectorPresented = true
                    }
                },
                onPerformAction: { action in
                    pendingGuideActionAfterDismiss = action
                }
            )
        }
        .alert(item: $deletionTarget) { target in
            deletionAlert(for: target)
        }
        .onAppear {
            normalizeLegacyLandingSelection()
            let rememberedOpen = GuidanceStore.shared.rememberedInspectorOpen
            if isInspectorPresented != rememberedOpen {
                isInspectorPresented = rememberedOpen
            }
            Self.markHealthMilestoneIfNeeded(for: state.navigationSelection, state: state)
            consumeRequestedSkillToEdit()
            consumePendingServerToEdit()
        }
        .onChange(of: isInspectorPresented) { _, newValue in
            Self.persistInspectorState(newValue)
        }
        .onChange(of: state.navigationSelection) { _, newSelection in
            Self.markHealthMilestoneIfNeeded(for: newSelection, state: state)
        }
        .onChange(of: state.requestedSkillToEdit) { _, _ in
            consumeRequestedSkillToEdit()
        }
        .onReceive(NotificationCenter.default.publisher(for: .agymgRequestEditServer)) { notification in
            if let server = PendingViewRequests.shared.consumeServerToEdit()
                ?? (notification.object as? MCPServerDefinition) {
                editingServer = server
            }
        }
        .onChange(of: WindowRouter.shared.toggleInspectorToken) { _, _ in
            withAnimation(DesignTokens.snappySpring) {
                isInspectorPresented.toggle()
            }
        }
    }

    // MARK: - Undo / Feedback Toast

    private func feedbackToastBanner(_ feedback: PopoverFeedback) -> some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Image(systemName: feedback.requiresChatReload ? "arrow.clockwise.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(feedback.requiresChatReload ? DesignTokens.Colors.statusWarning : DesignTokens.Colors.statusSuccess)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(feedback.message)
                    .font(DesignTokens.Typography.rowTitleCompact)
                    .foregroundStyle(Color.primary)
                Text(feedback.detail)
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
            }

            if feedback.undoAction != nil {
                Button("Undo") {
                    state.performPopoverUndo()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Restore resource in Global Core")
                .accessibilityLabel("Undo change")
            }

            Button {
                state.dismissPopoverFeedback()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss notification")
            .accessibilityLabel("Dismiss notification")
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.vertical, DesignTokens.Spacing.xs)
        .background(DesignTokens.Materials.popoverBackground)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: DesignTokens.borderStandard)
        )
        .shadow(color: DesignTokens.Colors.cardHoverShadow, radius: 8, y: 2)
    }

    // MARK: - Routing & Lifecycle Helpers

    @MainActor
    internal static func persistInspectorState(
        _ isOpen: Bool,
        store: GuidanceStore = .shared
    ) {
        guard store.rememberedInspectorOpen != isOpen else { return }
        store.rememberedInspectorOpen = isOpen
        if isOpen {
            store.markMilestone(.checkedHealthOrInspector)
        }
    }

    @MainActor
    internal static func markHealthMilestoneIfNeeded(
        for section: NavigationSection,
        state: AppState,
        store: GuidanceStore = .shared
    ) {
        if normalizedSelection(for: section, state: state) == .health {
            store.markMilestone(.checkedHealthOrInspector)
        }
    }

    private func normalizeLegacyLandingSelection() {
        let normalized = Self.normalizedSelection(for: state.navigationSelection, state: state)
        if state.navigationSelection != normalized {
            state.navigationSelection = normalized
        }
    }

    private func consumeRequestedSkillToEdit() {
        if let requested = state.requestedSkillToEdit {
            editingSkill = requested
            state.requestedSkillToEdit = nil
        }
    }

    private func consumePendingServerToEdit() {
        if let requested = PendingViewRequests.shared.consumeServerToEdit() {
            editingServer = requested
        }
    }

    private var activeProjectIdForOmniImport: String? {
        if case .project(let projectId) = effectiveSelection {
            return projectId
        }
        return nil
    }

    @ViewBuilder
    private var detailContent: some View {
        switch effectiveSelection {
        case .libraryMCPs, .masterVault, .globalCore:
            LibraryView(
                state: state,
                mode: .mcpServers,
                deletionTarget: $deletionTarget,
                editingSkill: $editingSkill,
                editingServer: $editingServer,
                isNewSkillPresented: $isNewSkillPresented,
                inspectedResource: $inspectedResource,
                isInspectorPresented: $isInspectorPresented
            )
        case .librarySkills, .systemBuiltins:
            LibraryView(
                state: state,
                mode: .skills,
                deletionTarget: $deletionTarget,
                editingSkill: $editingSkill,
                editingServer: $editingServer,
                isNewSkillPresented: $isNewSkillPresented,
                inspectedResource: $inspectedResource,
                isInspectorPresented: $isInspectorPresented
            )
        case .libraryPlugins, .plugins:
            LibraryView(
                state: state,
                mode: .plugins,
                deletionTarget: $deletionTarget,
                editingSkill: $editingSkill,
                editingServer: $editingServer,
                isNewSkillPresented: $isNewSkillPresented,
                inspectedResource: $inspectedResource,
                isInspectorPresented: $isInspectorPresented
            )
        case .health, .syncLogs:
            HealthAndActivityView(state: state)
        case .project(let projectId):
            if let project = state.projects.first(where: { $0.id == projectId }) {
                ProjectDetailView(
                    state: state,
                    project: project,
                    deletionTarget: $deletionTarget,
                    editingSkill: $editingSkill,
                    editingServer: $editingServer
                )
            } else {
                EmptyStateView.noProjectSelected
            }
        case .skillEditor:
            if let first = state.skills.first ?? state.builtinSkills.first {
                SkillEditorSheet(skill: first) { _ in state.reloadSkills(syncUpdatedSkillId: first.id) }
            } else {
                Text("No skills available to edit.")
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(Color.secondary)
            }
        case .settings:
            SettingsView(state: state)
        }
    }

    @ViewBuilder
    private var inspectorContent: some View {
        ScrollView {
            Group {
                if case .project(let projectId) = effectiveSelection,
                   let project = state.projects.first(where: { $0.id == projectId }) {
                    ProjectIsolationSidebarView(
                        project: project,
                        state: state,
                        onLinkSkillTap: { state.requestedProjectTab = 1 }
                    )
                } else {
                    MasterVaultInspectorView(
                        state: state,
                        inspectedResource: inspectedResource,
                        onEditServer: { server in editingServer = server },
                        onEditSkill: { skill in editingSkill = skill }
                    )
                }
            }
            .padding(DesignTokens.Spacing.sm)
        }
        .background(DesignTokens.panel)
    }

    private var navigationTitle: String {
        switch effectiveSelection {
        case .libraryMCPs, .masterVault, .globalCore:
            return "MCP Servers"
        case .librarySkills, .systemBuiltins:
            return "Skills"
        case .libraryPlugins, .plugins:
            return "Plugins"
        case .health, .syncLogs:
            return "Health & Activity"
        case .project(let id):
            return state.projects.first(where: { $0.id == id })?.name ?? "Workspace"
        case .skillEditor:
            return "Skill Editor"
        case .settings:
            return "Settings"
        }
    }

    private var selectionBinding: Binding<NavigationSection?> {
        Binding(
            get: { effectiveSelection },
            set: { if let val = $0 { state.navigationSelection = val } }
        )
    }

    private func deletionAlert(for target: DeletionTarget) -> Alert {
        Alert(
            title: Text("Uninstall \(target.typeTitle)?"),
            message: Text("Are you sure you want to permanently delete \"\(target.name)\" from your Mac? This removes all associated files, configurations, and project assignments."),
            primaryButton: .destructive(Text("Uninstall Permanently")) {
                Task {
                    switch target {
                    case .server(let s): await state.deleteServer(id: s.id)
                    case .skill(let s): await state.deleteSkill(id: s.id)
                    case .plugin(let p): await state.deletePlugin(id: p.id)
                    }
                }
            },
            secondaryButton: .cancel()
        )
    }
}
