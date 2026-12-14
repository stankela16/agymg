import SwiftUI
import AppKit

private struct HarnessDetectionStatus: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let displayPaths: String
    let revealURL: URL
    let isDetected: Bool
}

private struct ConfigSnapshotSummary: Identifiable, Equatable, Sendable {
    let id: String
    let url: URL
    let createdAt: Date?
    let trigger: String
    let files: [String]

    var isPreFirstSync: Bool {
        trigger == "pre-first-sync"
    }

    var formattedTimestamp: String {
        if let createdAt {
            return createdAt.formatted(date: .abbreviated, time: .shortened)
        }
        return id.replacingOccurrences(of: "snapshot-", with: "")
    }
}

private struct VaultTabDiskMetadata: Equatable, Sendable {
    let authorizedProjectsURL: URL?
    let projectsDisplayPath: String
    let harnesses: [HarnessDetectionStatus]
    let snapshots: [ConfigSnapshotSummary]
    let logFileExists: Bool
}

public struct SettingsVaultTab: View {
    @Bindable var state: AppState

    @State private var metadata: VaultTabDiskMetadata? = nil
    @State private var isCreatingBackup: Bool = false
    @State private var isRestoringSnapshot: Bool = false
    @State private var snapshotPendingRestore: ConfigSnapshotSummary? = nil
    @State private var actionFeedback: (message: String, isError: Bool)? = nil

    public init(state: AppState) {
        self.state = state
    }

    public var body: some View {
        Form {
            projectsRootSection
            syncedHarnessesSection
            snapshotsAndLogsSection
        }
        .formStyle(.grouped)
        .task {
            await refreshDiskMetadata()
        }
        .onChange(of: state.isProjectsFolderAuthorized) { _, _ in
            Task {
                await refreshDiskMetadata()
            }
        }
        .alert(
            "Restore Configuration Snapshot?",
            isPresented: Binding(
                get: { snapshotPendingRestore != nil },
                set: { if !$0 { snapshotPendingRestore = nil } }
            ),
            presenting: snapshotPendingRestore
        ) { snapshot in
            Button("Restore Snapshot", role: .destructive) {
                Task {
                    await restoreSnapshot(snapshot)
                }
            }
            Button("Cancel", role: .cancel) {
                snapshotPendingRestore = nil
            }
        } message: { snapshot in
            Text("Restores \(snapshot.files.count) backed-up config \(snapshot.files.count == 1 ? "file" : "files") from \(snapshot.formattedTimestamp). A safety snapshot of your current configuration will be saved first.")
        }
    }

    // MARK: - Projects Root

    private var projectsRootSection: some View {
        Section("Projects Root") {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                        HStack(spacing: DesignTokens.Spacing.xs) {
                            Text("Projects Folder")
                                .font(DesignTokens.Typography.rowTitle)
                                .foregroundStyle(DesignTokens.ink)
                            connectionBadge
                        }

                        Text(metadata?.projectsDisplayPath ?? "Checking folder…")
                            .font(DesignTokens.Typography.code)
                            .foregroundStyle(DesignTokens.inkSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: DesignTokens.Spacing.xs)

                    Button(metadata?.authorizedProjectsURL != nil ? "Change Folder…" : "Connect Folder…") {
                        Task {
                            let updated = await state.authorizeProjectsFolder()
                            if updated {
                                await refreshDiskMetadata()
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Choose your root projects folder")
                    .accessibilityLabel(metadata?.authorizedProjectsURL != nil ? "Change Projects Folder" : "Connect Projects Folder")

                    Button("Reveal in Finder") {
                        revealProjectsFolder()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(metadata?.authorizedProjectsURL == nil)
                    .help("Reveal projects folder in Finder")
                    .accessibilityLabel("Reveal Projects Folder in Finder")
                }

                Text("Project skills and plugins sync as workspace-local `.agymg-managed` copies with atomic sync and `.git/info/exclude` protection, keeping git repositories clean.")
                    .font(DesignTokens.Typography.rowSubtitle)
                    .foregroundStyle(DesignTokens.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var connectionBadge: some View {
        let connected = metadata?.authorizedProjectsURL != nil
        let color = connected ? DesignTokens.Colors.statusSuccess : DesignTokens.Colors.statusWarning
        let label = connected ? "Connected" : "Not Connected"
        return HStack(spacing: DesignTokens.Spacing.xxs) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(DesignTokens.Typography.metaMedium)
                .foregroundStyle(color)
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, DesignTokens.Spacing.xxs)
        .background(color.opacity(0.12))
        .clipShape(Capsule())
    }

    // MARK: - Synced Harnesses

    private var syncedHarnessesSection: some View {
        Section {
            if let harnesses = metadata?.harnesses {
                ForEach(harnesses) { harness in
                    HStack(spacing: DesignTokens.Spacing.sm) {
                        Circle()
                            .fill(harness.isDetected ? DesignTokens.Colors.statusSuccess : DesignTokens.Colors.statusInactive)
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                            Text(harness.name)
                                .font(DesignTokens.Typography.rowTitle)
                                .foregroundStyle(DesignTokens.ink)
                            Text(harness.displayPaths)
                                .font(DesignTokens.Typography.code)
                                .foregroundStyle(DesignTokens.inkSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer(minLength: DesignTokens.Spacing.xs)

                        Text(harness.isDetected ? "Detected" : "Not Found")
                            .font(DesignTokens.Typography.metaMedium)
                            .foregroundStyle(harness.isDetected ? DesignTokens.Colors.statusSuccess : DesignTokens.inkTertiary)
                            .padding(.horizontal, DesignTokens.Spacing.xs)
                            .padding(.vertical, 2)
                            .background(harness.isDetected ? DesignTokens.Colors.statusSuccessBg : DesignTokens.surfaceContainer)
                            .clipShape(Capsule())

                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([harness.revealURL])
                        } label: {
                            Image(systemName: "folder")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.borderless)
                        .disabled(!harness.isDetected)
                        .help("Reveal \(harness.name) config in Finder")
                        .accessibilityLabel("Reveal \(harness.name) in Finder")
                    }
                    .accessibilityElement(children: .contain)
                }
            } else {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Detecting installed harnesses…")
                        .font(DesignTokens.Typography.rowSubtitle)
                        .foregroundStyle(DesignTokens.inkSecondary)
                }
            }
        } header: {
            Text("Synced Harnesses")
        } footer: {
            Text("Global configs stay synchronized across Antigravity, Claude Code, and OpenCode. Project-scoped `.agents/skills/` and `.agents/plugins/` use atomic `.agymg-managed` copies hidden via `.git/info/exclude`.")
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(DesignTokens.inkSecondary)
        }
    }

    // MARK: - Snapshots & Logs

    private var snapshotsAndLogsSection: some View {
        Section("Snapshots & Logs") {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Button {
                        Task {
                            await createBackupSnapshot()
                        }
                    } label: {
                        HStack(spacing: DesignTokens.Spacing.xxs) {
                            if isCreatingBackup {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "clock.arrow.circlepath")
                            }
                            Text("Create Backup Snapshot")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isCreatingBackup || isRestoringSnapshot)
                    .help("Save a timestamped snapshot of your Vault and harness configs")
                    .accessibilityLabel("Create Backup Snapshot")

                    Spacer(minLength: DesignTokens.Spacing.xs)

                    Button("Open Vault Folder") {
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: PathConstants.vaultDirectory.path)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Reveal ~/.gemini/manager-vault in Finder")
                    .accessibilityLabel("Open Vault Folder in Finder")

                    Button("Open Log File") {
                        openLogFile()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Open agymg.log in your default log viewer")
                    .accessibilityLabel("Open Log File")
                }

                if let feedback = actionFeedback {
                    HStack(spacing: DesignTokens.Spacing.xxs) {
                        Image(systemName: feedback.isError ? "exclamationmark.circle" : "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(feedback.isError ? DesignTokens.Colors.statusError : DesignTokens.Colors.statusSuccess)
                        Text(feedback.message)
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(feedback.isError ? DesignTokens.Colors.statusError : DesignTokens.inkSecondary)
                    }
                }
            }

            if let snapshots = metadata?.snapshots {
                if snapshots.isEmpty {
                    Text("No snapshots yet. agymg automatically creates a backup before its first sync.")
                        .font(DesignTokens.Typography.rowSubtitle)
                        .foregroundStyle(DesignTokens.inkSecondary)
                } else {
                    ForEach(snapshots.prefix(5)) { snapshot in
                        HStack(spacing: DesignTokens.Spacing.xs) {
                            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                                HStack(spacing: DesignTokens.Spacing.xs) {
                                    Text(snapshot.formattedTimestamp)
                                        .font(DesignTokens.Typography.rowTitleCompact)
                                        .foregroundStyle(DesignTokens.ink)
                                    Text(snapshot.isPreFirstSync ? "Pre-Sync" : "Manual")
                                        .font(DesignTokens.Typography.metaMedium)
                                        .foregroundStyle(snapshot.isPreFirstSync ? Color.accentColor : DesignTokens.inkSecondary)
                                        .padding(.horizontal, DesignTokens.Spacing.xs)
                                        .padding(.vertical, DesignTokens.Spacing.xxs)
                                        .background(snapshot.isPreFirstSync ? Color.accentColor.opacity(0.12) : DesignTokens.surfaceContainer)
                                        .clipShape(Capsule())
                                }

                                Text("\(snapshot.files.count) \(snapshot.files.count == 1 ? "file" : "files") · \(snapshot.id)")
                                    .font(DesignTokens.Typography.meta)
                                    .foregroundStyle(DesignTokens.inkSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer(minLength: DesignTokens.Spacing.xs)

                            Button {
                                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: snapshot.url.path)
                            } label: {
                                Image(systemName: "folder")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .buttonStyle(.borderless)
                            .help("Reveal snapshot in Finder")
                            .accessibilityLabel("Reveal snapshot \(snapshot.formattedTimestamp) in Finder")

                            Button("Restore…") {
                                snapshotPendingRestore = snapshot
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(snapshot.files.isEmpty || isRestoringSnapshot)
                            .help("Restore config files from this snapshot")
                            .accessibilityLabel("Restore snapshot from \(snapshot.formattedTimestamp)")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Actions & Async Disk Inspection

    private func revealProjectsFolder() {
        guard let url = metadata?.authorizedProjectsURL else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: url.path)
    }

    private func openLogFile() {
        let logFile = PathConstants.vaultLogFile
        let logsDir = PathConstants.vaultLogsDirectory
        Task {
            let exists = await Task.detached(priority: .userInitiated) { () -> Bool in
                let fm = FileManager.default
                if fm.fileExists(atPath: logFile.path) {
                    return true
                }
                try? fm.createDirectory(at: logsDir, withIntermediateDirectories: true)
                return false
            }.value
            if exists {
                NSWorkspace.shared.open(logFile)
            } else {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: logsDir.path)
            }
        }
    }

    private func createBackupSnapshot() async {
        isCreatingBackup = true
        defer { isCreatingBackup = false }
        if let createdURL = await state.createManualConfigBackup() {
            actionFeedback = ("Snapshot saved: \(createdURL.lastPathComponent)", false)
        } else {
            actionFeedback = ("Could not create backup snapshot.", true)
        }
        await refreshDiskMetadata()
    }

    private func restoreSnapshot(_ snapshot: ConfigSnapshotSummary) async {
        snapshotPendingRestore = nil
        isRestoringSnapshot = true
        defer { isRestoringSnapshot = false }

        // Take a safety backup before overwriting current configs.
        _ = await state.createManualConfigBackup()

        let snapshotURL = snapshot.url
        state.markLocalWrite()
        let restoredResult = await Task.detached(priority: .userInitiated) {
            Self.performSnapshotRestore(from: snapshotURL)
        }.value
        state.markLocalWrite()

        if restoredResult.restoredCount > 0 {
            await state.loadData()
            state.logSyncEvent(
                status: .success,
                category: .system,
                targetName: "Config Restore",
                message: "Restored \(restoredResult.restoredCount) config file(s) from \(snapshot.id)",
                details: restoredResult.restoredFiles.joined(separator: ", ")
            )
            state.statusMessage = "Restored snapshot \(snapshot.formattedTimestamp)"
            actionFeedback = ("Restored \(restoredResult.restoredCount) config file(s) from \(snapshot.formattedTimestamp).", false)
        } else {
            let errDetail = restoredResult.errorMessage ?? "Snapshot contains no restorable config files."
            actionFeedback = (errDetail, true)
        }

        await refreshDiskMetadata()
    }

    private func refreshDiskMetadata() async {
        let loaded = await Task.detached(priority: .utility) {
            Self.loadDiskMetadata()
        }.value
        guard !Task.isCancelled else { return }
        metadata = loaded
    }

    private nonisolated static func loadDiskMetadata() -> VaultTabDiskMetadata {
        let fm = FileManager.default
        let authorizedURL = ProjectFolderAccessManager.shared.authorizedDirectoryURL
        let displayPath: String
        if let authorizedURL {
            displayPath = MCPServerDefinition.abbreviatingHome(authorizedURL.path)
        } else {
            displayPath = "Not connected — choose your projects folder"
        }

        let agyConfigDir = PathConstants.globalConfigDirectory
        let agyMCPFile = PathConstants.globalMCPConfigFile
        let agentsSkillsDir = PathConstants.agentsGlobalSkillsDirectory
        let agyDetected = fm.fileExists(atPath: agyConfigDir.path)
            || fm.fileExists(atPath: agyMCPFile.path)
            || fm.fileExists(atPath: agentsSkillsDir.path)

        let claudeConfigFile = PathConstants.claudeConfigFile
        let claudeDir = PathConstants.claudeDirectory
        let claudeSkillsDir = PathConstants.claudeGlobalSkillsDirectory
        let claudeDetected = fm.fileExists(atPath: claudeConfigFile.path)
            || fm.fileExists(atPath: claudeDir.path)
            || fm.fileExists(atPath: claudeSkillsDir.path)

        let openCodeFile = PathConstants.openCodeConfigFile
        let openCodeDir = PathConstants.openCodeConfigDirectory
        let openCodeDetected = fm.fileExists(atPath: openCodeFile.path)
            || fm.fileExists(atPath: openCodeDir.path)

        let harnesses: [HarnessDetectionStatus] = [
            HarnessDetectionStatus(
                id: "antigravity",
                name: "Antigravity 2.40",
                displayPaths: "~/.gemini/config/ + ~/.agents/skills/",
                revealURL: fm.fileExists(atPath: agyConfigDir.path) ? agyConfigDir : agentsSkillsDir,
                isDetected: agyDetected
            ),
            HarnessDetectionStatus(
                id: "claude-code",
                name: "Claude Code",
                displayPaths: "~/.claude.json + ~/.claude/skills/",
                revealURL: fm.fileExists(atPath: claudeConfigFile.path) ? claudeConfigFile : claudeDir,
                isDetected: claudeDetected
            ),
            HarnessDetectionStatus(
                id: "opencode",
                name: "OpenCode",
                displayPaths: "~/.config/opencode/opencode.json",
                revealURL: fm.fileExists(atPath: openCodeFile.path) ? openCodeFile : openCodeDir,
                isDetected: openCodeDetected
            )
        ]

        let snapshots = loadSnapshots(fileManager: fm)
        let logExists = fm.fileExists(atPath: PathConstants.vaultLogFile.path)

        return VaultTabDiskMetadata(
            authorizedProjectsURL: authorizedURL,
            projectsDisplayPath: displayPath,
            harnesses: harnesses,
            snapshots: snapshots,
            logFileExists: logExists
        )
    }

    private nonisolated static func loadSnapshots(fileManager fm: FileManager) -> [ConfigSnapshotSummary] {
        let backupsDir = PathConstants.vaultBackupsDirectory
        guard let entries = try? fm.contentsOfDirectory(
            at: backupsDir,
            includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let isoFormatter = ISO8601DateFormatter()
        var summaries: [ConfigSnapshotSummary] = []

        for entry in entries where entry.lastPathComponent.hasPrefix("snapshot-") {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue else { continue }

            var createdAt: Date? = (try? entry.resourceValues(forKeys: [.creationDateKey]))?.creationDate
            var trigger = "manual"
            var files: [String] = []

            let manifestURL = entry.appendingPathComponent("manifest.json")
            if let data = try? Data(contentsOf: manifestURL),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let rawDate = json["createdAt"] as? String, let parsed = isoFormatter.date(from: rawDate) {
                    createdAt = parsed
                }
                if let rawTrigger = json["trigger"] as? String {
                    trigger = rawTrigger
                }
                if let rawFiles = json["files"] as? [String] {
                    files = rawFiles
                }
            } else if let contents = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil) {
                files = contents.map(\.lastPathComponent).filter { $0 != "manifest.json" }.sorted()
            }

            summaries.append(ConfigSnapshotSummary(
                id: entry.lastPathComponent,
                url: entry,
                createdAt: createdAt,
                trigger: trigger,
                files: files
            ))
        }

        return summaries.sorted { lhs, rhs in
            if let ld = lhs.createdAt, let rd = rhs.createdAt, ld != rd {
                return ld > rd
            }
            return lhs.id > rhs.id
        }
    }

    private nonisolated static func performSnapshotRestore(from snapshotURL: URL) -> (restoredCount: Int, restoredFiles: [String], errorMessage: String?) {
        let fm = FileManager.default
        let restoreTargets: [(filename: String, destination: URL)] = [
            ("mcp_config.json", PathConstants.globalMCPConfigFile),
            ("antigravity_config.json", PathConstants.globalAntigravityConfigFile),
            ("claude.json", PathConstants.claudeConfigFile),
            ("claude_settings.json", PathConstants.claudeSettingsFile),
            ("opencode.json", PathConstants.openCodeConfigFile),
            ("vault_master_mcp.json", PathConstants.vaultMCPFile),
            ("vault_global_selection.json", PathConstants.vaultGlobalConfigFile),
            ("vault_projects.json", PathConstants.vaultProjectsFile)
        ]

        var restoredFiles: [String] = []
        var firstError: String? = nil

        for item in restoreTargets {
            let sourceURL = snapshotURL.appendingPathComponent(item.filename)
            guard fm.fileExists(atPath: sourceURL.path) else { continue }
            do {
                let data = try Data(contentsOf: sourceURL)
                try FileLock.withFileLock(at: item.destination) {
                    try PathConstants.writeSecureData(
                        data,
                        to: item.destination,
                        permissions: 0o600,
                        preserveExistingPermissions: true
                    )
                }
                restoredFiles.append(item.filename)
            } catch {
                if firstError == nil {
                    firstError = "Failed to restore \(item.filename): \(error.localizedDescription)"
                }
            }
        }

        return (restoredFiles.count, restoredFiles, firstError)
    }
}
