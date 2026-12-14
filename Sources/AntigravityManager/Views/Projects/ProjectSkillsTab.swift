import SwiftUI
import AppKit

public struct ProjectSkillsTab: View {
    @Bindable var state: AppState
    let projectId: String
    @Binding var deletionTarget: DeletionTarget?
    @Binding var editingSkill: SkillDefinition?
    @State private var searchText: String = ""
    @State private var selectedCategory: String = "All"

    public init(
        state: AppState,
        projectId: String,
        deletionTarget: Binding<DeletionTarget?>,
        editingSkill: Binding<SkillDefinition?>
    ) {
        self.state = state
        self.projectId = projectId
        self._deletionTarget = deletionTarget
        self._editingSkill = editingSkill
    }

    public init(
        state: AppState,
        project: ProjectProfile,
        deletionTarget: Binding<DeletionTarget?>,
        editingSkill: Binding<SkillDefinition?>
    ) {
        self.state = state
        self.projectId = project.id
        self._deletionTarget = deletionTarget
        self._editingSkill = editingSkill
    }

    private var project: ProjectProfile? {
        state.projects.first(where: { $0.id == projectId })
    }

    private var projectLocals: [SkillDefinition] {
        guard let project else { return [] }
        let vaultIds = Set(state.skills.map(\.id))
        return state.localSkills(for: project).filter { !vaultIds.contains($0.id) }
    }

    private func deriveCategoriesAndCounts(
        locals: [SkillDefinition],
        vaultSkills: [SkillDefinition]
    ) -> (categories: [String], counts: [String: Int]) {
        var counts: [String: Int] = [:]
        var total = 0
        for skill in locals {
            counts[skill.category, default: 0] += 1
            total += 1
        }
        for skill in vaultSkills {
            counts[skill.category, default: 0] += 1
            total += 1
        }
        counts["All"] = total
        let sortedDynamic = counts.keys.filter { $0 != "All" }.sorted()
        return (["All"] + sortedDynamic, counts)
    }

    private func filterList(
        _ list: [SkillDefinition],
        category: String,
        query: String
    ) -> [SkillDefinition] {
        if category == "All" && query.isEmpty {
            return list
        }
        return list.filter { skill in
            let matchesCategory = category == "All" || skill.category == category
            guard matchesCategory else { return false }
            if query.isEmpty { return true }
            return skill.name.localizedCaseInsensitiveContains(query)
                || skill.id.localizedCaseInsensitiveContains(query)
                || skill.description.localizedCaseInsensitiveContains(query)
        }
    }

    public var body: some View {
        let currentProject = project
        let allLocals = projectLocals
        let allVault = state.skills
        let category = selectedCategory
        let query = searchText
        let derived = deriveCategoriesAndCounts(locals: allLocals, vaultSkills: allVault)
        let locals = filterList(allLocals, category: category, query: query)
        let vault = filterList(allVault, category: category, query: query)
        let globalSkillIds = state.globalSkillIds
        let enabledProjectSkillIds = currentProject?.enabledSkillIds ?? []
        let projectName = currentProject?.name ?? "project"

        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            FilterChipsView(
                categories: derived.categories,
                counts: derived.counts,
                selectedCategory: $selectedCategory,
                searchText: $searchText,
                placeholder: "Filter skills…"
            )

            if locals.isEmpty && vault.isEmpty {
                emptyView(query: query)
                    .padding(.vertical, DesignTokens.Spacing.xl)
            } else {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
                    if !locals.isEmpty {
                        sectionHeader("Local in Repository", count: locals.count)
                        LazyVStack(spacing: 2) {
                            ForEach(locals) { skill in
                                localSkillRow(for: skill)
                            }
                        }
                        .padding(DesignTokens.Spacing.xxs)
                        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
                    }

                    sectionHeader("Master Vault Skills", count: vault.count)
                    if vault.isEmpty {
                        Text("No skills available in Master Vault.")
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(Color.secondary)
                            .padding(.vertical, DesignTokens.Spacing.sm)
                            .padding(.horizontal, DesignTokens.Spacing.xs)
                    } else {
                        LazyVStack(spacing: 2) {
                            ForEach(vault) { skill in
                                vaultSkillRow(
                                    for: skill,
                                    isGlobal: globalSkillIds.contains(skill.id),
                                    isProjectEnabled: enabledProjectSkillIds.contains(skill.id),
                                    projectName: projectName
                                )
                            }
                        }
                        .padding(DesignTokens.Spacing.xxs)
                        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
                    }
                }
                .padding(.vertical, DesignTokens.Spacing.xxs)
            }
        }
    }

    private func emptyView(query: String) -> some View {
        Group {
            if !query.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                ContentUnavailableView(
                    "No Skills",
                    systemImage: "sparkles",
                    description: Text("No local or Master Vault skills found.")
                )
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Text(title)
                .font(DesignTokens.Typography.sectionHeader)
                .foregroundStyle(Color.secondary)
            Text("\(count)")
                .font(DesignTokens.Typography.metaMonospaced)
                .monospacedDigit()
                .foregroundStyle(Color.secondary)
            Spacer()
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.top, DesignTokens.Spacing.xxs)
    }

    private func localSkillRow(for skill: SkillDefinition) -> some View {
        HighDensityRow(
            status: .projectLinked,
            title: skill.name,
            subtitle: skill.description.isEmpty ? skill.path : skill.description,
            transportBadge: skill.category,
            scope: .repoSkill,
            onEdit: {
                editingSkill = skill
            },
            onReveal: {
                NSWorkspace.shared.selectFile(skill.path, inFileViewerRootedAtPath: "")
            }
        )
    }

    private func vaultSkillRow(
        for skill: SkillDefinition,
        isGlobal: Bool,
        isProjectEnabled: Bool,
        projectName: String
    ) -> some View {
        let hasScanned = state.contextUsage.scannedSessionsCount > 0
        let stats = state.contextUsage.skillStats(for: skill.id)
        let callsHere = stats.calls(inProject: projectId)
        let footprint = state.contextUsage.skillFootprint(for: skill.id)
        let isActive = isGlobal || isProjectEnabled
        let isDormant = hasScanned && isActive && callsHere == 0

        let status: SemanticStatus = isGlobal ? .active : (isProjectEnabled ? .projectLinked : .inactive)
        let scope: HighDensityScopeBadge = isGlobal ? .global : (isProjectEnabled ? .project() : .vault)

        // Full ADR-0001 parity: Global switches are UNLOCKED with Undo + 1-click Move to Project-only.
        let toggleBinding = Binding<Bool>(
            get: {
                if state.globalSkillIds.contains(skill.id) {
                    return true
                }
                return state.projects.first(where: { $0.id == projectId })?.enabledSkillIds.contains(skill.id) ?? false
            },
            set: { newValue in
                if state.globalSkillIds.contains(skill.id) {
                    if !newValue {
                        state.disableGlobalSkillFromProject(id: skill.id)
                    }
                } else {
                    state.toggleProjectSkill(projectId: projectId, skillId: skill.id)
                }
            }
        )

        let toggleHelp: String = isGlobal
            ? "Enabled globally across all projects. Toggle off to disable in Global Core (with Undo), or click Global badge to move to Project-only."
            : (isProjectEnabled
                ? "Unlink \(skill.name) from \(projectName)"
                : "Enable \(skill.name) in \(projectName)")

        let demoteAction: (@MainActor () -> Void)? = isGlobal ? { @MainActor in
            state.demoteGlobalResourceToProjects(kind: .skill, id: skill.id, projectIds: [projectId])
        } : nil

        return HighDensityRow(
            status: status,
            title: skill.name,
            subtitle: skill.description.isEmpty ? skill.id : skill.description,
            transportBadge: skill.category,
            scope: scope,
            calls30d: hasScanned ? callsHere : nil,
            isDormant: isDormant,
            footprintTokens: footprint.antigravityStartupTokens > 0 ? footprint.antigravityStartupTokens : nil,
            isOn: toggleBinding,
            toggleHelp: toggleHelp,
            onEdit: {
                editingSkill = skill
            },
            onReveal: {
                NSWorkspace.shared.selectFile(skill.path, inFileViewerRootedAtPath: "")
            },
            onDemoteToProject: demoteAction,
            extraActions: [
                .delete {
                    deletionTarget = .skill(skill)
                }
            ]
        )
    }
}
