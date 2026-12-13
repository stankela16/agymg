import SwiftUI
import AppKit

public struct ControlCenterView: View {
    @Bindable var state: AppState
    @State private var deletionTarget: DeletionTarget? = nil
    @State private var editingSkill: SkillDefinition? = nil
    @State private var editingServer: MCPServerDefinition? = nil
    @State private var isNewSkillPresented: Bool = false
    @State private var inspectedResource: InspectedLibraryResource? = nil
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var isInspectorPresented: Bool = false
    @State private var isOnboardingBannerDismissed: Bool = false
    @State private var suggestedProjectsFolderURL: URL? = nil
    @State private var suggestedProjectsFolderLabel: String = "~/Developer"

    public init(state: AppState) {
        self.state = state
    }

    private var effectiveSelection: NavigationSection {
        if state.navigationSelection == .masterVault {
            if state.activeWorkspaceSource != nil,
               let activeId = state.selectedProjectId,
               state.projects.contains(where: { $0.id == activeId }) {
                return .project(activeId)
            }
            return .libraryMCPs
        }
        return state.navigationSelection
    }

    public var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            ControlCenterSidebar(state: state, selection: selectionBinding)
        } detail: {
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    if !state.isProjectsFolderAuthorized && !isOnboardingBannerDismissed {
                        nonBlockingOnboardingBanner
                    }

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
        .sheet(isPresented: $isNewSkillPresented) {
            NewSkillSheet(state: state) { created in
                editingSkill = created
            }
        }
        .sheet(isPresented: Bindable(WindowRouter.shared).isOmniImportPresented) {
            OmniImportSheet(
                state: state,
                initialTargetProjectId: activeProjectIdForOmniImport
            )
        }
        .alert(item: $deletionTarget) { target in
            deletionAlert(for: target)
        }
        .task {
            await resolveSuggestedProjectsFolder()
        }
        .onAppear {
            normalizeLegacyLandingSelection()
            consumeRequestedSkillToEdit()
        }
        .onChange(of: state.requestedSkillToEdit) { _, _ in
            consumeRequestedSkillToEdit()
        }
        .onChange(of: WindowRouter.shared.toggleInspectorToken) { _, _ in
            withAnimation(DesignTokens.snappySpring) {
                isInspectorPresented.toggle()
            }
        }
    }

    // MARK: - Non-Blocking Onboarding Banner

    private var nonBlockingOnboardingBanner: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)

            Text("Connect \(suggestedProjectsFolderLabel) to auto-sync your repositories")
                .font(DesignTokens.Typography.rowTitleCompact)
                .foregroundStyle(Color.primary)
                .lineLimit(1)

            Spacer(minLength: DesignTokens.Spacing.xs)

            Button {
                Task {
                    if let folderURL = suggestedProjectsFolderURL {
                        ProjectFolderAccessManager.shared.saveAuthorization(url: folderURL)
                        await state.applyAuthorizedDirectory(url: folderURL, updateAuthorizationState: true)
                    } else {
                        _ = await state.authorizeProjectsFolder()
                    }
                }
            } label: {
                Text("Connect")
                    .font(DesignTokens.Typography.metaMedium)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(state.isAuthorizingFolder)
            .help("Connect \(suggestedProjectsFolderLabel) for automatic workspace discovery")
            .accessibilityLabel("Connect \(suggestedProjectsFolderLabel)")

            Button {
                Task {
                    _ = await state.authorizeProjectsFolder()
                }
            } label: {
                Text("Choose Folder…")
                    .font(DesignTokens.Typography.metaMedium)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(state.isAuthorizingFolder)
            .help("Choose a custom projects folder")
            .accessibilityLabel("Choose Projects Folder")

            Button {
                withAnimation(DesignTokens.snappySpring) {
                    isOnboardingBannerDismissed = true
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss banner for now")
            .accessibilityLabel("Dismiss projects folder banner")
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.xs)
        .background(Color.accentColor.opacity(0.08))
        .overlay(Divider().background(DesignTokens.separator), alignment: .bottom)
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

    private func normalizeLegacyLandingSelection() {
        if state.navigationSelection == .masterVault {
            if state.activeWorkspaceSource != nil,
               let activeId = state.selectedProjectId,
               state.projects.contains(where: { $0.id == activeId }) {
                state.navigationSelection = .project(activeId)
            } else {
                state.navigationSelection = .libraryMCPs
            }
        }
    }

    private func resolveSuggestedProjectsFolder() async {
        let resolved = await Task.detached(priority: .utility) { () -> (URL?, String) in
            let url = PathConstants.defaultProjectsDirectory
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
            let label = MCPServerDefinition.abbreviatingHome(url.path)
            return (exists ? url : nil, label.isEmpty ? "~/Developer" : label)
        }.value
        guard !Task.isCancelled else { return }
        suggestedProjectsFolderURL = resolved.0
        suggestedProjectsFolderLabel = resolved.1
    }

    private func consumeRequestedSkillToEdit() {
        if let requested = state.requestedSkillToEdit {
            editingSkill = requested
            state.requestedSkillToEdit = nil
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
