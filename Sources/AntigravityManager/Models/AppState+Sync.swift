import Foundation

extension AppState {
    // MARK: - Plugin-MCP Deduplication Helper

    /// Removes standalone MCP server IDs that duplicate an MCP bundled inside any plugin in `enabledPluginIds`.
    /// Uses the in-memory cached bundled MCP index (zero disk I/O on `@MainActor`).
    @discardableResult
    func deduplicateStandaloneMCPs(
        in serverIds: inout Set<String>,
        againstEnabledPlugins enabledPluginIds: Set<String>
    ) -> [String] {
        guard !serverIds.isEmpty, !enabledPluginIds.isEmpty else { return [] }
        let bundledIndex = cachedBundledMCPIndex(forEnabledPluginIds: enabledPluginIds)
        guard !bundledIndex.isEmpty else { return [] }
        let serverMap = Dictionary(uniqueKeysWithValues: servers.map { ($0.id, $0) })
        var removed: [String] = []
        for serverId in serverIds.sorted() {
            if bundledIndex.conflictingPluginId(for: serverId, server: serverMap[serverId]) != nil {
                serverIds.remove(serverId)
                removed.append(serverId)
            }
        }
        return removed
    }

    // MARK: - Global Toggles
    public func toggleGlobalServer(id: String) {
        let enabled: Bool
        if globalServerIds.contains(id) {
            globalServerIds.remove(id)
            enabled = false
        } else {
            let server = servers.first(where: { $0.id == id })
            let bundledIndex = cachedBundledMCPIndex(forEnabledPluginIds: globalPluginIds)
            if let ownerPlugin = bundledIndex.conflictingPluginId(for: id, server: server) {
                let pluginName = plugins.first(where: { $0.id == ownerPlugin })?.name ?? ownerPlugin
                showPopoverFeedback(
                    message: "Already provided by \(pluginName)",
                    detail: "Disable global plugin '\(ownerPlugin)' first to enable standalone MCP",
                    requiresChatReload: false
                )
                return
            }
            globalServerIds.insert(id)
            enabled = true
        }
        triggerSync(debounceNanoseconds: 250_000_000)
        let name = servers.first(where: { $0.id == id })?.name ?? id
        showPopoverFeedback(
            message: "Synced · \(name) \(enabled ? "enabled" : "disabled")",
            detail: "Start a new chat to load MCP changes",
            requiresChatReload: true
        )
    }

    public func toggleGlobalSkill(id: String) {
        let enabled: Bool
        if globalSkillIds.contains(id) {
            globalSkillIds.remove(id)
            enabled = false
        } else {
            globalSkillIds.insert(id)
            enabled = true
        }
        triggerSync(debounceNanoseconds: 250_000_000)
        let name = skills.first(where: { $0.id == id })?.name ?? id
        showPopoverFeedback(
            message: "Synced · \(name) \(enabled ? "enabled" : "disabled")",
            detail: "Active immediately — no chat restart needed",
            requiresChatReload: false
        )
    }

    public func toggleGlobalPlugin(id: String) {
        let enabled: Bool
        var replacedMCPs: [String] = []
        if globalPluginIds.contains(id) {
            globalPluginIds.remove(id)
            enabled = false
        } else {
            globalPluginIds.insert(id)
            enabled = true
            replacedMCPs = deduplicateStandaloneMCPs(in: &globalServerIds, againstEnabledPlugins: [id])
        }
        triggerSync(debounceNanoseconds: 250_000_000)
        let plugin = plugins.first(where: { $0.id == id })
        let name = plugin?.name ?? id
        let hasMCP = plugin?.hasMCP ?? false
        let detail: String
        if !replacedMCPs.isEmpty {
            detail = "Replaced duplicate standalone MCP: \(replacedMCPs.joined(separator: ", "))"
        } else {
            detail = hasMCP ? "Skills active now · new chat for MCPs" : "Active immediately — no chat restart needed"
        }
        showPopoverFeedback(
            message: "Synced · \(name) \(enabled ? "enabled" : "disabled")",
            detail: detail,
            requiresChatReload: hasMCP || !replacedMCPs.isEmpty
        )
    }

    // MARK: - Global Core Actions From Project Context

    public func disableGlobalServerFromProject(id: String) {
        guard globalServerIds.contains(id) else { return }
        globalServerIds.remove(id)
        triggerSync(debounceNanoseconds: 250_000_000)
        let name = servers.first(where: { $0.id == id })?.name ?? id
        showPopoverFeedback(
            message: "Disabled \(name) globally",
            detail: "Removed from Global Core · new chat to apply",
            requiresChatReload: true,
            undoAction: .reenableGlobalServer(id: id)
        )
    }

    public func disableGlobalSkillFromProject(id: String) {
        guard globalSkillIds.contains(id) else { return }
        globalSkillIds.remove(id)
        triggerSync(debounceNanoseconds: 250_000_000)
        let name = skills.first(where: { $0.id == id })?.name ?? id
        showPopoverFeedback(
            message: "Disabled \(name) globally",
            detail: "Removed from Global Core · active immediately",
            requiresChatReload: false,
            undoAction: .reenableGlobalSkill(id: id)
        )
    }

    public func disableGlobalPluginFromProject(id: String) {
        guard globalPluginIds.contains(id) else { return }
        globalPluginIds.remove(id)
        triggerSync(debounceNanoseconds: 250_000_000)
        let plugin = plugins.first(where: { $0.id == id })
        let name = plugin?.name ?? id
        let hasMCP = plugin?.hasMCP ?? false
        showPopoverFeedback(
            message: "Disabled \(name) globally",
            detail: hasMCP ? "Removed from Global Core · new chat for MCPs" : "Removed from Global Core",
            requiresChatReload: hasMCP,
            undoAction: .reenableGlobalPlugin(id: id)
        )
    }

    /// Demotes a Global Core resource into Project Scope for the specified projects only,
    /// enforcing plugin-MCP deduplication on each target project.
    public func demoteGlobalResourceToProjects(kind: ManagedResourceKind, id: String, projectIds: [String]) {
        let targetSet = Set(projectIds)
        switch kind {
        case .mcp:
            globalServerIds.remove(id)
        case .skill:
            globalSkillIds.remove(id)
        case .plugin:
            globalPluginIds.remove(id)
        }

        let targetServer = kind == .mcp ? servers.first(where: { $0.id == id }) : nil
        var affectedProjects: [ProjectProfile] = []
        for idx in projects.indices where targetSet.contains(projects[idx].id) {
            switch kind {
            case .mcp:
                let bundled = cachedBundledMCPIndex(forEnabledPluginIds: projects[idx].enabledPluginIds)
                if bundled.conflictingPluginId(for: id, server: targetServer) == nil {
                    projects[idx].enabledMCPServerIds.insert(id)
                }
            case .skill:
                projects[idx].enabledSkillIds.insert(id)
            case .plugin:
                projects[idx].enabledPluginIds.insert(id)
                _ = deduplicateStandaloneMCPs(
                    in: &projects[idx].enabledMCPServerIds,
                    againstEnabledPlugins: projects[idx].enabledPluginIds
                )
            }
            markProjectMutated(projects[idx].id)
            affectedProjects.append(projects[idx])
        }

        triggerSync(debounceNanoseconds: 200_000_000)
        for proj in affectedProjects {
            triggerProjectSync(project: proj, debounceNanoseconds: 250_000_000)
        }

        let displayName: String = {
            switch kind {
            case .mcp: return servers.first(where: { $0.id == id })?.name ?? id
            case .skill: return skills.first(where: { $0.id == id })?.name ?? id
            case .plugin: return plugins.first(where: { $0.id == id })?.name ?? id
            }
        }()

        let countLabel = affectedProjects.count == 1
            ? (affectedProjects.first?.name ?? "1 project")
            : "\(affectedProjects.count) projects"
        showPopoverFeedback(
            message: "Moved \(displayName) to \(countLabel)",
            detail: "Removed from Global Core · kept in Project Scope",
            requiresChatReload: kind == .mcp
        )
    }

    // MARK: - Project Toggles
    public func toggleProjectServer(projectId: String, serverId: String) {
        guard let index = projects.firstIndex(where: { $0.id == projectId }) else { return }
        let enabled: Bool
        if projects[index].enabledMCPServerIds.contains(serverId) {
            projects[index].enabledMCPServerIds.remove(serverId)
            enabled = false
        } else {
            let server = servers.first(where: { $0.id == serverId })
            let bundledIndex = cachedBundledMCPIndex(forEnabledPluginIds: projects[index].enabledPluginIds)
            if let ownerPlugin = bundledIndex.conflictingPluginId(for: serverId, server: server) {
                let pluginName = plugins.first(where: { $0.id == ownerPlugin })?.name ?? ownerPlugin
                showPopoverFeedback(
                    message: "Already provided by \(pluginName)",
                    detail: "Disable plugin '\(ownerPlugin)' first to enable standalone MCP",
                    requiresChatReload: false
                )
                return
            }
            projects[index].enabledMCPServerIds.insert(serverId)
            enabled = true
        }
        markProjectMutated(projectId)
        triggerProjectSync(project: projects[index], debounceNanoseconds: 250_000_000)
        let name = servers.first(where: { $0.id == serverId })?.name ?? serverId
        showPopoverFeedback(
            message: "Synced · \(name) \(enabled ? "enabled" : "disabled")",
            detail: "Start a new chat to load MCP changes",
            requiresChatReload: true
        )
    }

    public func toggleProjectSkill(projectId: String, skillId: String) {
        guard let index = projects.firstIndex(where: { $0.id == projectId }) else { return }
        let enabled: Bool
        if projects[index].enabledSkillIds.contains(skillId) {
            projects[index].enabledSkillIds.remove(skillId)
            enabled = false
        } else {
            projects[index].enabledSkillIds.insert(skillId)
            enabled = true
        }
        markProjectMutated(projectId)
        triggerProjectSync(project: projects[index], debounceNanoseconds: 250_000_000)
        let name = skills.first(where: { $0.id == skillId })?.name ?? skillId
        showPopoverFeedback(
            message: "Synced · \(name) \(enabled ? "enabled" : "disabled")",
            detail: "Active immediately — no chat restart needed",
            requiresChatReload: false
        )
    }

    public func toggleProjectPlugin(projectId: String, pluginId: String) {
        guard let index = projects.firstIndex(where: { $0.id == projectId }) else { return }
        let enabled: Bool
        var replacedMCPs: [String] = []
        if projects[index].enabledPluginIds.contains(pluginId) {
            projects[index].enabledPluginIds.remove(pluginId)
            enabled = false
        } else {
            projects[index].enabledPluginIds.insert(pluginId)
            enabled = true
            replacedMCPs = deduplicateStandaloneMCPs(
                in: &projects[index].enabledMCPServerIds,
                againstEnabledPlugins: [pluginId]
            )
        }
        markProjectMutated(projectId)
        triggerProjectSync(project: projects[index], debounceNanoseconds: 250_000_000)
        let plugin = plugins.first(where: { $0.id == pluginId })
        let name = plugin?.name ?? pluginId
        let hasMCP = plugin?.hasMCP ?? false
        let detail: String
        if !replacedMCPs.isEmpty {
            detail = "Replaced duplicate standalone MCP: \(replacedMCPs.joined(separator: ", "))"
        } else {
            detail = hasMCP ? "Skills active now · new chat for MCPs" : "Active immediately — no chat restart needed"
        }
        showPopoverFeedback(
            message: "Synced · \(name) \(enabled ? "enabled" : "disabled")",
            detail: detail,
            requiresChatReload: hasMCP || !replacedMCPs.isEmpty
        )
    }

    func triggerSync(debounceNanoseconds: UInt64 = 0) {
        lastLocalChangeDate = Date()
        syncDebounceTask?.cancel()
        let token = UUID()
        syncDebounceTaskToken = token
        syncDebounceTask = Task { [weak self] in
            defer {
                if self?.syncDebounceTaskToken == token {
                    self?.syncDebounceTask = nil
                    self?.syncDebounceTaskToken = nil
                }
            }
            if debounceNanoseconds > 0 {
                do {
                    try await Task.sleep(nanoseconds: debounceNanoseconds)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled, let self else { return }
            await self.performGlobalSync()
        }
    }

    func performGlobalSync() async {
        guard !Task.isCancelled else { return }
        let gen = self.deletionGeneration
        markLocalWrite()
        beginSyncOperation()
        defer { endSyncOperation() }

        let startTime = CFAbsoluteTimeGetCurrent()
        let curServers = self.servers
        let curGlobalS = self.globalServerIds
        let curSkills = self.skills
        let curGlobalSk = self.globalSkillIds
        let curPlugins = self.plugins
        let curGlobalP = self.globalPluginIds

        do {
            try await self.syncEngine.syncGlobalConfig(
                servers: curServers,
                enabledIds: curGlobalS,
                allPlugins: curPlugins,
                enabledPluginIds: curGlobalP
            )
            guard !Task.isCancelled, self.deletionGeneration == gen else { return }
            try await self.syncEngine.syncGlobalSkills(allSkills: curSkills, enabledSkillIds: curGlobalSk)
            guard !Task.isCancelled, self.deletionGeneration == gen else { return }
            try await self.syncEngine.syncGlobalPlugins(allPlugins: curPlugins, enabledPluginIds: curGlobalP)
            guard !Task.isCancelled, self.deletionGeneration == gen else { return }

            await self.vaultService.saveGlobalSelection(GlobalSelection(
                enabledMCPServerIds: curGlobalS,
                enabledSkillIds: curGlobalSk,
                enabledPluginIds: curGlobalP
            ))
            self.markLocalWrite()

            guard !Task.isCancelled, self.deletionGeneration == gen else { return }
            let duration = CFAbsoluteTimeGetCurrent() - startTime
            self.lastSyncDate = Date()
            self.statusMessage = "Global profile synchronized"
            self.logSyncEvent(
                status: .success,
                category: .global,
                targetName: "Global Core",
                message: "Global core synchronized (\(curGlobalS.count) MCPs, \(curGlobalSk.count) skills, \(curGlobalP.count) plugins)",
                details: "Updated ~/.gemini/config/mcp_config.json\nLinked \(curGlobalSk.count) skills and \(curGlobalP.count) plugins",
                duration: duration
            )
            await self.refreshAllRecommendations()
            await self.refreshDiagnostics()
            await self.refreshGuardrails()
        } catch {
            guard !Task.isCancelled, self.deletionGeneration == gen else { return }
            let persisted = await self.vaultService.loadGlobalSelection()
            if !Task.isCancelled && self.deletionGeneration == gen {
                self.globalServerIds = persisted.enabledMCPServerIds
                self.globalSkillIds = persisted.enabledSkillIds
                self.globalPluginIds = persisted.enabledPluginIds
            }
            let duration = CFAbsoluteTimeGetCurrent() - startTime
            self.statusMessage = "Global profile sync error: \(error.localizedDescription)"
            self.showPopoverFeedback(
                message: "Global sync failed",
                detail: error.localizedDescription,
                requiresChatReload: false
            )
            self.logSyncEvent(
                status: .failure,
                category: .global,
                targetName: "Global Core",
                message: "Failed to synchronize Global Core",
                details: error.localizedDescription,
                duration: duration
            )
        }
    }

    func triggerProjectSync(project: ProjectProfile, debounceNanoseconds: UInt64 = 0) {
        lastLocalChangeDate = Date()
        let projectId = project.id
        projectSyncDebounceTasks[projectId]?.cancel()
        let token = UUID()
        projectSyncDebounceTaskTokens[projectId] = token
        projectSyncDebounceTasks[projectId] = Task { [weak self] in
            defer {
                if self?.projectSyncDebounceTaskTokens[projectId] == token {
                    self?.projectSyncDebounceTasks.removeValue(forKey: projectId)
                    self?.projectSyncDebounceTaskTokens.removeValue(forKey: projectId)
                }
            }
            if debounceNanoseconds > 0 {
                do {
                    try await Task.sleep(nanoseconds: debounceNanoseconds)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled, let self else { return }
            await self.performProjectSync(projectId: projectId)
        }
    }

    func performProjectSync(projectId: String) async {
        guard !Task.isCancelled else { return }
        guard let currentProject = self.projects.first(where: { $0.id == projectId }) else { return }
        let gen = self.deletionGeneration
        let projectMutVersion = self.projectMutationVersions[projectId]
        markLocalWrite()
        beginSyncOperation()
        defer { endSyncOperation() }

        let startTime = CFAbsoluteTimeGetCurrent()
        let curServers = self.servers
        let curSkills = self.skills
        let curPlugins = self.plugins
        let curGlobalP = self.globalPluginIds

        do {
            try await self.syncEngine.syncProject(
                project: currentProject,
                allServers: curServers,
                allSkills: curSkills,
                allPlugins: curPlugins,
                globalEnabledPluginIds: curGlobalP
            )
            guard !Task.isCancelled, self.deletionGeneration == gen else { return }
            await self.vaultService.saveProjects(self.projects)
            self.markLocalWrite()
            guard !Task.isCancelled, self.deletionGeneration == gen else { return }
            let duration = CFAbsoluteTimeGetCurrent() - startTime
            self.lastSyncDate = Date()
            self.statusMessage = "Synchronized project: \(currentProject.name)"
            self.logSyncEvent(
                status: .success,
                category: .project,
                targetName: currentProject.name,
                message: "Synchronized '\(currentProject.name)' (\(currentProject.enabledMCPServerIds.count) MCPs, \(currentProject.enabledSkillIds.count) skills, \(currentProject.enabledPluginIds.count) plugins)",
                details: "Updated .agents/skills/, .agents/plugins/, and .agents/plugins/agy-manager at \(currentProject.path)",
                duration: duration
            )
            await self.refreshSafetyAudit(for: currentProject)
            await self.refreshRecommendations(for: currentProject.id)
            await self.refreshDiagnostics()
            await self.refreshGuardrails()
        } catch {
            guard !Task.isCancelled, self.deletionGeneration == gen else { return }
            let savedProjects = await Task.detached(priority: .userInitiated) {
                Self.loadPersistedProjectsOnly()
            }.value
            if !Task.isCancelled,
               self.deletionGeneration == gen,
               self.projectMutationVersions[projectId] == projectMutVersion,
               let idx = self.projects.firstIndex(where: { $0.id == projectId }),
               let persisted = savedProjects.first(where: { $0.id == projectId }) {
                self.projects[idx].enabledMCPServerIds = persisted.enabledMCPServerIds
                self.projects[idx].enabledSkillIds = persisted.enabledSkillIds
                self.projects[idx].enabledPluginIds = persisted.enabledPluginIds
            }
            let duration = CFAbsoluteTimeGetCurrent() - startTime
            self.statusMessage = "Error synchronizing project \(currentProject.name): \(error.localizedDescription)"
            self.showPopoverFeedback(
                message: "Sync failed · \(currentProject.name)",
                detail: error.localizedDescription,
                requiresChatReload: false
            )
            self.logSyncEvent(
                status: .failure,
                category: .project,
                targetName: currentProject.name,
                message: "Failed to synchronize project '\(currentProject.name)'",
                details: error.localizedDescription,
                duration: duration
            )
        }
    }

    public func syncProject(_ project: ProjectProfile) {
        triggerProjectSync(project: project)
        showPopoverFeedback(
            message: "Syncing · \(project.name)",
            detail: "Updating configs & symlinks on disk",
            requiresChatReload: false
        )
    }

    public func syncAll() {
        guard !isSyncing else { return }

        // Cancel pending debounced writes so stale snapshots can never clobber a full sync.
        lastLocalChangeDate = Date()
        syncDebounceTask?.cancel()
        syncDebounceTask = nil
        syncDebounceTaskToken = nil
        for (_, task) in projectSyncDebounceTasks {
            task.cancel()
        }
        projectSyncDebounceTasks.removeAll()
        projectSyncDebounceTaskTokens.removeAll()

        let gen = self.deletionGeneration
        beginSyncOperation()
        statusMessage = "Synchronizing all components..."

        let curServers = servers
        let curGlobalS = globalServerIds
        let curSkills = skills
        let curGlobalSk = globalSkillIds
        let curPlugins = plugins
        let curGlobalP = globalPluginIds
        let curProjects = projects

        syncAllTask?.cancel()
        syncAllTask = Task { [weak self] in
            let startTime = CFAbsoluteTimeGetCurrent()
            defer {
                self?.endSyncOperation()
                self?.syncAllTask = nil
            }
            do {
                guard let self, !Task.isCancelled, self.deletionGeneration == gen else { return }
                try await self.syncEngine.syncAll(
                    servers: curServers,
                    globalServerIds: curGlobalS,
                    skills: curSkills,
                    globalSkillIds: curGlobalSk,
                    plugins: curPlugins,
                    globalPluginIds: curGlobalP,
                    projects: curProjects
                )
                guard !Task.isCancelled, self.deletionGeneration == gen else { return }
                await self.vaultService.saveGlobalSelection(GlobalSelection(
                    enabledMCPServerIds: curGlobalS,
                    enabledSkillIds: curGlobalSk,
                    enabledPluginIds: curGlobalP
                ))
                guard !Task.isCancelled, self.deletionGeneration == gen else { return }
                await self.vaultService.saveProjects(curProjects)
                self.markLocalWrite()
                guard !Task.isCancelled, self.deletionGeneration == gen else { return }
                let duration = CFAbsoluteTimeGetCurrent() - startTime
                self.lastSyncDate = Date()
                self.statusMessage = "All components synchronized to disk!"
                self.logSyncEvent(
                    status: .success,
                    category: .all,
                    targetName: "All Workspaces",
                    message: "Full synchronization complete across \(curProjects.count) projects and Global Core",
                    details: "Global: \(curGlobalS.count) MCPs, \(curGlobalSk.count) skills, \(curGlobalP.count) plugins\nProjects: \(curProjects.map(\.name).joined(separator: ", "))",
                    duration: duration
                )
                await self.refreshAllSafetyAudits()
                await self.refreshDiagnostics()
                await self.refreshGuardrails()
            } catch {
                guard let self, !Task.isCancelled, self.deletionGeneration == gen else { return }
                let duration = CFAbsoluteTimeGetCurrent() - startTime
                self.statusMessage = "Synchronization failed: \(error.localizedDescription)"
                self.showPopoverFeedback(
                    message: "Full sync failed",
                    detail: error.localizedDescription,
                    requiresChatReload: false
                )
                self.logSyncEvent(
                    status: .failure,
                    category: .all,
                    targetName: "All Workspaces",
                    message: "Full synchronization failed",
                    details: error.localizedDescription,
                    duration: duration
                )
            }
        }
    }

    /// Picks up what was added in Claude Code or Antigravity and spreads it to the other one.
    func adoptExternalChanges() async {
        // A toggle made here a moment ago is not on disk yet and must not read as an external change.
        guard !isSyncing, !isLoadingData, !isAdoptingExternalChanges,
              Date().timeIntervalSince(lastLocalChangeDate) > 3 else { return }
        isAdoptingExternalChanges = true
        defer { isAdoptingExternalChanges = false }

        let curProjects = projects
        for project in curProjects {
            await syncEngine.linkClaudeProjectSkills(project: project)
        }

        let adopted = await vaultService.adoptExternalChanges(
            projects: curProjects,
            ignoredServerIds: pluginBundledServerIds()
        )
        guard !adopted.isEmpty else { return }

        markLocalWrite()
        await loadData()
        if !adopted.serverIds.isEmpty || !adopted.skillIds.isEmpty || !adopted.pluginIds.isEmpty {
            await performGlobalSync()
        }
        for projectId in adopted.projectIds {
            await performProjectSync(projectId: projectId)
        }
        markLocalWrite()
        logSyncEvent(
            status: .info,
            category: .system,
            targetName: "External Changes",
            message: "Adopted \(adopted.serverIds.count) MCPs, \(adopted.skillIds.count) skills, and \(adopted.pluginIds.count) plugins from Claude Code / Antigravity",
            details: (adopted.serverIds.sorted() + adopted.skillIds.sorted() + adopted.pluginIds.sorted()).joined(separator: ", ")
        )
    }

    /// Servers inside plugins are written to Claude by the plugin sync and do not belong in the Vault catalog.
    /// Reads strictly from the in-memory cached bundled MCP index.
    private func pluginBundledServerIds() -> Set<String> {
        cachedBundledMCPIndex(forEnabledPluginIds: nil).allServerIds
    }

    public func refreshProjects() async {
        guard !isRefreshingProjects else { return }
        isRefreshingProjects = true
        defer { isRefreshingProjects = false }

        let initialProjectIds = Set(self.projects.map(\.id))
        let initialMutationVersions = self.projectMutationVersions

        guard isProjectsFolderAuthorized else {
            let sScanner = self.skillScanner
            let curProjects = self.projects
            let (rescannedSkills, rescannedBuiltins) = await Task.detached(priority: .userInitiated) {
                let sk = sScanner.scanVaultSkills()
                let bk = sScanner.scanBuiltinSkills()
                return (sk, bk)
            }.value
            let (rescannedServers, newGlobalServerIds) = await vaultService.scanAndIngestServers(projects: curProjects)
            self.servers = rescannedServers
            if !newGlobalServerIds.isEmpty {
                self.globalServerIds.formUnion(newGlobalServerIds)
            }
            self.skills = rescannedSkills
            self.builtinSkills = rescannedBuiltins
            invalidateSkillPreview()
            if !curProjects.isEmpty {
                await refreshAllSafetyAudits()
            }
            await refreshVaultLoadWarning()
            await refreshPresets()
            statusMessage = "Refreshed: \(self.servers.count) MCP servers, \(rescannedSkills.count) skills"
            return
        }

        let targetDir = ProjectFolderAccessManager.shared.authorizedDirectoryURL
        let scanner = self.projectScanner
        let sScanner = self.skillScanner
        let pScanner = self.pluginScanner

        let (discovered, rescannedSkills, rescannedBuiltins) = await Task.detached(priority: .userInitiated) {
            let disc = scanner.discoverProjects(in: targetDir, scanDefaultWhenNil: false)
            let sk = sScanner.scanVaultSkills()
            let bk = sScanner.scanBuiltinSkills()
            return (disc, sk, bk)
        }.value

        let fm = FileManager.default
        let currentProjectsAfterDiscover = self.projects
        let canonicalPathKey: (String) -> String = { rawPath in
            if fm.fileExists(atPath: rawPath) {
                return URL(fileURLWithPath: rawPath).resolvingSymlinksInPath().path
            }
            return SyncEngine.resolveEvenIfMissing(URL(fileURLWithPath: rawPath))
        }

        var existingByCanonicalPath: [String: ProjectProfile] = [:]
        for existing in currentProjectsAfterDiscover {
            existingByCanonicalPath[canonicalPathKey(existing.path)] = existing
        }

        var mergedByCanonicalPath: [String: ProjectProfile] = [:]
        for disc in discovered {
            let key = canonicalPathKey(disc.path)
            if let existing = existingByCanonicalPath[key] {
                var merged = disc
                merged.id = existing.id
                merged.isMissingOnDisk = false
                if self.projectMutationVersions[existing.id] != initialMutationVersions[existing.id] {
                    // User mutated this project while discovery ran; keep live in-memory selections intact.
                    merged.enabledMCPServerIds = existing.enabledMCPServerIds
                    merged.enabledSkillIds = existing.enabledSkillIds
                    merged.enabledPluginIds = existing.enabledPluginIds
                } else {
                    merged.enabledMCPServerIds.formUnion(existing.enabledMCPServerIds)
                    merged.enabledSkillIds.formUnion(existing.enabledSkillIds)
                    merged.enabledPluginIds.formUnion(existing.enabledPluginIds)
                }
                merged.dismissedRecommendationKeys = existing.dismissedRecommendationKeys
                mergedByCanonicalPath[key] = merged
            } else {
                mergedByCanonicalPath[key] = disc
            }
        }

        // Preserve custom imported and temporarily unmounted (`isMissingOnDisk`) projects unless archived/ignored.
        for (key, existing) in existingByCanonicalPath where mergedByCanonicalPath[key] == nil {
            if !ProjectScannerService.isInsideIgnoredContainer(existing.path, rootPrefix: targetDir?.path)
                && !existing.name.lowercased().contains("_archive")
                && !existing.name.lowercased().contains("_backups") {
                var preserved = existing
                preserved.isMissingOnDisk = !fm.fileExists(atPath: existing.path)
                mergedByCanonicalPath[key] = preserved
            }
        }

        let mergedProjects = Array(mergedByCanonicalPath.values).sorted(by: ProjectProfile.persistedSortComparator)
        let aService = self.projectAuditService
        let serversSnapshot = self.servers
        let (rescannedPlugins, bundledEntries, rescannedLocalSkills, rescannedAudits) = await Task.detached(priority: .userInitiated) {
            let plugins = pScanner.scanAllPlugins(projects: mergedProjects)
            let bundled = Self.computeBundledMCPEntries(for: plugins)
            let localSkills = sScanner.scanAllProjectLocalSkills(projects: mergedProjects)
            var audits: [String: ProjectSafetyAudit] = [:]
            for p in mergedProjects {
                audits[p.id] = aService.audit(project: p, servers: serversSnapshot, plugins: plugins)
            }
            return (plugins, bundled, localSkills, audits)
        }.value

        let refreshStartDate = Date()
        let (rescannedServers, newGlobalServerIds) = await vaultService.scanAndIngestServers(projects: mergedProjects)

        // Final reconciliation against live `self.projects` so concurrent toggles, additions, or removals during awaits are never clobbered.
        let liveProjects = self.projects
        let liveById = Dictionary(uniqueKeysWithValues: liveProjects.map { ($0.id, $0) })
        let liveIds = Set(liveById.keys)
        var reconciled: [ProjectProfile] = []
        var reconciledIds: Set<String> = []
        for var proj in mergedProjects {
            // Skip projects explicitly removed while refresh was in flight.
            if initialProjectIds.contains(proj.id) && !liveIds.contains(proj.id) {
                continue
            }
            if let live = liveById[proj.id],
               self.projectMutationVersions[proj.id] != initialMutationVersions[proj.id] {
                proj.enabledMCPServerIds = live.enabledMCPServerIds
                proj.enabledSkillIds = live.enabledSkillIds
                proj.enabledPluginIds = live.enabledPluginIds
                proj.dismissedRecommendationKeys = live.dismissedRecommendationKeys
            }
            reconciled.append(proj)
            reconciledIds.insert(proj.id)
        }
        // Keep any project registered while refresh was in flight.
        for live in liveProjects where !reconciledIds.contains(live.id) {
            reconciled.append(live)
            reconciledIds.insert(live.id)
        }
        reconciled.sort(by: ProjectProfile.persistedSortComparator)

        let persistedProjectsChanged = liveProjects.count != reconciled.count ||
            zip(liveProjects, reconciled).contains { !$0.persistedEquals($1) }
        self.projects = reconciled
        if persistedProjectsChanged {
            markLocalWrite()
            await vaultService.saveProjects(reconciled)
            markLocalWrite()
        } else if await vaultService.lastDiskWriteDate >= refreshStartDate {
            markLocalWrite()
        }

        self.servers = rescannedServers
        if !newGlobalServerIds.isEmpty {
            self.globalServerIds.formUnion(newGlobalServerIds)
        }

        self.skills = rescannedSkills
        invalidateSkillPreview()
        self.applyScannedPlugins(rescannedPlugins, bundledEntries: bundledEntries)
        self.builtinSkills = rescannedBuiltins
        self.projectLocalSkills = rescannedLocalSkills
        self.projectSafetyAudits = rescannedAudits
        if rescannedServers != serversSnapshot {
            await refreshAllSafetyAudits()
        }
        await refreshVaultLoadWarning()
        await refreshPresets()
        await refreshAllRecommendations()
        await refreshDiagnostics()
        await refreshGuardrails()

        if selectedProjectId == nil || !reconciled.contains(where: { $0.id == selectedProjectId }) {
            selectedProjectId = reconciled.first?.id
        }

        statusMessage = "Refreshed: \(self.servers.count) MCP servers, \(rescannedSkills.count) skills, \(reconciled.count) projects"
    }
}
