import Foundation

extension AppState {
    // MARK: - Permanent Deletion
    public func deleteServer(id: String) async {
        cancelAllSyncTasksForMutation()
        markLocalWrite()
        servers.removeAll { $0.id == id }
        globalServerIds.remove(id)
        for i in 0..<projects.count {
            projects[i].enabledMCPServerIds.remove(id)
        }

        try? await syncEngine.purgeServerCompletely(id: id, allProjects: projects)
        await vaultService.deleteServer(id: id)
        await vaultService.saveGlobalSelection(GlobalSelection(
            enabledMCPServerIds: globalServerIds,
            enabledSkillIds: globalSkillIds,
            enabledPluginIds: globalPluginIds
        ))
        await vaultService.saveProjects(projects)
        markLocalWrite()
        statusMessage = "Uninstalled MCP server \(id)"
    }

    public func deleteSkill(id: String) async {
        cancelAllSyncTasksForMutation()
        markLocalWrite()
        invalidateSkillPreview(id: id)
        skills.removeAll { $0.id == id }
        globalSkillIds.remove(id)
        for i in 0..<projects.count {
            projects[i].enabledSkillIds.remove(id)
        }

        await syncEngine.purgeSkillCompletely(id: id, allProjects: projects)
        await vaultService.deleteSkill(id: id)
        await vaultService.saveGlobalSelection(GlobalSelection(
            enabledMCPServerIds: globalServerIds,
            enabledSkillIds: globalSkillIds,
            enabledPluginIds: globalPluginIds
        ))
        await vaultService.saveProjects(projects)
        markLocalWrite()
        statusMessage = "Uninstalled skill \(id)"
    }

    public func deletePlugin(id: String) async {
        cancelAllSyncTasksForMutation()
        markLocalWrite()
        let remainingPlugins = plugins.filter { $0.id != id }
        var remainingBundled = cachedBundledMCPEntries
        remainingBundled.removeValue(forKey: id)
        applyScannedPlugins(remainingPlugins, bundledEntries: remainingBundled)

        globalPluginIds.remove(id)
        for i in 0..<projects.count {
            projects[i].enabledPluginIds.remove(id)
        }

        await syncEngine.purgePluginCompletely(id: id, allProjects: projects)
        await vaultService.deletePlugin(id: id)
        await vaultService.saveGlobalSelection(GlobalSelection(
            enabledMCPServerIds: globalServerIds,
            enabledSkillIds: globalSkillIds,
            enabledPluginIds: globalPluginIds
        ))
        await vaultService.saveProjects(projects)
        markLocalWrite()
        statusMessage = "Uninstalled plugin \(id)"
    }

    public func removeProject(id: String) async {
        cancelAllSyncTasksForMutation()
        markLocalWrite()
        projects.removeAll { $0.id == id }
        projectMutationVersions.removeValue(forKey: id)
        projectLocalSkills.removeValue(forKey: id)
        projectSafetyAudits.removeValue(forKey: id)
        projectRecommendations.removeValue(forKey: id)
        projectStackLabels.removeValue(forKey: id)
        await vaultService.saveProjects(projects)
        markLocalWrite()
        if selectedProjectId == id {
            selectedProjectId = projects.first?.id
            if let first = projects.first {
                navigationSelection = .project(first.id)
            } else {
                navigationSelection = .masterVault
            }
        }
        statusMessage = "Removed project from manager"
    }
}
