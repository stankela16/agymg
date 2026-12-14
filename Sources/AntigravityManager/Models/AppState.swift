import Foundation
import AppKit
import Observation
import UserNotifications

public enum CopySetupMode: String, Sendable {
    case merge
    case replace
}

public enum PopoverUndoAction: Equatable, Sendable {
    case reenableGlobalServer(id: String)
    case reenableGlobalSkill(id: String)
    case reenableGlobalPlugin(id: String)
}

public enum ManagedResourceKind: String, Codable, Hashable, Sendable, CaseIterable {
    case mcp
    case skill
    case plugin
}

public enum PreferredTerminal: String, CaseIterable, Codable, Sendable, Identifiable {
    case auto = "auto"
    case ghostty = "ghostty"
    case iTerm2 = "iterm2"
    case warp = "warp"
    case terminal = "terminal"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "Automatic"
        case .ghostty: return "Ghostty"
        case .iTerm2: return "iTerm2"
        case .warp: return "Warp"
        case .terminal: return "Terminal"
        }
    }

    public var bundleIdentifier: String? {
        switch self {
        case .auto: return nil
        case .ghostty: return "com.mitchellh.ghostty"
        case .iTerm2: return "com.googlecode.iterm2"
        case .warp: return "dev.warp.Warp-Stable"
        case .terminal: return "com.apple.Terminal"
        }
    }

    /// Bundle identifiers ordered by preference for resolving the terminal app URL.
    public var candidateBundleIdentifiers: [String] {
        switch self {
        case .auto:
            return [
                "com.mitchellh.ghostty",
                "com.googlecode.iterm2",
                "dev.warp.Warp-Stable",
                "com.apple.Terminal"
            ]
        case .ghostty:
            return ["com.mitchellh.ghostty", "com.apple.Terminal"]
        case .iTerm2:
            return ["com.googlecode.iterm2", "com.apple.Terminal"]
        case .warp:
            return ["dev.warp.Warp-Stable", "com.apple.Terminal"]
        case .terminal:
            return ["com.apple.Terminal"]
        }
    }

    public func resolveApplicationURL(
        urlForBundleId: (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    ) -> URL {
        for bundleId in candidateBundleIdentifiers {
            if let url = urlForBundleId(bundleId) {
                return url
            }
        }
        return URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
    }
}

public struct OmniImportResult: Sendable, Equatable {
    public let importedServerIds: [String]
    public let importedSkillIds: [String]
    public let summary: String

    public init(importedServerIds: [String] = [], importedSkillIds: [String] = [], summary: String) {
        self.importedServerIds = importedServerIds
        self.importedSkillIds = importedSkillIds
        self.summary = summary
    }
}

public struct PopoverFeedback: Equatable, Sendable {
    public let message: String
    public let detail: String
    public let requiresChatReload: Bool
    public let undoAction: PopoverUndoAction?

    public init(
        message: String,
        detail: String,
        requiresChatReload: Bool = false,
        undoAction: PopoverUndoAction? = nil
    ) {
        self.message = message
        self.detail = detail
        self.requiresChatReload = requiresChatReload
        self.undoAction = undoAction
    }
}

struct CachedPluginMCPEntry: Sendable, Equatable {
    let serverIds: [String]
    let normalizedURLs: [String]
}

@MainActor
@Observable
public final class AppState {
    public static let autoFollowUserDefaultsKey = "autoFollowWorkspace"
    public static let notifyOnAgentAttentionUserDefaultsKey = "agymg.notifyOnAgentAttention"
    public static let preferredTerminalUserDefaultsKey = "agymg.preferredTerminal"

    public var servers: [MCPServerDefinition] = []
    public var projects: [ProjectProfile] = []
    public var skills: [SkillDefinition] = []
    public var plugins: [PluginDefinition] = [] {
        didSet {
            let newSig = Self.pluginCacheSignature(for: plugins)
            if newSig != cachedBundledMCPPluginSignature {
                isBundledMCPCacheDirty = true
            }
        }
    }
    public var builtinSkills: [SkillDefinition] = []
    public var slashCommands: [SlashCommandDefinition] = SlashCommandDefinition.standardCommands
    public var projectLocalSkills: [String: [SkillDefinition]] = [:]
    public var projectSafetyAudits: [String: ProjectSafetyAudit] = [:]
    public var projectRecommendations: [String: [ResourceRecommendation]] = [:]
    public var projectStackLabels: [String: [String]] = [:]
    public var mcpHealthByServerId: [String: MCPServerHealthStatus] = [:]
    public var driftIssues: [DriftIssue] = []

    // v2.0 Live Pulse, Guardrails, Presets & Vault Integrity Warnings
    public var activePulses: [AgentSessionPulse] = []
    public var guardrailIssues: [GuardrailIssue] = []
    public var isScanningGuardrails: Bool = false
    public var stackPresets: [StackPreset] = StackPresetService.builtInPresets
    public var vaultLoadWarning: String? = nil

    public var globalServerIds: Set<String> = []
    public var globalSkillIds: Set<String> = []
    public var globalPluginIds: Set<String> = []

    public var autoFollowWorkspace: Bool {
        didSet {
            if !usesStandardDefaults || !PathConstants.isRunningUnderTests {
                userDefaults.set(autoFollowWorkspace, forKey: Self.autoFollowUserDefaultsKey)
            }
        }
    }

    public var notifyOnAgentAttention: Bool {
        didSet {
            if !usesStandardDefaults || !PathConstants.isRunningUnderTests {
                userDefaults.set(notifyOnAgentAttention, forKey: Self.notifyOnAgentAttentionUserDefaultsKey)
            }
        }
    }

    public var preferredTerminal: PreferredTerminal {
        didSet {
            if !usesStandardDefaults || !PathConstants.isRunningUnderTests {
                userDefaults.set(preferredTerminal.rawValue, forKey: Self.preferredTerminalUserDefaultsKey)
            }
        }
    }

    /// Mirrors `WindowRouter.shared.showDockIconWhenClosed` so Settings UI can bind cleanly to either object.
    public var showDockIconWhenClosed: Bool {
        get { WindowRouter.shared.showDockIconWhenClosed }
        set { WindowRouter.shared.showDockIconWhenClosed = newValue }
    }

    /// Mirrors `WindowRouter.shared.isOmniImportPresented` so Control Center sheets & commands share one trigger.
    public var isOmniImportPresented: Bool {
        get { WindowRouter.shared.isOmniImportPresented }
        set { WindowRouter.shared.isOmniImportPresented = newValue }
    }

    public var activeWorkspaceSource: String? = nil

    public var navigationSelection: NavigationSection = .masterVault {
        didSet {
            switch navigationSelection {
            case .project(let id):
                selectedProjectId = id
            case .globalCore:
                selectedProjectId = nil
            default:
                break
            }
        }
    }
    public var selectedProjectId: String?
    public var isSyncing: Bool = false
    public var statusMessage: String?
    public var popoverFeedback: PopoverFeedback? = nil
    public var skillPreviews: [String: String] = [:]
    public var requestedSkillToEdit: SkillDefinition? = nil
    public var requestedProjectTab: Int? = nil
    public var lastSyncDate: Date? = nil
    public var syncHistory: [SyncLogEntry] = []
    public var isProjectsFolderAuthorized: Bool = ProjectFolderAccessManager.shared.isAuthorized
    public var isAuthorizingFolder: Bool = false
    public var contextUsage: ContextUsageSnapshot = .empty
    public var isRefreshingContextUsage: Bool = false

    let vaultService = VaultService()
    let syncEngine = SyncEngine()
    let skillScanner = SkillScannerService()
    let projectScanner = ProjectScannerService()
    let pluginScanner = PluginScannerService()
    let projectAuditService = ProjectAuditService()
    let recommendationService = ProjectRecommendationService()
    let diagnosticsService = MCPDiagnosticsService()
    let skillImportService = SkillImportService()
    let stackPresetService = StackPresetService()
    let contextUsageService: ContextUsageService
    let liveAgentPulseService: LiveAgentPulseService
    @ObservationIgnored let vaultFileWatcher: VaultFileWatcher
    @ObservationIgnored let workspaceMonitor = ActiveWorkspaceMonitor()

    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let usesStandardDefaults: Bool
    @ObservationIgnored private let isAutoloadEnabled: Bool
    @ObservationIgnored var initialLoadTask: Task<Void, Never>?
    @ObservationIgnored var watcherConsumerTask: Task<Void, Never>?
    @ObservationIgnored var usageRefreshTask: Task<Void, Never>?
    @ObservationIgnored var pulseLoopTask: Task<Void, Never>?
    @ObservationIgnored var syncDebounceTask: Task<Void, Never>?
    @ObservationIgnored var syncDebounceTaskToken: UUID?
    @ObservationIgnored var projectSyncDebounceTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var projectSyncDebounceTaskTokens: [String: UUID] = [:]
    @ObservationIgnored var syncAllTask: Task<Void, Never>?
    @ObservationIgnored var popoverFeedbackTask: Task<Void, Never>?
    @ObservationIgnored private var loadingSkillPreviewIds: Set<String> = []
    @ObservationIgnored private var skillPreviewGeneration: UInt64 = 0
    @ObservationIgnored var lastLocalChangeDate = Date.distantPast
    @ObservationIgnored var isLoadingData: Bool = false
    @ObservationIgnored var isRefreshingProjects: Bool = false
    @ObservationIgnored var isAdoptingExternalChanges: Bool = false
    @ObservationIgnored var deletionGeneration: UInt64 = 0
    @ObservationIgnored var projectMutationVersions: [String: UInt64] = [:]
    @ObservationIgnored var activeSyncOperationsCount: Int = 0

    // Cached plugin-bundled MCP index (zero disk I/O on @MainActor toggles & adoption checks)
    @ObservationIgnored var cachedBundledMCPEntries: [String: CachedPluginMCPEntry] = [:]
    @ObservationIgnored var cachedBundledMCPPluginSignature: [String] = []
    @ObservationIgnored var isBundledMCPCacheDirty: Bool = false
    @ObservationIgnored internal var bundledMCPDiskScanCount: Int = 0

    // Adaptive Live Pulse tracking
    @ObservationIgnored private var activePulseUICount: Int = 0
    @ObservationIgnored private var lastActiveSessionSeenDate: Date = .distantPast
    @ObservationIgnored private var notifiedApprovalKeys: Set<String> = []

    public init(
        autoload: Bool = true,
        contextUsageService: ContextUsageService = ContextUsageService(),
        liveAgentPulseService: LiveAgentPulseService = LiveAgentPulseService(),
        vaultFileWatcher: VaultFileWatcher = VaultFileWatcher(),
        userDefaults: UserDefaults = .standard
    ) {
        self.isAutoloadEnabled = autoload
        self.contextUsageService = contextUsageService
        self.liveAgentPulseService = liveAgentPulseService
        self.vaultFileWatcher = vaultFileWatcher
        self.userDefaults = userDefaults
        self.usesStandardDefaults = (userDefaults === UserDefaults.standard)

        self.autoFollowWorkspace = (userDefaults.object(forKey: Self.autoFollowUserDefaultsKey) as? Bool) ?? true
        self.notifyOnAgentAttention = (userDefaults.object(forKey: Self.notifyOnAgentAttentionUserDefaultsKey) as? Bool) ?? true
        if let rawTerm = userDefaults.string(forKey: Self.preferredTerminalUserDefaultsKey),
           let parsedTerm = PreferredTerminal(rawValue: rawTerm) {
            self.preferredTerminal = parsedTerm
        } else {
            self.preferredTerminal = .auto
        }

        if autoload {
            workspaceMonitor.start(with: self)
            initialLoadTask = Task { [weak self] in
                await self?.loadData()
                guard !Task.isCancelled, !PathConstants.isRunningUnderTests else { return }
                await self?.workspaceMonitor.checkIDefocusWorkspace()
                self?.startVaultWatcherIfNeeded()
                self?.startUsageRefreshLoopIfNeeded()
                self?.startPulseLoopIfNeeded()
            }
        }
    }

    // MARK: - Live Agent Pulse Computed Properties & Lifecycle

    public var waitingApprovalPulses: [AgentSessionPulse] {
        activePulses.filter { $0.status == .waitingForApproval }
    }

    public var runningPulses: [AgentSessionPulse] {
        activePulses.filter { $0.status == .running }
    }

    public var hasActiveAgentAttention: Bool {
        !waitingApprovalPulses.isEmpty
    }

    public var menuBarStatusState: MenuBarStatusState {
        if isSyncing {
            return .syncing
        }
        let hasCriticalGuardrail = guardrailIssues.contains { $0.severity == .critical }
        let isContextBloated = contextSummary(for: selectedProject).health == .bloated
        if hasActiveAgentAttention || hasCriticalGuardrail || !driftIssues.isEmpty || isContextBloated || vaultLoadWarning != nil {
            return .attention
        }
        if !runningPulses.isEmpty {
            return .running
        }
        return .healthy
    }

    public var menuBarTooltip: String {
        switch menuBarStatusState {
        case .syncing:
            return "agymg — Synchronizing workspaces…"
        case .attention:
            if !waitingApprovalPulses.isEmpty {
                let count = waitingApprovalPulses.count
                return "agymg — \(count) agent\(count == 1 ? "" : "s") waiting for approval"
            }
            if vaultLoadWarning != nil {
                return "agymg — Vault load warning requires review"
            }
            let criticalCount = guardrailIssues.filter { $0.severity == .critical }.count
            if criticalCount > 0 {
                return "agymg — \(criticalCount) critical health issue\(criticalCount == 1 ? "" : "s")"
            }
            if !driftIssues.isEmpty {
                let count = driftIssues.count
                return "agymg — \(count) configuration drift issue\(count == 1 ? "" : "s")"
            }
            return "agymg — Context budget bloated"
        case .running:
            let count = runningPulses.count
            return "agymg — \(count) agent\(count == 1 ? "" : "s") running"
        case .healthy:
            return "agymg — Healthy · \(globalServerIds.count) global MCPs, \(projects.count) projects"
        }
    }

    public func setPulseUIActive(_ active: Bool) {
        if active {
            activePulseUICount += 1
            if !PathConstants.isRunningUnderTests {
                Task { [weak self] in
                    await self?.refreshAgentPulses()
                }
            }
        } else {
            activePulseUICount = max(0, activePulseUICount - 1)
        }
    }

    func nextPulseRefreshIntervalNanoseconds(now: Date = Date()) -> UInt64 {
        if activePulseUICount > 0 || now.timeIntervalSince(lastActiveSessionSeenDate) <= 120 {
            return 5_000_000_000
        }
        return 30_000_000_000
    }

    func startPulseLoopIfNeeded() {
        guard isAutoloadEnabled, !PathConstants.isRunningUnderTests, pulseLoopTask == nil else { return }
        pulseLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshAgentPulses()
                let sleepNs = self.nextPulseRefreshIntervalNanoseconds()
                try? await Task.sleep(nanoseconds: sleepNs)
            }
        }
    }

    public func refreshAgentPulses() async {
        let curProjects = projects
        let scanned = await liveAgentPulseService.scanActiveSessions(projects: curProjects)
        guard !Task.isCancelled else { return }
        activePulses = scanned

        if scanned.contains(where: { $0.status == .running || $0.status == .waitingForApproval }) {
            lastActiveSessionSeenDate = Date()
        }

        let currentApprovalKeys = Set(waitingApprovalPulses.map { Self.approvalNotificationKey(for: $0) })
        notifiedApprovalKeys.formIntersection(currentApprovalKeys)

        for pulse in waitingApprovalPulses {
            let key = Self.approvalNotificationKey(for: pulse)
            if notifiedApprovalKeys.insert(key).inserted && notifyOnAgentAttention {
                postAgentApprovalNotification(for: pulse)
            }
        }
    }

    @discardableResult
    public func focusAgentPulse(_ pulse: AgentSessionPulse) -> Bool {
        LiveAgentPulseService.focusSession(pulse)
    }

    private static func approvalNotificationKey(for pulse: AgentSessionPulse) -> String {
        "\(pulse.id)|\(Int(pulse.lastActivity.timeIntervalSince1970))"
    }

    private func postAgentApprovalNotification(for pulse: AgentSessionPulse) {
        guard !PathConstants.isRunningUnderTests,
              Bundle.main.bundleURL.pathExtension == "app" else {
            return
        }
        Self.deliverAgentApprovalNotification(
            identifier: "agymg.pulse.\(pulse.id)",
            title: "\(pulse.harness.displayName) Waiting for Approval",
            subtitle: pulse.projectName,
            body: pulse.lastActionSummary
        )
    }

    private nonisolated static func deliverAgentApprovalNotification(
        identifier: String,
        title: String,
        subtitle: String,
        body: String
    ) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                Self.scheduleAgentApprovalNotification(
                    identifier: identifier,
                    title: title,
                    subtitle: subtitle,
                    body: body
                )
            case .notDetermined:
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    guard granted else { return }
                    Self.scheduleAgentApprovalNotification(
                        identifier: identifier,
                        title: title,
                        subtitle: subtitle,
                        body: body
                    )
                }
            case .denied:
                break
            @unknown default:
                break
            }
        }
    }

    private nonisolated static func scheduleAgentApprovalNotification(
        identifier: String,
        title: String,
        subtitle: String,
        body: String
    ) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    // MARK: - Event-Driven Vault File Watcher (Zero Idle Polling)

    func startVaultWatcherIfNeeded() {
        guard isAutoloadEnabled, !PathConstants.isRunningUnderTests, watcherConsumerTask == nil else { return }
        let stream = vaultFileWatcher.events()
        vaultFileWatcher.start()
        watcherConsumerTask = Task { [weak self] in
            // Perform one initial adoption pass after launch, then react strictly to kernel filesystem events.
            await self?.adoptExternalChanges()
            for await event in stream {
                guard !Task.isCancelled, let self else { break }
                await self.handleVaultWatcherEvent(event)
            }
        }
    }

    func markLocalWrite() {
        lastLocalChangeDate = Date()
    }

    func beginSyncOperation() {
        activeSyncOperationsCount += 1
        isSyncing = true
    }

    func endSyncOperation() {
        activeSyncOperationsCount = max(0, activeSyncOperationsCount - 1)
        isSyncing = activeSyncOperationsCount > 0
    }

    func markProjectMutated(_ projectId: String) {
        projectMutationVersions[projectId, default: 0] &+= 1
    }

    func cancelAllSyncTasksForMutation() {
        deletionGeneration &+= 1
        syncDebounceTask?.cancel()
        syncDebounceTask = nil
        syncDebounceTaskToken = nil
        for (_, task) in projectSyncDebounceTasks {
            task.cancel()
        }
        projectSyncDebounceTasks.removeAll()
        projectSyncDebounceTaskTokens.removeAll()
        syncAllTask?.cancel()
        syncAllTask = nil
    }

    func invalidateSkillPreview(id: String? = nil) {
        skillPreviewGeneration &+= 1
        if let id {
            skillPreviews.removeValue(forKey: id)
            loadingSkillPreviewIds.remove(id)
        } else {
            skillPreviews.removeAll()
            loadingSkillPreviewIds.removeAll()
        }
    }

    func handleVaultWatcherEvent(_ event: WatchedEvent) async {
        guard !isSyncing, !isLoadingData, !isAdoptingExternalChanges,
              Date().timeIntervalSince(lastLocalChangeDate) > 2.5 else { return }
        if event.kind == .vault {
            await loadData()
        } else {
            await adoptExternalChanges()
        }
    }

    func startUsageRefreshLoopIfNeeded() {
        guard isAutoloadEnabled, !PathConstants.isRunningUnderTests, usageRefreshTask == nil else { return }
        usageRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshContextUsage()
                try? await Task.sleep(nanoseconds: 300_000_000_000)
            }
        }
    }

    // MARK: - Cached Plugin-Bundled MCP Index (Zero MainActor Disk I/O)

    nonisolated static func pluginCacheSignature(for plugins: [PluginDefinition]) -> [String] {
        plugins.map { "\($0.id)|\($0.path)|\($0.hasMCP)" }
    }

    nonisolated static func computeBundledMCPEntries(for plugins: [PluginDefinition]) -> [String: CachedPluginMCPEntry] {
        let fm = FileManager.default
        let vaultPluginsDir = PathConstants.vaultPluginsDirectory
        var result: [String: CachedPluginMCPEntry] = [:]

        for plugin in plugins.sorted(by: { $0.id < $1.id }) {
            guard PathConstants.isSafeResourceId(plugin.id),
                  plugin.id != "agy-manager" else {
                continue
            }
            let vaultPluginURL = vaultPluginsDir.appendingPathComponent(plugin.id)
            let sourcePluginURL = fm.fileExists(atPath: vaultPluginURL.path)
                ? vaultPluginURL
                : URL(fileURLWithPath: plugin.path)
            let mcpFile = sourcePluginURL.appendingPathComponent("mcp_config.json")

            guard let data = try? Data(contentsOf: mcpFile),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let servers = json["mcpServers"] as? [String: Any] else {
                continue
            }

            var serverIds: [String] = []
            var normalizedURLs: [String] = []
            for (serverId, rawValue) in servers.sorted(by: { $0.key < $1.key }) {
                guard PathConstants.isSafeResourceId(serverId) else { continue }
                serverIds.append(serverId)
                if let rawDict = rawValue as? [String: Any],
                   let rawURL = (rawDict["serverUrl"] as? String) ?? (rawDict["url"] as? String) {
                    let normalized = SyncEngine.normalizeServerURL(rawURL).lowercased()
                    if !normalized.isEmpty {
                        normalizedURLs.append(normalized)
                    }
                }
            }
            if !serverIds.isEmpty || !normalizedURLs.isEmpty {
                result[plugin.id] = CachedPluginMCPEntry(serverIds: serverIds, normalizedURLs: normalizedURLs)
            }
        }
        return result
    }

    func applyScannedPlugins(_ scannedPlugins: [PluginDefinition], bundledEntries: [String: CachedPluginMCPEntry]) {
        cachedBundledMCPEntries = bundledEntries
        cachedBundledMCPPluginSignature = Self.pluginCacheSignature(for: scannedPlugins)
        isBundledMCPCacheDirty = false
        plugins = scannedPlugins
    }

    public func rebuildBundledMCPIndex() async {
        let curPlugins = plugins
        let sig = Self.pluginCacheSignature(for: curPlugins)
        let entries = await Task.detached(priority: .utility) {
            Self.computeBundledMCPEntries(for: curPlugins)
        }.value
        guard !Task.isCancelled else { return }
        if Self.pluginCacheSignature(for: plugins) == sig {
            cachedBundledMCPEntries = entries
            cachedBundledMCPPluginSignature = sig
            isBundledMCPCacheDirty = false
        }
    }

    /// Returns a `PluginBundledMCPIndex` built purely from in-memory cached entries when warm (zero disk I/O).
    public func cachedBundledMCPIndex(forEnabledPluginIds enabledPluginIds: Set<String>? = nil) -> PluginBundledMCPIndex {
        let currentSig = Self.pluginCacheSignature(for: plugins)
        if isBundledMCPCacheDirty || cachedBundledMCPPluginSignature != currentSig {
            cachedBundledMCPEntries = Self.computeBundledMCPEntries(for: plugins)
            cachedBundledMCPPluginSignature = currentSig
            isBundledMCPCacheDirty = false
            bundledMCPDiskScanCount += 1
        }

        var byServerId: [String: String] = [:]
        var byURL: [String: String] = [:]
        for plugin in plugins.sorted(by: { $0.id < $1.id }) {
            if let enabledPluginIds, !enabledPluginIds.contains(plugin.id) {
                continue
            }
            guard let entry = cachedBundledMCPEntries[plugin.id] else { continue }
            for serverId in entry.serverIds where byServerId[serverId] == nil {
                byServerId[serverId] = plugin.id
            }
            for normalizedURL in entry.normalizedURLs where byURL[normalizedURL] == nil {
                byURL[normalizedURL] = plugin.id
            }
        }
        return PluginBundledMCPIndex(pluginIdByServerId: byServerId, pluginIdByNormalizedURL: byURL)
    }

    public var bundledMCPIndex: PluginBundledMCPIndex {
        cachedBundledMCPIndex(forEnabledPluginIds: nil)
    }

    // MARK: - Context Usage

    public func refreshContextUsage() async {
        guard !isRefreshingContextUsage else { return }
        isRefreshingContextUsage = true
        defer { isRefreshingContextUsage = false }
        let curServers = servers
        let curSkills = skills
        let curProjects = projects
        let curPlugins = plugins
        let snapshot = await contextUsageService.computeSnapshot(
            servers: curServers,
            skills: curSkills,
            projects: curProjects,
            plugins: curPlugins
        )
        guard !Task.isCancelled else { return }
        contextUsage = snapshot
        await refreshGuardrails()
    }

    public func contextSummary(for project: ProjectProfile?) -> WorkspaceContextSummary {
        contextUsage.summary(
            for: project,
            globalServerIds: globalServerIds,
            globalSkillIds: globalSkillIds,
            globalPluginIds: globalPluginIds
        )
    }

    /// Disables all Project Scope resources on a project that have 0 recorded invocations in the Observation Window.
    public func disableDormantProjectResources(projectId: String) {
        guard contextUsage.scannedSessionsCount > 0 else { return }
        guard let index = projects.firstIndex(where: { $0.id == projectId }) else { return }
        let summary = contextSummary(for: projects[index])
        let dormantMCPs = Set(summary.dormantProjectMCPIds)
        let dormantSkills = Set(summary.dormantProjectSkillIds)
        let dormantPlugins = Set(summary.dormantProjectPluginIds)
        let totalDisabled = dormantMCPs.count + dormantSkills.count + dormantPlugins.count
        guard totalDisabled > 0 else { return }

        projects[index].enabledMCPServerIds.subtract(dormantMCPs)
        projects[index].enabledSkillIds.subtract(dormantSkills)
        projects[index].enabledPluginIds.subtract(dormantPlugins)
        markProjectMutated(projectId)
        triggerProjectSync(project: projects[index], debounceNanoseconds: 200_000_000)

        let pluginIdsWithMCP = Set(plugins.filter(\.hasMCP).map(\.id))
        let touchesMCP = !dormantMCPs.isEmpty || !dormantPlugins.intersection(pluginIdsWithMCP).isEmpty
        showPopoverFeedback(
            message: "Disabled \(totalDisabled) dormant resource\(totalDisabled == 1 ? "" : "s")",
            detail: "Cleaned Project Scope for \(projects[index].name)",
            requiresChatReload: touchesMCP
        )
    }

    /// Moves a Global Core resource to Project Scope for only the registered projects where it was used in the last 30 days.
    public func moveGlobalResourceToUsedProjects(kind: ManagedResourceKind, id: String) {
        let validProjectIds = Set(projects.map(\.id))
        let rawUsedProjects: [String]
        switch kind {
        case .mcp:
            rawUsedProjects = contextUsage.mcpStats(for: id).usedProjectIds
        case .skill:
            rawUsedProjects = contextUsage.skillStats(for: id).usedProjectIds
        case .plugin:
            var ordered = contextUsage.pluginStats(for: id).usedProjectIds
            var seen = Set(ordered)
            for bundledMCPId in contextUsage.bundledMCPIds(forPlugin: id) {
                for projId in contextUsage.mcpStats(for: bundledMCPId).usedProjectIds where seen.insert(projId).inserted {
                    ordered.append(projId)
                }
            }
            rawUsedProjects = ordered
        }
        let usedProjects = rawUsedProjects.filter { validProjectIds.contains($0) }
        guard !usedProjects.isEmpty else { return }
        demoteGlobalResourceToProjects(kind: kind, id: id, projectIds: usedProjects)
    }

    public var selectedProject: ProjectProfile? {
        guard let id = selectedProjectId else { return nil }
        return projects.first { $0.id == id }
    }

    public var activeProjectRecommendations: [ResourceRecommendation] {
        guard let selectedProject else { return [] }
        return projectRecommendations[selectedProject.id] ?? []
    }

    public var hasActiveProjectRecommendations: Bool {
        !activeProjectRecommendations.isEmpty
    }

    public func recommendations(for project: ProjectProfile) -> [ResourceRecommendation] {
        projectRecommendations[project.id] ?? []
    }

    public func logSyncEvent(
        status: SyncLogStatus,
        category: SyncLogCategory = .system,
        targetName: String,
        message: String,
        details: String? = nil,
        duration: TimeInterval? = nil
    ) {
        let entry = SyncLogEntry(
            status: status,
            category: category,
            targetName: targetName,
            message: message,
            details: details,
            duration: duration
        )
        syncHistory.insert(entry, at: 0)
        if syncHistory.count > 500 {
            syncHistory.removeLast(syncHistory.count - 500)
        }
    }

    public func clearSyncHistory() {
        syncHistory.removeAll()
    }

    public func cancelPendingTasks() {
        initialLoadTask?.cancel()
        initialLoadTask = nil
        watcherConsumerTask?.cancel()
        watcherConsumerTask = nil
        vaultFileWatcher.stop()
        usageRefreshTask?.cancel()
        usageRefreshTask = nil
        pulseLoopTask?.cancel()
        pulseLoopTask = nil
        syncDebounceTask?.cancel()
        syncDebounceTask = nil
        syncDebounceTaskToken = nil
        for (_, task) in projectSyncDebounceTasks {
            task.cancel()
        }
        projectSyncDebounceTasks.removeAll()
        projectSyncDebounceTaskTokens.removeAll()
        syncAllTask?.cancel()
        syncAllTask = nil
        popoverFeedbackTask?.cancel()
        popoverFeedbackTask = nil
    }

    public func dismissPopoverFeedback() {
        popoverFeedbackTask?.cancel()
        popoverFeedbackTask = nil
        popoverFeedback = nil
    }

    public func showPopoverFeedback(
        message: String,
        detail: String,
        requiresChatReload: Bool = false,
        undoAction: PopoverUndoAction? = nil
    ) {
        popoverFeedbackTask?.cancel()
        popoverFeedback = PopoverFeedback(
            message: message,
            detail: detail,
            requiresChatReload: requiresChatReload,
            undoAction: undoAction
        )
        guard !PathConstants.isRunningUnderTests else { return }
        let durationNs: UInt64 = undoAction != nil ? 6_500_000_000 : 4_500_000_000
        popoverFeedbackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: durationNs)
            guard !Task.isCancelled else { return }
            self?.popoverFeedback = nil
        }
    }

    public func performPopoverUndo() {
        guard let action = popoverFeedback?.undoAction else { return }
        dismissPopoverFeedback()
        switch action {
        case .reenableGlobalServer(let id):
            if !globalServerIds.contains(id) {
                toggleGlobalServer(id: id)
            }
        case .reenableGlobalSkill(let id):
            if !globalSkillIds.contains(id) {
                toggleGlobalSkill(id: id)
            }
        case .reenableGlobalPlugin(let id):
            if !globalPluginIds.contains(id) {
                toggleGlobalPlugin(id: id)
            }
        }
    }

    public func openSkillInControlCenter(_ skill: SkillDefinition) {
        requestedSkillToEdit = skill
        WindowRouter.triggerOpen()
    }

    public func loadSkillPreviewIfNeeded(for skill: SkillDefinition) {
        guard skillPreviews[skill.id] == nil,
              !loadingSkillPreviewIds.contains(skill.id) else {
            return
        }
        loadingSkillPreviewIds.insert(skill.id)
        let skillId = skill.id
        let rawPath = skill.path
        let fallbackDescription = skill.description
        let generation = skillPreviewGeneration

        Task.detached(priority: .userInitiated) {
            let candidateURL = URL(fileURLWithPath: rawPath)
            let mdURL: URL = candidateURL.pathExtension.lowercased() == "md"
                ? candidateURL
                : candidateURL.appendingPathComponent("SKILL.md")

            let extracted: String
            if let raw = try? String(contentsOf: mdURL, encoding: .utf8) {
                let parsed = AppState.extractSkillPreview(from: raw)
                extracted = parsed.isEmpty ? fallbackDescription : parsed
            } else {
                extracted = fallbackDescription
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.loadingSkillPreviewIds.remove(skillId)
                guard self.skillPreviewGeneration == generation else { return }
                self.skillPreviews[skillId] = extracted.isEmpty ? "No SKILL.md preview available." : extracted
            }
        }
    }

    public nonisolated static func extractSkillPreview(from markdown: String, maxCharacters: Int = 420) -> String {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = normalized.components(separatedBy: "\n")

        if let firstNonEmpty = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
           lines[firstNonEmpty].trimmingCharacters(in: .whitespaces) == "---" {
            if let closingRelIndex = lines[(firstNonEmpty + 1)...].firstIndex(where: {
                $0.trimmingCharacters(in: .whitespaces) == "---"
            }) {
                lines = Array(lines[(closingRelIndex + 1)...])
            }
        }

        var collected: [String] = []
        var skippedTopH1 = false
        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("```") {
                continue
            }
            if !skippedTopH1, trimmed.hasPrefix("# ") {
                skippedTopH1 = true
                continue
            }
            let cleaned: String
            if trimmed.hasPrefix("#") {
                let heading = trimmed.drop { $0 == "#" || $0 == " " }
                cleaned = heading.isEmpty ? "" : "\(heading):"
            } else {
                cleaned = trimmed
            }
            guard !cleaned.isEmpty else { continue }
            collected.append(cleaned)
            if collected.count >= 6 {
                break
            }
        }

        let joined = collected.joined(separator: "\n")
        guard joined.count > maxCharacters else {
            return joined
        }
        let endIndex = joined.index(joined.startIndex, offsetBy: maxCharacters)
        let prefix = String(joined[..<endIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
        if let lastSpace = prefix.lastIndex(where: { $0 == " " || $0 == "\n" }),
           prefix.distance(from: prefix.startIndex, to: lastSpace) > maxCharacters / 2 {
            return String(prefix[..<lastSpace]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        }
        return prefix + "…"
    }

    public func flushPendingSync() async {
        if let task = syncDebounceTask {
            task.cancel()
            syncDebounceTask = nil
            syncDebounceTaskToken = nil
            await performGlobalSync()
        }
        let pendingProjectIds = Array(projectSyncDebounceTasks.keys)
        for projectId in pendingProjectIds {
            projectSyncDebounceTasks[projectId]?.cancel()
            projectSyncDebounceTasks.removeValue(forKey: projectId)
            projectSyncDebounceTaskTokens.removeValue(forKey: projectId)
            await performProjectSync(projectId: projectId)
        }
    }

    // MARK: - Vault Integrity Warning Surfacing

    func refreshVaultLoadWarning() async {
        if let err = await vaultService.lastLoadError {
            var warning = "Corrupt Vault file for '\(err.domain)' (\(err.fileURL.lastPathComponent)): \(err.message)."
            if let backup = err.backupURL {
                warning += " Preserved backup at \(backup.lastPathComponent)."
            }
            vaultLoadWarning = warning
        } else {
            vaultLoadWarning = nil
        }
    }

    public func dismissVaultLoadWarning() async {
        vaultLoadWarning = nil
        await vaultService.clearLastLoadError()
    }

    /// Reads persisted projects from `projects.json` without scanning any unauthorized root directory.
    nonisolated static func loadPersistedProjectsOnly() -> [ProjectProfile] {
        let fm = FileManager.default
        let fileURL = PathConstants.vaultProjectsFile
        guard fm.fileExists(atPath: fileURL.path) else { return [] }
        guard let savedList = try? FileLock.withFileLock(at: fileURL, shared: true, body: {
            let data = try Data(contentsOf: fileURL)
            return try JSONDecoder().decode([ProjectProfile].self, from: data)
        }) else {
            return []
        }

        var result: [ProjectProfile] = []
        var seenKeys: Set<String> = []
        for var saved in savedList {
            let key: String
            if !PathConstants.isTCCProtectedPath(saved.path) || PathConstants.isRunningUnderTests {
                if fm.fileExists(atPath: saved.path) {
                    saved.isMissingOnDisk = false
                    key = URL(fileURLWithPath: saved.path).resolvingSymlinksInPath().path
                } else {
                    saved.isMissingOnDisk = true
                    key = SyncEngine.resolveEvenIfMissing(URL(fileURLWithPath: saved.path))
                }
            } else {
                key = URL(fileURLWithPath: saved.path).standardizedFileURL.path
            }
            if seenKeys.insert(key).inserted {
                result.append(saved)
            }
        }
        return result.sorted(by: ProjectProfile.persistedSortComparator)
    }

    // MARK: - Data Loading

    public func loadData() async {
        guard !Task.isCancelled, !isLoadingData else { return }
        isLoadingData = true
        let loadStartDate = Date()
        defer { isLoadingData = false }
        await Task.yield()
        guard !Task.isCancelled else { return }

        await vaultService.initializeVaultIfNeeded()
        guard !Task.isCancelled else { return }

        let (loadedServers, newGlobalIds) = await vaultService.scanAndIngestServers()
        let globalSelection = await vaultService.loadGlobalSelection()
        guard !Task.isCancelled else { return }

        let sScanner = self.skillScanner
        let presetSvc = self.stackPresetService
        let (scannedSkills, scannedBuiltins, loadedPresets) = await Task.detached(priority: .userInitiated) {
            let s = sScanner.scanVaultSkills()
            let b = sScanner.scanBuiltinSkills()
            let pr = presetSvc.allPresets()
            return (s, b, pr)
        }.value
        guard !Task.isCancelled else { return }

        self.servers = loadedServers
        self.skills = scannedSkills
        self.builtinSkills = scannedBuiltins
        self.stackPresets = loadedPresets
        invalidateSkillPreview()

        self.globalServerIds = globalSelection.enabledMCPServerIds.union(newGlobalIds)
        self.globalSkillIds = globalSelection.enabledSkillIds
        self.globalPluginIds = globalSelection.enabledPluginIds

        let loadedProjects: [ProjectProfile]
        if isProjectsFolderAuthorized {
            guard !Task.isCancelled else { return }
            loadedProjects = await vaultService.loadProjects()
        } else {
            guard !Task.isCancelled else { return }
            loadedProjects = await Task.detached(priority: .userInitiated) {
                Self.loadPersistedProjectsOnly()
            }.value
        }
        guard !Task.isCancelled else { return }

        if !loadedProjects.isEmpty {
            let pScanner = self.pluginScanner
            let sScanner = self.skillScanner
            let aService = self.projectAuditService
            let (scannedPlugins, bundledEntries, scannedLocalSkills, scannedAudits) = await Task.detached(priority: .userInitiated) {
                let p = pScanner.scanAllPlugins(projects: loadedProjects)
                let bundled = Self.computeBundledMCPEntries(for: p)
                let ls = sScanner.scanAllProjectLocalSkills(projects: loadedProjects)
                var audits: [String: ProjectSafetyAudit] = [:]
                for proj in loadedProjects {
                    audits[proj.id] = aService.audit(project: proj, servers: loadedServers, plugins: p)
                }
                return (p, bundled, ls, audits)
            }.value
            guard !Task.isCancelled else { return }
            self.projects = loadedProjects
            self.applyScannedPlugins(scannedPlugins, bundledEntries: bundledEntries)
            self.projectLocalSkills = scannedLocalSkills
            self.projectSafetyAudits = scannedAudits

            let (updatedServers, _) = await vaultService.scanAndIngestServers(projects: loadedProjects)
            self.servers = updatedServers
            if updatedServers != loadedServers {
                await refreshAllSafetyAudits()
            }
            await refreshAllRecommendations()

            if autoFollowWorkspace, let ctx = await vaultService.loadActiveContext() {
                _ = applyDetectedWorkspace(path: ctx.projectPath, source: ctx.source, updateNavigationIfNotProject: false)
            }

            if selectedProjectId == nil || !projects.contains(where: { $0.id == selectedProjectId }),
               let first = projects.first {
                selectedProjectId = first.id
            }
        } else {
            let pScanner = self.pluginScanner
            let (scannedPlugins, bundledEntries) = await Task.detached(priority: .userInitiated) {
                let p = pScanner.scanAllPlugins(projects: [])
                let bundled = Self.computeBundledMCPEntries(for: p)
                return (p, bundled)
            }.value
            self.projects = []
            self.applyScannedPlugins(scannedPlugins, bundledEntries: bundledEntries)
            self.projectLocalSkills = [:]
            self.projectSafetyAudits = [:]
            self.projectRecommendations = [:]
            self.projectStackLabels = [:]
        }

        await refreshVaultLoadWarning()
        if await vaultService.lastDiskWriteDate >= loadStartDate {
            markLocalWrite()
        }

        self.logSyncEvent(
            status: .info,
            category: .system,
            targetName: "System Engine",
            message: "System initialized with \(self.servers.count) MCPs, \(self.skills.count) skills, \(self.plugins.count) plugins, \(self.projects.count) projects",
            details: "Master Vault catalog initialized and local environments scanned."
        )
        await refreshDiagnostics()
        await refreshGuardrails()
    }

    @discardableResult
    public func authorizeProjectsFolder(
        customURL: URL? = nil,
        updateAuthorizationState: Bool = true
    ) async -> Bool {
        isAuthorizingFolder = true
        defer { isAuthorizingFolder = false }

        let result = await ProjectFolderAccessManager.shared.requestAuthorization(customURL: customURL)
        if result.success, let url = result.url {
            await applyAuthorizedDirectory(url: url, updateAuthorizationState: updateAuthorizationState)
            return true
        }
        return false
    }

    public func applyAuthorizedDirectory(url: URL, updateAuthorizationState: Bool = true) async {
        initialLoadTask?.cancel()
        initialLoadTask = nil
        await vaultService.initializeVaultIfNeeded()

        // Preserve existing projects.json selections & dismissedRecommendationKeys instead of wiping them.
        let savedProjects = await vaultService.loadSavedProjectsUnconditional()
        let inMemoryProjects = self.projects

        let scanner = self.projectScanner
        let pScanner = self.pluginScanner
        let sScanner = self.skillScanner
        let aService = self.projectAuditService
        let curServers = self.servers
        let needSkillScan = self.skills.isEmpty
        let rootPath = url.path

        let (mergedProjects, scannedPlugins, bundledEntries, scannedLocalSkills, scannedAudits, vaultSkills, builtinSk) = await Task.detached(priority: .userInitiated) {
            let discovered = scanner.discoverProjects(in: url)
            let fm = FileManager.default

            var existingByCanonicalPath: [String: ProjectProfile] = [:]
            for proj in savedProjects + inMemoryProjects {
                let key = fm.fileExists(atPath: proj.path)
                    ? URL(fileURLWithPath: proj.path).resolvingSymlinksInPath().path
                    : SyncEngine.resolveEvenIfMissing(URL(fileURLWithPath: proj.path))
                if var prior = existingByCanonicalPath[key] {
                    prior.enabledMCPServerIds.formUnion(proj.enabledMCPServerIds)
                    prior.enabledSkillIds.formUnion(proj.enabledSkillIds)
                    prior.enabledPluginIds.formUnion(proj.enabledPluginIds)
                    prior.dismissedRecommendationKeys.formUnion(proj.dismissedRecommendationKeys)
                    existingByCanonicalPath[key] = prior
                } else {
                    existingByCanonicalPath[key] = proj
                }
            }

            var mergedByCanonicalPath: [String: ProjectProfile] = [:]
            for disc in discovered {
                let key = URL(fileURLWithPath: disc.path).resolvingSymlinksInPath().path
                if let existing = existingByCanonicalPath[key] {
                    var combined = disc
                    combined.id = existing.id
                    combined.enabledMCPServerIds.formUnion(existing.enabledMCPServerIds)
                    combined.enabledSkillIds.formUnion(existing.enabledSkillIds)
                    combined.enabledPluginIds.formUnion(existing.enabledPluginIds)
                    combined.dismissedRecommendationKeys = existing.dismissedRecommendationKeys
                    combined.isMissingOnDisk = false
                    mergedByCanonicalPath[key] = combined
                } else {
                    mergedByCanonicalPath[key] = disc
                }
            }

            // Preserve previously saved custom/external and temporarily unmounted projects unless ignored/archived.
            for (key, existing) in existingByCanonicalPath where mergedByCanonicalPath[key] == nil {
                if !ProjectScannerService.isInsideIgnoredContainer(existing.path, rootPrefix: rootPath)
                    && !existing.name.lowercased().contains("_archive")
                    && !existing.name.lowercased().contains("_backups") {
                    var preserved = existing
                    preserved.isMissingOnDisk = !fm.fileExists(atPath: existing.path)
                    mergedByCanonicalPath[key] = preserved
                }
            }

            let merged = Array(mergedByCanonicalPath.values).sorted(by: ProjectProfile.persistedSortComparator)
            let plugins = pScanner.scanAllPlugins(projects: merged)
            let bundled = Self.computeBundledMCPEntries(for: plugins)
            let localSkills = sScanner.scanAllProjectLocalSkills(projects: merged)
            var audits: [String: ProjectSafetyAudit] = [:]
            for proj in merged {
                audits[proj.id] = aService.audit(project: proj, servers: curServers, plugins: plugins)
            }
            let vs = needSkillScan ? sScanner.scanVaultSkills() : []
            let bs = needSkillScan ? sScanner.scanBuiltinSkills() : []
            return (merged, plugins, bundled, localSkills, audits, vs, bs)
        }.value

        if needSkillScan {
            let globalSelection = await vaultService.loadGlobalSelection()
            self.skills = vaultSkills
            self.builtinSkills = builtinSk
            if self.globalServerIds.isEmpty {
                self.globalServerIds = globalSelection.enabledMCPServerIds
            }
            if self.globalSkillIds.isEmpty {
                self.globalSkillIds = globalSelection.enabledSkillIds
            }
            if self.globalPluginIds.isEmpty {
                self.globalPluginIds = globalSelection.enabledPluginIds
            }
        }

        self.projects = mergedProjects
        self.applyScannedPlugins(scannedPlugins, bundledEntries: bundledEntries)
        self.projectLocalSkills = scannedLocalSkills
        self.projectSafetyAudits = scannedAudits
        markLocalWrite()
        await vaultService.saveProjects(mergedProjects)

        let (ingestedServers, newGlobalIds) = await vaultService.scanAndIngestServers(projects: mergedProjects)
        markLocalWrite()
        self.servers = ingestedServers
        if !newGlobalIds.isEmpty {
            self.globalServerIds.formUnion(newGlobalIds)
        }
        if ingestedServers != curServers {
            await refreshAllSafetyAudits()
        }

        await refreshVaultLoadWarning()
        await refreshPresets()
        await refreshAllRecommendations()
        await refreshDiagnostics()
        await refreshGuardrails()

        if selectedProjectId == nil || !mergedProjects.contains(where: { $0.id == selectedProjectId }) {
            selectedProjectId = mergedProjects.first?.id
        }
        if updateAuthorizationState {
            isProjectsFolderAuthorized = true
        }
        startVaultWatcherIfNeeded()
        startUsageRefreshLoopIfNeeded()
        startPulseLoopIfNeeded()
        statusMessage = "Connected to \(url.lastPathComponent): \(mergedProjects.count) projects found"
    }

    public func resetProjectsFolderAuthorization() {
        deletionGeneration &+= 1
        for (_, task) in projectSyncDebounceTasks {
            task.cancel()
        }
        projectSyncDebounceTasks.removeAll()
        projectSyncDebounceTaskTokens.removeAll()

        let removedProjectPaths = projects.map { proj in
            let norm = URL(fileURLWithPath: proj.path).resolvingSymlinksInPath().path
            return norm.hasSuffix("/") ? norm : norm + "/"
        }

        ProjectFolderAccessManager.shared.resetAuthorization()
        isProjectsFolderAuthorized = false
        projects = []
        selectedProjectId = nil
        projectMutationVersions.removeAll()

        // Preserve Global Core / Vault / Marketplace plugins while dropping project-local plugins.
        let retainedPlugins = plugins.filter { plugin in
            let pluginPath = URL(fileURLWithPath: plugin.path).resolvingSymlinksInPath().path
            return !removedProjectPaths.contains { prefix in
                pluginPath.hasPrefix(prefix) || pluginPath + "/" == prefix
            }
        }
        let retainedIds = Set(retainedPlugins.map(\.id))
        let retainedBundled = cachedBundledMCPEntries.filter { retainedIds.contains($0.key) }
        applyScannedPlugins(retainedPlugins, bundledEntries: retainedBundled)

        projectLocalSkills = [:]
        projectSafetyAudits = [:]
        projectRecommendations = [:]
        projectStackLabels = [:]
        driftIssues.removeAll { $0.scope.hasPrefix("project:") }
        navigationSelection = .masterVault
        statusMessage = "Projects folder authorization reset"

        if !PathConstants.isRunningUnderTests {
            let pScanner = self.pluginScanner
            Task { [weak self] in
                let (rescanned, bundled) = await Task.detached(priority: .utility) {
                    let p = pScanner.scanAllPlugins(projects: [])
                    let b = Self.computeBundledMCPEntries(for: p)
                    return (p, b)
                }.value
                guard let self, !Task.isCancelled, self.projects.isEmpty else { return }
                self.applyScannedPlugins(rescanned, bundledEntries: bundled)
            }
        }
    }

    // MARK: - Diagnostics & Proactive Guardrails

    public func refreshDiagnostics() async {
        let diag = self.diagnosticsService
        let curServers = self.servers
        let curGlobalS = self.globalServerIds
        let curSkills = self.skills
        let curGlobalSk = self.globalSkillIds
        let curProjects = self.projects
        let curPlugins = self.plugins
        let curGlobalP = self.globalPluginIds

        let (healthMap, drift) = await Task.detached(priority: .utility) {
            let health = diag.inspectAllServers(curServers)
            let driftReport = diag.detectDrift(
                servers: curServers,
                globalServerIds: curGlobalS,
                skills: curSkills,
                globalSkillIds: curGlobalSk,
                projects: curProjects,
                plugins: curPlugins,
                globalPluginIds: curGlobalP
            )
            return (health, driftReport.issues)
        }.value

        guard !Task.isCancelled else { return }
        self.mcpHealthByServerId = healthMap
        self.driftIssues = drift
    }

    public func refreshGuardrails() async {
        guard !isScanningGuardrails else { return }
        isScanningGuardrails = true
        defer { isScanningGuardrails = false }

        let diag = self.diagnosticsService
        let curServers = self.servers
        let curGlobalS = self.globalServerIds
        let curSkills = self.skills
        let curGlobalSk = self.globalSkillIds
        let curProjects = self.projects
        let curPlugins = self.plugins
        let curGlobalP = self.globalPluginIds
        let curUsage: ContextUsageSnapshot? = (self.contextUsage.lastUpdated == .distantPast) ? nil : self.contextUsage

        let issues = await Task.detached(priority: .utility) {
            diag.scanGuardrails(
                servers: curServers,
                globalServerIds: curGlobalS,
                skills: curSkills,
                globalSkillIds: curGlobalSk,
                projects: curProjects,
                plugins: curPlugins,
                globalPluginIds: curGlobalP,
                contextSnapshot: curUsage
            )
        }.value

        guard !Task.isCancelled else { return }
        self.guardrailIssues = issues
    }

    @discardableResult
    public func applyGuardrailFix(_ issue: GuardrailIssue) async -> GuardrailFixResult {
        markLocalWrite()
        let diag = self.diagnosticsService
        let result = await Task.detached(priority: .userInitiated) {
            diag.applyGuardrailFix(issue)
        }.value
        markLocalWrite()

        logSyncEvent(
            status: result.succeeded ? .success : .failure,
            category: .system,
            targetName: issue.category.rawValue,
            message: result.message,
            details: result.backupPath.map { "Backup: \($0)" }
        )
        statusMessage = result.message
        await refreshGuardrails()
        await refreshDiagnostics()
        return result
    }

    @discardableResult
    public func applyAllSafeGuardrailFixes() async -> [GuardrailFixResult] {
        let fixable = guardrailIssues.filter { $0.fixKind != nil }
        guard !fixable.isEmpty else { return [] }
        markLocalWrite()
        let diag = self.diagnosticsService

        let results = await Task.detached(priority: .userInitiated) {
            fixable.map { diag.applyGuardrailFix($0) }
        }.value
        markLocalWrite()

        let succeededCount = results.filter(\.succeeded).count
        let summary = "Applied \(succeededCount)/\(results.count) safe guardrail fix\(results.count == 1 ? "" : "es")"
        logSyncEvent(
            status: succeededCount == results.count ? .success : .warning,
            category: .system,
            targetName: "Health Guardrails",
            message: summary,
            details: results.map(\.message).joined(separator: "\n")
        )
        statusMessage = summary
        await refreshGuardrails()
        await refreshDiagnostics()
        return results
    }

    // MARK: - Stack Presets

    public func refreshPresets() async {
        let svc = self.stackPresetService
        let loaded = await Task.detached(priority: .utility) {
            svc.allPresets()
        }.value
        guard !Task.isCancelled else { return }
        self.stackPresets = loaded
    }

    public func applyStackPreset(_ preset: StackPreset, to project: ProjectProfile, replaceExisting: Bool = false) {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
        var updated = stackPresetService.apply(
            preset,
            to: projects[index],
            availableServers: servers,
            availableSkills: skills,
            availablePlugins: plugins,
            replaceExisting: replaceExisting
        )
        _ = deduplicateStandaloneMCPs(
            in: &updated.enabledMCPServerIds,
            againstEnabledPlugins: updated.enabledPluginIds
        )
        projects[index] = updated
        markProjectMutated(updated.id)
        triggerProjectSync(project: updated, debounceNanoseconds: 150_000_000)

        logSyncEvent(
            status: .info,
            category: .project,
            targetName: updated.name,
            message: "Applied stack preset '\(preset.name)'",
            details: "MCPs: \(updated.enabledMCPServerIds.count), Skills: \(updated.enabledSkillIds.count), Plugins: \(updated.enabledPluginIds.count)"
        )
        showPopoverFeedback(
            message: "Applied \(preset.name)",
            detail: "Synced \(updated.enabledMCPServerIds.count) MCP · \(updated.enabledSkillIds.count) Skills · \(updated.enabledPluginIds.count) Plugins",
            requiresChatReload: !updated.enabledMCPServerIds.isEmpty || !updated.enabledPluginIds.isEmpty
        )
    }

    @discardableResult
    public func saveCustomStackPreset(
        name: String,
        description: String,
        mcpIds: [String],
        skillIds: [String],
        pluginIds: [String],
        iconName: String = "square.stack.3d.up"
    ) async throws -> StackPreset {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw NSError(domain: "StackPreset", code: 1, userInfo: [NSLocalizedDescriptionKey: "Preset name cannot be empty"])
        }
        let normalizedId = SkillImportService.normalizeSkillId(trimmedName)
        let baseId = normalizedId.isEmpty ? "preset-\(UUID().uuidString.prefix(6).lowercased())" : normalizedId
        let safeId = StackPresetService.disambiguatedCustomPresetId(from: baseId)
        let preset = StackPreset(
            id: safeId,
            name: trimmedName,
            summary: description.trimmingCharacters(in: .whitespacesAndNewlines),
            iconName: iconName,
            isBuiltIn: false,
            mcpServerIds: Array(Set(mcpIds)).sorted(),
            skillIds: Array(Set(skillIds)).sorted(),
            pluginIds: Array(Set(pluginIds)).sorted()
        )

        let svc = self.stackPresetService
        markLocalWrite()
        try await Task.detached(priority: .userInitiated) {
            try svc.upsertCustomPreset(preset)
        }.value
        markLocalWrite()

        await refreshPresets()
        logSyncEvent(
            status: .success,
            category: .vault,
            targetName: preset.name,
            message: "Saved custom stack preset '\(preset.name)'"
        )
        statusMessage = "Saved custom preset '\(preset.name)'"
        return preset
    }

    public func deleteCustomStackPreset(id: String) async throws {
        guard !StackPresetService.builtInPresets.contains(where: { $0.id == id }) else { return }
        let svc = self.stackPresetService
        markLocalWrite()
        try await Task.detached(priority: .userInitiated) {
            try svc.deleteCustomPreset(id: id)
        }.value
        markLocalWrite()
        await refreshPresets()
        statusMessage = "Deleted custom preset '\(id)'"
    }

    // MARK: - Omni-Import

    @discardableResult
    public func importOmniCandidate(
        _ candidate: OmniImportCandidate,
        targetProject: ProjectProfile? = nil,
        enableGlobally: Bool = true,
        overwriteExistingSkill: Bool = false,
        customSkillId: String? = nil
    ) async throws -> OmniImportResult {
        switch candidate.payload {
        case .mcpServers(let importedServers):
            var savedIds: [String] = []
            for server in importedServers {
                guard PathConstants.isSafeResourceId(server.id) else {
                    throw SkillImportError.invalidOmniImport("Unsafe MCP server ID '\(server.id)'.")
                }
                if let existingIdx = servers.firstIndex(where: { $0.id == server.id }) {
                    servers[existingIdx] = server
                } else {
                    servers.append(server)
                }
                savedIds.append(server.id)
            }
            servers.sort { $0.name.lowercased() < $1.name.lowercased() }
            markLocalWrite()
            await vaultService.saveServers(servers)
            markLocalWrite()

            let serverMap = Dictionary(uniqueKeysWithValues: servers.map { ($0.id, $0) })
            if let targetProject, let projIdx = projects.firstIndex(where: { $0.id == targetProject.id }) {
                let bundled = cachedBundledMCPIndex(forEnabledPluginIds: projects[projIdx].enabledPluginIds)
                for id in savedIds where bundled.conflictingPluginId(for: id, server: serverMap[id]) == nil {
                    projects[projIdx].enabledMCPServerIds.insert(id)
                }
                markProjectMutated(projects[projIdx].id)
                triggerProjectSync(project: projects[projIdx], debounceNanoseconds: 0)
            } else if enableGlobally {
                let bundled = cachedBundledMCPIndex(forEnabledPluginIds: globalPluginIds)
                for id in savedIds where bundled.conflictingPluginId(for: id, server: serverMap[id]) == nil {
                    globalServerIds.insert(id)
                }
                triggerSync(debounceNanoseconds: 0)
            }

            let summary = savedIds.count == 1
                ? "Imported MCP server '\(savedIds[0])'"
                : "Imported \(savedIds.count) MCP servers"
            logSyncEvent(
                status: .success,
                category: .vault,
                targetName: targetProject?.name ?? "Master Vault",
                message: summary,
                details: savedIds.joined(separator: ", ")
            )
            statusMessage = summary
            return OmniImportResult(importedServerIds: savedIds, summary: summary)

        case .githubSkill(let parsed):
            return try await importOmniSkill(
                parsed: parsed,
                targetProject: targetProject,
                enableGlobally: enableGlobally,
                overwrite: overwriteExistingSkill,
                customSkillId: customSkillId
            )

        case .skillsRegistry(_, _, let skillName, let parsed):
            return try await importOmniSkill(
                parsed: parsed,
                targetProject: targetProject,
                enableGlobally: enableGlobally,
                overwrite: overwriteExistingSkill,
                customSkillId: customSkillId ?? skillName
            )
        }
    }

    private func importOmniSkill(
        parsed: ParsedGitHubSkillURL,
        targetProject: ProjectProfile?,
        enableGlobally: Bool,
        overwrite: Bool,
        customSkillId: String? = nil
    ) async throws -> OmniImportResult {
        var baseURL = parsed.repoCloneURL
        if baseURL.hasSuffix(".git") {
            baseURL = String(baseURL.dropLast(4))
        }
        let targetURL: String
        if let branch = parsed.branch, !branch.isEmpty {
            if let subpath = parsed.subpath, !subpath.isEmpty {
                targetURL = "\(baseURL)/tree/\(branch)/\(subpath)"
            } else {
                targetURL = "\(baseURL)/tree/\(branch)"
            }
        } else {
            // Leave branch nil so `git clone` uses the repo's default branch; `locateSkillDirectory` resolves `skills/<customId>`.
            targetURL = baseURL
        }

        let effectiveCustomId: String?
        if let customSkillId, !customSkillId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            effectiveCustomId = customSkillId
        } else {
            effectiveCustomId = parsed.suggestedSkillId
        }

        let imported = try await importVaultSkill(
            fromGitHubURL: targetURL,
            customId: effectiveCustomId,
            overwrite: overwrite
        )

        if let targetProject, let projIdx = projects.firstIndex(where: { $0.id == targetProject.id }) {
            projects[projIdx].enabledSkillIds.insert(imported.id)
            markProjectMutated(projects[projIdx].id)
            triggerProjectSync(project: projects[projIdx], debounceNanoseconds: 0)
        } else if enableGlobally {
            globalSkillIds.insert(imported.id)
            triggerSync(debounceNanoseconds: 0)
        }

        let summary = "Imported skill '\(imported.name)'"
        return OmniImportResult(importedSkillIds: [imported.id], summary: summary)
    }

    // MARK: - Skills & Zero-I/O Local Skills Cache

    public func reloadSkills(syncUpdatedSkillId: String? = nil) {
        invalidateSkillPreview(id: syncUpdatedSkillId)
        let scanner = self.skillScanner
        let aService = self.projectAuditService
        let curProjects = self.projects
        let curServers = self.servers
        let curPlugins = self.plugins
        Task { [weak self] in
            let (s, b, localSkillsDict, auditsDict) = await Task.detached(priority: .userInitiated) {
                let s = scanner.scanVaultSkills()
                let b = scanner.scanBuiltinSkills()
                let ls = scanner.scanAllProjectLocalSkills(projects: curProjects)
                var audits: [String: ProjectSafetyAudit] = [:]
                for p in curProjects {
                    audits[p.id] = aService.audit(project: p, servers: curServers, plugins: curPlugins)
                }
                return (s, b, ls, audits)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.skills = s
            self.builtinSkills = b
            self.projectLocalSkills = localSkillsDict
            self.projectSafetyAudits = auditsDict
            await self.refreshAllRecommendations()
            if let skillId = syncUpdatedSkillId {
                for proj in self.projects where proj.enabledSkillIds.contains(skillId) {
                    self.triggerProjectSync(project: proj, debounceNanoseconds: 150_000_000)
                }
            }
        }
    }

    /// Strict zero-I/O cache lookup safe to call inside SwiftUI `View.body`.
    /// Populate asynchronously via `loadData()` or `refreshProjectLocalSkills(for:)`.
    public func localSkills(for project: ProjectProfile) -> [SkillDefinition] {
        projectLocalSkills[project.id] ?? []
    }

    public func refreshProjectLocalSkills(for project: ProjectProfile) async {
        let scanner = self.skillScanner
        let path = project.path
        let scanned = await Task.detached(priority: .utility) {
            scanner.scanProjectLocalSkills(projectPath: path)
        }.value
        guard !Task.isCancelled else { return }
        projectLocalSkills[project.id] = scanned
    }

    public func refreshAllProjectLocalSkills() async {
        let scanner = self.skillScanner
        let curProjects = self.projects
        let scanned = await Task.detached(priority: .utility) {
            scanner.scanAllProjectLocalSkills(projects: curProjects)
        }.value
        guard !Task.isCancelled else { return }
        projectLocalSkills = scanned
    }

    public func safetyAudit(for project: ProjectProfile) -> ProjectSafetyAudit {
        projectSafetyAudits[project.id] ?? ProjectSafetyAudit.checking(for: project)
    }

    public func refreshSafetyAudit(for project: ProjectProfile) async {
        let service = self.projectAuditService
        let curServers = self.servers
        let curPlugins = self.plugins
        let audit = await Task.detached(priority: .utility) {
            service.audit(project: project, servers: curServers, plugins: curPlugins)
        }.value
        guard !Task.isCancelled else { return }
        self.projectSafetyAudits[project.id] = audit
    }

    public func refreshAllSafetyAudits() async {
        let service = self.projectAuditService
        let curProjects = self.projects
        let curServers = self.servers
        let curPlugins = self.plugins
        let audits = await Task.detached(priority: .utility) {
            var map: [String: ProjectSafetyAudit] = [:]
            for p in curProjects {
                map[p.id] = service.audit(project: p, servers: curServers, plugins: curPlugins)
            }
            return map
        }.value
        guard !Task.isCancelled else { return }
        self.projectSafetyAudits = audits
    }

    public func refreshAllRecommendations() async {
        let recService = self.recommendationService
        let curProjects = self.projects
        let curServers = self.servers
        let curGlobalS = self.globalServerIds
        let curSkills = self.skills
        let curGlobalSk = self.globalSkillIds
        let curLocalSk = self.projectLocalSkills
        let curPlugins = self.plugins
        let curGlobalP = self.globalPluginIds

        let (computedRecs, computedStacks) = await Task.detached(priority: .utility) {
            var map: [String: [ResourceRecommendation]] = [:]
            var stacks: [String: [String]] = [:]
            for proj in curProjects {
                let localIds = Set((curLocalSk[proj.id] ?? []).map(\.id))
                let stack = recService.inspectStack(at: proj.path)
                stacks[proj.id] = stack.stackLabels
                map[proj.id] = recService.buildRecommendations(
                    stack: stack,
                    project: proj,
                    availableServers: curServers,
                    globalServerIds: curGlobalS,
                    availableSkills: curSkills,
                    globalSkillIds: curGlobalSk,
                    projectLocalSkillIds: localIds,
                    availablePlugins: curPlugins,
                    globalPluginIds: curGlobalP
                )
            }
            return (map, stacks)
        }.value
        self.projectRecommendations = computedRecs
        self.projectStackLabels = computedStacks
    }

    public func refreshRecommendations(for projectId: String) async {
        guard let proj = projects.first(where: { $0.id == projectId }) else { return }
        let recService = self.recommendationService
        let curServers = self.servers
        let curGlobalS = self.globalServerIds
        let curSkills = self.skills
        let curGlobalSk = self.globalSkillIds
        let localIds = Set((self.projectLocalSkills[proj.id] ?? []).map(\.id))
        let curPlugins = self.plugins
        let curGlobalP = self.globalPluginIds

        let (recs, labels) = await Task.detached(priority: .utility) {
            let stack = recService.inspectStack(at: proj.path)
            let built = recService.buildRecommendations(
                stack: stack,
                project: proj,
                availableServers: curServers,
                globalServerIds: curGlobalS,
                availableSkills: curSkills,
                globalSkillIds: curGlobalSk,
                projectLocalSkillIds: localIds,
                availablePlugins: curPlugins,
                globalPluginIds: curGlobalP
            )
            return (built, stack.stackLabels)
        }.value
        self.projectRecommendations[proj.id] = recs
        self.projectStackLabels[proj.id] = labels
    }

    public func dismissedRecommendationCount(for projectId: String) -> Int {
        projects.first(where: { $0.id == projectId })?.dismissedRecommendationKeys.count ?? 0
    }

    public func enableRecommendedResource(_ rec: ResourceRecommendation, for projectId: String) {
        enableRecommendations([rec], for: projectId)
    }

    public func enableRecommendations(_ recs: [ResourceRecommendation], for projectId: String) {
        guard !recs.isEmpty, let index = projects.firstIndex(where: { $0.id == projectId }) else { return }
        var enabledKeys: Set<String> = []

        // 1. Enable recommended plugins and skills first so MCP deduplication sees the complete enabled plugin set.
        for rec in recs {
            switch rec.kind {
            case .plugin:
                projects[index].enabledPluginIds.insert(rec.id)
                enabledKeys.insert(rec.uniqueKey)
            case .skill:
                projects[index].enabledSkillIds.insert(rec.id)
                enabledKeys.insert(rec.uniqueKey)
            case .mcp:
                break
            }
        }

        // 2. Enable recommended MCPs only when not already bundled by an enabled plugin, then deduplicate existing MCPs.
        let bundled = cachedBundledMCPIndex(forEnabledPluginIds: projects[index].enabledPluginIds)
        let serverMap = Dictionary(uniqueKeysWithValues: servers.map { ($0.id, $0) })
        for rec in recs where rec.kind == .mcp {
            if bundled.conflictingPluginId(for: rec.id, server: serverMap[rec.id]) == nil {
                projects[index].enabledMCPServerIds.insert(rec.id)
            }
            enabledKeys.insert(rec.uniqueKey)
        }
        _ = deduplicateStandaloneMCPs(
            in: &projects[index].enabledMCPServerIds,
            againstEnabledPlugins: projects[index].enabledPluginIds
        )

        projectRecommendations[projectId]?.removeAll { enabledKeys.contains($0.uniqueKey) }
        markProjectMutated(projectId)
        triggerProjectSync(project: projects[index], debounceNanoseconds: 150_000_000)

        let pluginIdsWithMCP = Set(plugins.filter(\.hasMCP).map(\.id))
        let touchesMCP = recs.contains { rec in
            rec.kind == .mcp || (rec.kind == .plugin && pluginIdsWithMCP.contains(rec.id))
        }
        if recs.count == 1, let first = recs.first {
            showPopoverFeedback(
                message: "Synced · \(first.name) enabled",
                detail: touchesMCP ? "Start a new chat to load MCP tools" : "Active immediately — no chat restart needed",
                requiresChatReload: touchesMCP
            )
        } else {
            showPopoverFeedback(
                message: "Synced · \(recs.count) tools enabled",
                detail: touchesMCP ? "Skills active now · new chat for MCPs" : "All enabled skills active immediately",
                requiresChatReload: touchesMCP
            )
        }
    }

    public func enableAllRecommendations(for projectId: String) {
        guard let recs = projectRecommendations[projectId], !recs.isEmpty else { return }
        enableRecommendations(recs, for: projectId)
    }

    public func dismissRecommendation(_ rec: ResourceRecommendation, for projectId: String) {
        guard let index = projects.firstIndex(where: { $0.id == projectId }) else { return }
        projects[index].dismissedRecommendationKeys.insert(rec.uniqueKey)
        projectRecommendations[projectId]?.removeAll { $0.uniqueKey == rec.uniqueKey }
        markProjectMutated(projectId)
        lastLocalChangeDate = Date()
        let curProjects = projects
        statusMessage = "Dismissed suggestion '\(rec.name)' for \(projects[index].name)"
        Task { [weak self] in
            guard let self else { return }
            await self.vaultService.saveProjects(curProjects)
            self.markLocalWrite()
        }
    }

    public func resetDismissedRecommendations(for projectId: String) {
        guard let index = projects.firstIndex(where: { $0.id == projectId }) else { return }
        guard !projects[index].dismissedRecommendationKeys.isEmpty else { return }
        projects[index].dismissedRecommendationKeys.removeAll()
        markProjectMutated(projectId)
        lastLocalChangeDate = Date()
        let curProjects = projects
        let projName = projects[index].name
        statusMessage = "Restored dismissed suggestions for \(projName)"
        Task { [weak self] in
            guard let self else { return }
            await self.vaultService.saveProjects(curProjects)
            self.markLocalWrite()
            await self.refreshRecommendations(for: projectId)
        }
    }

    @discardableResult
    public func applyDetectedWorkspace(
        path: String,
        source: String = "auto",
        forceEvenIfAutoFollowOff: Bool = false,
        updateNavigationIfNotProject: Bool = true
    ) -> ProjectProfile? {
        guard autoFollowWorkspace || forceEvenIfAutoFollowOff else { return nil }
        let canonical = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let sortedByDepth = projects.sorted {
            URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path.count >
            URL(fileURLWithPath: $1.path).resolvingSymlinksInPath().path.count
        }
        guard let matched = sortedByDepth.first(where: { proj in
            let projCanonical = URL(fileURLWithPath: proj.path).resolvingSymlinksInPath().path
            return canonical == projCanonical || canonical.hasPrefix(projCanonical + "/")
        }) else {
            return nil
        }

        selectedProjectId = matched.id
        activeWorkspaceSource = source
        if updateNavigationIfNotProject {
            if case .project = navigationSelection {
                navigationSelection = .project(matched.id)
            }
        }
        return matched
    }

    public func reloadFromVaultAfterCLI(preferredProjectPath: String? = nil, source: String = "cli") async {
        lastLocalChangeDate = Date()
        cancelAllSyncTasksForMutation()
        await loadData()
        if let preferredProjectPath, !preferredProjectPath.isEmpty {
            _ = applyDetectedWorkspace(path: preferredProjectPath, source: source)
        }
    }

    public func registerProjectFolder(at url: URL) async {
        let canonicalURL = url.resolvingSymlinksInPath()
        let path = canonicalURL.path
        let name = canonicalURL.lastPathComponent

        guard FileManager.default.fileExists(atPath: path) else {
            statusMessage = "Project folder does not exist at the specified path"
            return
        }

        if let existing = projects.first(where: {
            URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path == path
        }) {
            selectedProjectId = existing.id
            navigationSelection = .project(existing.id)
            statusMessage = "Project '\(existing.name)' is already registered"
            return
        }

        let pScanner = self.pluginScanner
        let sScanner = self.skillScanner
        let aService = self.projectAuditService
        let curServers = self.servers
        let curPlugins = self.plugins
        let existingIds = Set(projects.map(\.id))
        let uniqueId = existingIds.contains(name)
            ? "\(name)_\(PathConstants.stableShortHash(path, length: 6))"
            : name
        let (newProject, scannedLocalSkills, auditForProject) = await Task.detached(priority: .userInitiated) { () -> (ProjectProfile, [SkillDefinition], ProjectSafetyAudit) in
            var proj = ProjectProfile(id: uniqueId, name: name, path: path)
            let fm = FileManager.default

            // Scan local plugins and standalone agy-manager MCP servers in the newly imported project
            let pluginsDir = canonicalURL.appendingPathComponent(".agents/plugins", isDirectory: true)
            if let pluginFolders = try? fm.contentsOfDirectory(at: pluginsDir, includingPropertiesForKeys: nil) {
                for pluginFolder in pluginFolders where !pluginFolder.lastPathComponent.hasPrefix(".") {
                    let pluginName = pluginFolder.lastPathComponent
                    guard PathConstants.isSafeResourceId(pluginName) else { continue }
                    if pluginName == "agy-manager" {
                        let mcpFile = pluginFolder.appendingPathComponent("mcp_config.json")
                        if let data = try? Data(contentsOf: mcpFile),
                           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                           let servers = json["mcpServers"] as? [String: Any] {
                            for serverKey in servers.keys where PathConstants.isSafeResourceId(serverKey) {
                                proj.enabledMCPServerIds.insert(serverKey)
                            }
                        }
                    } else {
                        proj.enabledPluginIds.insert(pluginName)
                    }
                }
            }
            proj.enabledPluginIds.formUnion(SyncEngine.readManifestPluginIds(at: canonicalURL))

            // Scan local skills in the newly imported project
            let skillsDir = canonicalURL.appendingPathComponent(".agents/skills", isDirectory: true)
            if let skillFolders = try? fm.contentsOfDirectory(at: skillsDir, includingPropertiesForKeys: nil) {
                for skillFolder in skillFolders where !skillFolder.lastPathComponent.hasPrefix(".") {
                    let skillName = skillFolder.lastPathComponent
                    guard PathConstants.isSafeResourceId(skillName) else { continue }
                    proj.enabledSkillIds.insert(skillName)
                }
            }
            proj.enabledSkillIds.formUnion(SyncEngine.readManifestSkillIds(at: canonicalURL))

            let localSkills = sScanner.scanProjectLocalSkills(projectPath: path)
            let audit = aService.audit(project: proj, servers: curServers, plugins: curPlugins)
            return (proj, localSkills, audit)
        }.value

        projects.append(newProject)
        projects.sort(by: ProjectProfile.persistedSortComparator)
        projectLocalSkills[newProject.id] = scannedLocalSkills
        projectSafetyAudits[newProject.id] = auditForProject
        markLocalWrite()
        await vaultService.saveProjects(projects)
        markLocalWrite()

        let allProjects = self.projects
        let (rescannedPlugins, bundledEntries) = await Task.detached(priority: .userInitiated) {
            let p = pScanner.scanAllPlugins(projects: allProjects)
            let bundled = Self.computeBundledMCPEntries(for: p)
            return (p, bundled)
        }.value
        self.applyScannedPlugins(rescannedPlugins, bundledEntries: bundledEntries)

        let (rescannedServers, _) = await vaultService.scanAndIngestServers(projects: allProjects)
        self.servers = rescannedServers
        await refreshSafetyAudit(for: newProject)
        await refreshRecommendations(for: newProject.id)

        isProjectsFolderAuthorized = true
        selectedProjectId = newProject.id
        navigationSelection = .project(newProject.id)
        statusMessage = "Imported project '\(name)'"
    }

    public func newProjectDialog() {
        WindowRouter.dismissPopover()
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.title = "New Antigravity Project"
        panel.prompt = "Create"
        panel.message = "Choose a location and name for your new Antigravity workspace"
        panel.nameFieldStringValue = "new-project"
        panel.canCreateDirectories = true
        panel.directoryURL = ProjectFolderAccessManager.shared.targetDirectoryURL
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                Task {
                    await registerProjectFolder(at: url)
                }
            } catch {
                statusMessage = "Error creating project: \(error.localizedDescription)"
            }
        }
    }

    public func openProjectDialog() {
        WindowRouter.dismissPopover()
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "Import Project"
        panel.prompt = "Import Project"
        panel.message = "Select a project folder to register in Antigravity Manager"
        panel.directoryURL = ProjectFolderAccessManager.shared.targetDirectoryURL
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await registerProjectFolder(at: url)
            }
        }
    }

    // MARK: - External Application Launching

    public func openProjectInTerminal(_ project: ProjectProfile) {
        openTerminal(for: project.path)
    }

    public func openTerminal(for projectPath: String) {
        let trimmed = projectPath.trimmingCharacters(in: .whitespacesAndNewlines)
        var isDir: ObjCBool = false
        guard !trimmed.isEmpty,
              FileManager.default.fileExists(atPath: trimmed, isDirectory: &isDir),
              isDir.boolValue else {
            statusMessage = "Project folder does not exist at the specified path"
            return
        }

        let projectURL = URL(fileURLWithPath: trimmed)
        let terminalURL = preferredTerminal.resolveApplicationURL()

        // Never launch external terminal apps or trigger LaunchServices UI during unit tests
        guard !PathConstants.isRunningUnderTests else {
            statusMessage = "Terminal ready for: \(projectURL.lastPathComponent)"
            return
        }

        let config = NSWorkspace.OpenConfiguration()
        config.promptsUserIfNeeded = false
        NSWorkspace.shared.open([projectURL], withApplicationAt: terminalURL, configuration: config) { [weak self] _, error in
            guard let error else { return }
            let message = error.localizedDescription
            Task { @MainActor [weak self] in
                self?.statusMessage = "Error opening Terminal: \(message)"
            }
        }
    }

    // MARK: - Vault Skill Creation

    /// Formats a YAML frontmatter key/value safely, escaping quotes, colons, special YAML syntax, and newlines.
    public nonisolated static func yamlFrontmatterField(key: String, value: String, allowMultiline: Bool = false) -> String {
        let normalized = value
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        if normalized.contains("\n") {
            if allowMultiline {
                let indented = normalized
                    .split(separator: "\n", omittingEmptySubsequences: false)
                    .map { "  \($0)" }
                    .joined(separator: "\n")
                return "\(key): >-\n\(indented)"
            } else {
                let collapsed = normalized
                    .split(separator: "\n", omittingEmptySubsequences: true)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .joined(separator: " ")
                return "\(key): \(yamlDoubleQuotedScalar(collapsed))"
            }
        }

        if needsYAMLQuoting(normalized) {
            return "\(key): \(yamlDoubleQuotedScalar(normalized))"
        }
        return "\(key): \(normalized)"
    }

    private nonisolated static func needsYAMLQuoting(_ value: String) -> Bool {
        if value.isEmpty { return true }
        if value != value.trimmingCharacters(in: .whitespacesAndNewlines) { return true }
        let lower = value.lowercased()
        if ["true", "false", "null", "~", "yes", "no", "on", "off"].contains(lower) {
            return true
        }
        if let first = value.first, "-?:,[]{}#&*!|>'\"%@`".contains(first) {
            return true
        }
        if value.contains(": ") || value.hasSuffix(":") || value.contains(" #")
            || value.contains("\"") || value.contains("'")
            || value.contains("\\") || value.contains("\t")
            || value.contains("{") || value.contains("}")
            || value.contains("[") || value.contains("]")
            || value.contains("---") {
            return true
        }
        return false
    }

    private nonisolated static func yamlDoubleQuotedScalar(_ value: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(value.count + 4)
        escaped.append("\"")
        for ch in value {
            switch ch {
            case "\\": escaped.append("\\\\")
            case "\"": escaped.append("\\\"")
            case "\n": escaped.append("\\n")
            case "\r": escaped.append("\\r")
            case "\t": escaped.append("\\t")
            default: escaped.append(ch)
            }
        }
        escaped.append("\"")
        return escaped
    }

    @discardableResult
    public func createVaultSkill(
        id: String,
        name: String,
        description: String,
        category: String? = nil,
        initialContent: String? = nil
    ) async throws -> SkillDefinition {
        let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
        guard !cleanId.isEmpty else {
            throw NSError(domain: "SkillCreation", code: 1, userInfo: [NSLocalizedDescriptionKey: "Skill ID cannot be empty"])
        }
        guard PathConstants.isSafeResourceId(cleanId) else {
            throw NSError(domain: "SkillCreation", code: 3, userInfo: [NSLocalizedDescriptionKey: "Skill ID cannot contain path separators or traversal segments"])
        }

        let folderURL = PathConstants.vaultSkillsDirectory.appendingPathComponent(cleanId, isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: folderURL.path) {
            throw NSError(domain: "SkillCreation", code: 2, userInfo: [NSLocalizedDescriptionKey: "Skill with ID '\(cleanId)' already exists in Master Vault"])
        }

        try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)

        let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? cleanId : name
        let skillCategory = category ?? SkillDefinition.guessCategory(for: cleanId)

        let markdown: String
        if let initialContent, !initialContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            markdown = initialContent
        } else {
            let nameField = Self.yamlFrontmatterField(key: "name", value: displayName, allowMultiline: false)
            let descField = Self.yamlFrontmatterField(key: "description", value: description, allowMultiline: true)
            markdown = """
            ---
            \(nameField)
            \(descField)
            ---

            # \(displayName)

            \(description)

            ## Overview
            Instructions and guidelines for this skill.
            """
        }

        let skillFile = folderURL.appendingPathComponent("SKILL.md")
        markLocalWrite()
        try markdown.write(to: skillFile, atomically: true, encoding: .utf8)
        markLocalWrite()

        let newSkill = SkillDefinition(
            id: cleanId,
            name: displayName,
            description: description,
            category: skillCategory,
            path: folderURL.path,
            origin: .vault
        )

        // Instant reactivity in memory
        invalidateSkillPreview(id: cleanId)
        skills.removeAll { $0.id == cleanId }
        skills.append(newSkill)
        skills.sort { $0.name.lowercased() < $1.name.lowercased() }

        reloadSkills(syncUpdatedSkillId: cleanId)

        logSyncEvent(
            status: .success,
            category: .vault,
            targetName: displayName,
            message: "Created new skill '\(cleanId)' in Master Vault"
        )
        statusMessage = "Created skill '\(displayName)'"
        return newSkill
    }

    @discardableResult
    public func importVaultSkill(
        fromFolder folderURL: URL,
        customId: String? = nil,
        overwrite: Bool = false
    ) async throws -> SkillDefinition {
        markLocalWrite()
        let imported = try skillImportService.importFromLocalFolder(
            sourceURL: folderURL,
            customId: customId,
            overwrite: overwrite
        )
        markLocalWrite()
        finalizeImportedSkill(imported, sourceLabel: folderURL.lastPathComponent)
        return imported
    }

    @discardableResult
    public func importVaultSkill(
        fromGitHubURL rawURL: String,
        customId: String? = nil,
        overwrite: Bool = false
    ) async throws -> SkillDefinition {
        markLocalWrite()
        let imported = try await skillImportService.importFromGitHubURL(
            rawURL,
            customId: customId,
            overwrite: overwrite
        )
        markLocalWrite()
        finalizeImportedSkill(imported, sourceLabel: rawURL)
        return imported
    }

    private func finalizeImportedSkill(_ imported: SkillDefinition, sourceLabel: String) {
        invalidateSkillPreview(id: imported.id)
        skills.removeAll { $0.id == imported.id }
        skills.append(imported)
        skills.sort { $0.name.lowercased() < $1.name.lowercased() }
        reloadSkills(syncUpdatedSkillId: imported.id)
        logSyncEvent(
            status: .success,
            category: .vault,
            targetName: imported.name,
            message: "Imported skill '\(imported.id)' into Master Vault",
            details: "Source: \(sourceLabel)"
        )
        statusMessage = "Imported skill '\(imported.name)'"
    }

    // MARK: - Copy Project Setup
    public func copySetup(
        from sourceProjectId: String,
        to targetProjectId: String,
        mode: CopySetupMode = .merge
    ) {
        guard sourceProjectId != targetProjectId,
              let sourceProject = projects.first(where: { $0.id == sourceProjectId }),
              let targetIndex = projects.firstIndex(where: { $0.id == targetProjectId }) else {
            return
        }

        switch mode {
        case .merge:
            projects[targetIndex].enabledMCPServerIds.formUnion(sourceProject.enabledMCPServerIds)
            projects[targetIndex].enabledSkillIds.formUnion(sourceProject.enabledSkillIds)
            projects[targetIndex].enabledPluginIds.formUnion(sourceProject.enabledPluginIds)
        case .replace:
            projects[targetIndex].enabledMCPServerIds = sourceProject.enabledMCPServerIds
            projects[targetIndex].enabledSkillIds = sourceProject.enabledSkillIds
            projects[targetIndex].enabledPluginIds = sourceProject.enabledPluginIds
        }

        _ = deduplicateStandaloneMCPs(
            in: &projects[targetIndex].enabledMCPServerIds,
            againstEnabledPlugins: projects[targetIndex].enabledPluginIds
        )

        let updatedTarget = projects[targetIndex]
        markProjectMutated(updatedTarget.id)
        triggerProjectSync(project: updatedTarget, debounceNanoseconds: 0)
        logSyncEvent(
            status: .info,
            category: .project,
            targetName: updatedTarget.name,
            message: "Copied setup from '\(sourceProject.name)' (\(mode.rawValue))",
            details: "MCPs: \(updatedTarget.enabledMCPServerIds.count), Skills: \(updatedTarget.enabledSkillIds.count), Plugins: \(updatedTarget.enabledPluginIds.count)"
        )
        statusMessage = "Copied setup from '\(sourceProject.name)' to '\(updatedTarget.name)'"
    }

    // MARK: - MCP Server Management
    public func saveServer(_ server: MCPServerDefinition, enableGlobally: Bool = false) async {
        guard PathConstants.isSafeResourceId(server.id) else {
            statusMessage = "Invalid MCP server ID"
            return
        }
        if let index = servers.firstIndex(where: { $0.id == server.id }) {
            servers[index] = server
        } else {
            servers.append(server)
            servers.sort { $0.name.lowercased() < $1.name.lowercased() }
        }

        if enableGlobally {
            let bundled = cachedBundledMCPIndex(forEnabledPluginIds: globalPluginIds)
            if bundled.conflictingPluginId(for: server.id, server: server) == nil {
                globalServerIds.insert(server.id)
            }
        }

        markLocalWrite()
        await vaultService.saveServers(servers)
        markLocalWrite()
        triggerSync(debounceNanoseconds: 0)

        logSyncEvent(
            status: .success,
            category: .vault,
            targetName: server.name,
            message: "Saved MCP server '\(server.id)' to Master Vault"
        )
        statusMessage = "Saved MCP server '\(server.name)'"
    }

    // MARK: - Configuration Backups
    @discardableResult
    public func createManualConfigBackup() async -> URL? {
        if let snapshotURL = await syncEngine.createConfigSnapshotIfNeeded(force: true) {
            logSyncEvent(
                status: .success,
                category: .system,
                targetName: "Config Backup",
                message: "Created configuration snapshot '\(snapshotURL.lastPathComponent)'",
                details: snapshotURL.path
            )
            statusMessage = "Backup created: \(snapshotURL.lastPathComponent)"
            return snapshotURL
        } else {
            statusMessage = "Failed to create configuration backup"
            return nil
        }
    }
}
