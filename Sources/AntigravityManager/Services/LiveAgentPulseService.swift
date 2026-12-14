import Foundation
import AppKit
import SQLite3

public enum AgentHarness: String, Codable, Sendable, Equatable, CaseIterable {
    case antigravity = "Antigravity"
    case claudeCode = "Claude Code"
    case openCode = "OpenCode"

    public var displayName: String { rawValue }

    public var symbolName: String {
        switch self {
        case .antigravity: return "sparkles"
        case .claudeCode: return "terminal"
        case .openCode: return "chevron.left.forwardslash.chevron.right"
        }
    }
}

public enum AgentPulseStatus: String, Codable, Sendable, Equatable, CaseIterable {
    case running = "Running"
    case waitingForApproval = "Waiting for Approval"
    case completed = "Completed"
    case idle = "Idle"

    public var sortPriority: Int {
        switch self {
        case .waitingForApproval: return 0
        case .running: return 1
        case .completed: return 2
        case .idle: return 3
        }
    }
}

public struct AgentSessionPulse: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let harness: AgentHarness
    public let projectName: String
    public let projectPath: String
    public let status: AgentPulseStatus
    public let lastActivity: Date
    public let estimatedContextPercent: Int?
    public let lastActionSummary: String
    public let sessionFilePath: String?

    public init(
        id: String,
        harness: AgentHarness,
        projectName: String,
        projectPath: String,
        status: AgentPulseStatus,
        lastActivity: Date,
        estimatedContextPercent: Int? = nil,
        lastActionSummary: String,
        sessionFilePath: String? = nil
    ) {
        self.id = id
        self.harness = harness
        self.projectName = projectName
        self.projectPath = projectPath
        self.status = status
        self.lastActivity = lastActivity
        self.estimatedContextPercent = estimatedContextPercent
        self.lastActionSummary = lastActionSummary
        self.sessionFilePath = sessionFilePath
    }
}

/// Zero-daemon, read-only live observer for active Antigravity, Claude Code, and OpenCode sessions.
/// Reads only the last 16 KB tail of files modified within the active observation window (default 15 min).
public actor LiveAgentPulseService {
    public struct Configuration: Sendable {
        public let antigravityBrainRoots: [URL]
        public let claudeProjectsRoot: URL?
        public let openCodeDataRoot: URL?
        public let activeWindowSeconds: TimeInterval
        public let runningThresholdSeconds: TimeInterval
        public let completedWindowSeconds: TimeInterval
        public let tailReadBytes: Int

        public init(
            antigravityBrainRoots: [URL],
            claudeProjectsRoot: URL?,
            openCodeDataRoot: URL?,
            activeWindowSeconds: TimeInterval = 15 * 60,
            runningThresholdSeconds: TimeInterval = 20,
            completedWindowSeconds: TimeInterval = 5 * 60,
            tailReadBytes: Int = 16_384
        ) {
            self.antigravityBrainRoots = antigravityBrainRoots
            self.claudeProjectsRoot = claudeProjectsRoot
            self.openCodeDataRoot = openCodeDataRoot
            self.activeWindowSeconds = activeWindowSeconds
            self.runningThresholdSeconds = runningThresholdSeconds
            self.completedWindowSeconds = completedWindowSeconds
            self.tailReadBytes = max(1_024, tailReadBytes)
        }

        public static func liveDefault() -> Configuration {
            if PathConstants.isRunningUnderTests {
                return Configuration(
                    antigravityBrainRoots: [],
                    claudeProjectsRoot: nil,
                    openCodeDataRoot: nil
                )
            }

            let fm = FileManager.default
            let effectiveHome = PathConstants.effectiveHomeDirectory
            let geminiDir = PathConstants.geminiDirectory

            var brainRoots: [URL] = []
            var seenBrainPaths: Set<String> = []
            func appendBrainIfExists(_ url: URL) {
                guard fm.fileExists(atPath: url.path) else { return }
                let canonical = url.resolvingSymlinksInPath().path
                if seenBrainPaths.insert(canonical).inserted {
                    brainRoots.append(url)
                }
            }

            appendBrainIfExists(geminiDir.appendingPathComponent("antigravity/brain", isDirectory: true))
            let profilesRoot = effectiveHome.appendingPathComponent("AntigravityProfiles", isDirectory: true)
            if let profileDirs = try? fm.contentsOfDirectory(
                at: profilesRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                for dir in profileDirs {
                    appendBrainIfExists(dir.appendingPathComponent("home/.gemini/antigravity/brain", isDirectory: true))
                }
            }

            let claudeProjects = effectiveHome.appendingPathComponent(".claude/projects", isDirectory: true)
            let openCodeDir = effectiveHome.appendingPathComponent(".local/share/opencode", isDirectory: true)

            return Configuration(
                antigravityBrainRoots: brainRoots,
                claudeProjectsRoot: fm.fileExists(atPath: claudeProjects.path) ? claudeProjects : nil,
                openCodeDataRoot: fm.fileExists(atPath: openCodeDir.path) ? openCodeDir : nil
            )
        }
    }

    private let configuration: Configuration

    public init(configuration: Configuration = .liveDefault()) {
        self.configuration = configuration
    }

    /// Scans recently active sessions across Antigravity, Claude Code, and OpenCode.
    /// Returns pulses ordered by urgency (Waiting for Approval -> Running -> Completed -> Idle), then recency.
    public func scanActiveSessions(
        projects: [ProjectProfile] = [],
        now: Date = Date()
    ) -> [AgentSessionPulse] {
        let cutoff = now.addingTimeInterval(-configuration.activeWindowSeconds)
        var pulses: [AgentSessionPulse] = []

        pulses.append(contentsOf: scanAntigravitySessions(projects: projects, now: now, cutoff: cutoff))
        pulses.append(contentsOf: scanClaudeCodeSessions(projects: projects, now: now, cutoff: cutoff))
        pulses.append(contentsOf: scanOpenCodeSessions(projects: projects, now: now, cutoff: cutoff))

        return pulses.sorted { lhs, rhs in
            if lhs.status.sortPriority != rhs.status.sortPriority {
                return lhs.status.sortPriority < rhs.status.sortPriority
            }
            if lhs.lastActivity != rhs.lastActivity {
                return lhs.lastActivity > rhs.lastActivity
            }
            return lhs.id < rhs.id
        }
    }

    // MARK: - Window / App Focus Helper

    nonisolated public static func preferredAppIdentifiers(for harness: AgentHarness) -> [String] {
        switch harness {
        case .antigravity:
            return [
                "com.google.antigravity",
                "com.google.antigravity-ide",
                "antigravity",
                "com.todesktop.230313mzl4w4u92", // Cursor fallback
                "com.microsoft.VSCode"
            ]
        case .claudeCode:
            return [
                "com.mitchellh.ghostty",
                "dev.warp.Warp-Stable",
                "com.googlecode.iterm2",
                "com.apple.Terminal",
                "net.kovidgoyal.kitty",
                "io.alacritty",
                "com.github.wez.wezterm",
                "com.anthropic.claudefordesktop",
                "com.todesktop.230313mzl4w4u92",
                "com.microsoft.VSCode"
            ]
        case .openCode:
            return [
                "ai.opencode.desktop",
                "opencode",
                "com.mitchellh.ghostty",
                "dev.warp.Warp-Stable",
                "com.googlecode.iterm2",
                "com.apple.Terminal",
                "net.kovidgoyal.kitty"
            ]
        }
    }

    @MainActor
    @discardableResult
    public static func focusSession(_ session: AgentSessionPulse) -> Bool {
        guard !PathConstants.isRunningUnderTests else { return false }
        let running = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }
        let candidates = preferredAppIdentifiers(for: session.harness)

        for target in candidates {
            let lowerTarget = target.lowercased()
            if let match = running.first(where: { app in
                let bId = app.bundleIdentifier?.lowercased() ?? ""
                let name = app.localizedName?.lowercased() ?? ""
                if bId.contains("agymg") || bId.contains("antigravity.manager") {
                    return false
                }
                return bId == lowerTarget || bId.contains(lowerTarget) || name.contains(lowerTarget)
            }) {
                return match.activate(options: [])
            }
        }
        return false
    }

    @MainActor
    @discardableResult
    public func focusSession(_ session: AgentSessionPulse) -> Bool {
        Self.focusSession(session)
    }

    // MARK: - Antigravity Scanner

    private static let approvalToolNames: Set<String> = [
        "ask_question",
        "askuserquestion",
        "request_approval",
        "permission_request",
        "request_permission",
        "exitplanmode"
    ]

    private func scanAntigravitySessions(
        projects: [ProjectProfile],
        now: Date,
        cutoff: Date
    ) -> [AgentSessionPulse] {
        let fm = FileManager.default
        var results: [AgentSessionPulse] = []

        for brainRoot in configuration.antigravityBrainRoots {
            guard let convDirs = try? fm.contentsOfDirectory(
                at: brainRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for convDir in convDirs {
                let primaryURL = convDir.appendingPathComponent(".system_generated/logs/transcript.jsonl")
                let fallbackURL = convDir.appendingPathComponent("transcript.jsonl")
                let transcriptURL: URL
                if fm.fileExists(atPath: primaryURL.path) {
                    transcriptURL = primaryURL
                } else if fm.fileExists(atPath: fallbackURL.path) {
                    transcriptURL = fallbackURL
                } else {
                    continue
                }

                guard let vals = try? transcriptURL.resourceValues(forKeys: [.contentModificationDateKey]),
                      let mtime = vals.contentModificationDate,
                      mtime >= cutoff else {
                    continue
                }

                if let pulse = parseAntigravityTail(
                    convId: convDir.lastPathComponent,
                    transcriptURL: transcriptURL,
                    mtime: mtime,
                    projects: projects,
                    now: now
                ) {
                    results.append(pulse)
                }
            }
        }

        return results
    }

    private func parseAntigravityTail(
        convId: String,
        transcriptURL: URL,
        mtime: Date,
        projects: [ProjectProfile],
        now: Date
    ) -> AgentSessionPulse? {
        guard let tailText = Self.readTailUTF8(
            at: transcriptURL,
            maxBytes: configuration.tailReadBytes,
            requireCompleteJSONLine: true
        ) else {
            return nil
        }

        let lines = Self.splitJSONLines(tailText)
        let age = max(0, now.timeIntervalSince(mtime))

        var latestContextPercent: Int?
        var waitingForApproval = false
        var hasInFlightToolCall = false
        var hasCompletedFinalTurn = false
        var lastActionSummary = "Active Antigravity session"
        var summaryAssigned = false
        var detectedPath: String?

        // Walk newest -> oldest to determine current terminal state
        var sawResultAfterPlanner = false
        var sawUserReplyAfterPrompt = false
        var sawTerminalState = false

        for line in lines.reversed() {
            if detectedPath == nil {
                detectedPath = Self.extractProjectPath(fromLine: line, projects: projects)
            }

            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            let stepType = (obj["type"] as? String ?? "").uppercased()
            let stepStatus = (obj["status"] as? String ?? "").uppercased()

            if latestContextPercent == nil {
                latestContextPercent = Self.estimateAntigravityContextPercent(from: obj)
            }

            if stepType == "USER_INPUT" {
                sawUserReplyAfterPrompt = true
                if !sawTerminalState {
                    sawTerminalState = true
                    if !summaryAssigned {
                        lastActionSummary = "Processing user prompt"
                        summaryAssigned = true
                    }
                }
                continue
            }

            if stepType == "GENERIC" {
                sawResultAfterPlanner = true
                if !sawTerminalState {
                    if stepStatus == "WAITING_FOR_APPROVAL" || stepStatus == "WAITING_FOR_USER" || stepStatus == "PENDING_APPROVAL" {
                        waitingForApproval = true
                        sawTerminalState = true
                        if !summaryAssigned {
                            lastActionSummary = "Waiting for user approval"
                            summaryAssigned = true
                        }
                    } else if stepStatus == "RUNNING" || stepStatus == "IN_PROGRESS" {
                        hasInFlightToolCall = true
                        sawTerminalState = true
                        if !summaryAssigned {
                            lastActionSummary = "Running tool"
                            summaryAssigned = true
                        }
                    }
                }
                continue
            }

            // Explicit approval markers on any recent event
            if !sawTerminalState && !sawUserReplyAfterPrompt && !sawResultAfterPlanner {
                if (obj["waiting_for_approval"] as? Bool) == true
                    || (obj["requires_approval"] as? Bool) == true
                    || (obj["blocked_on_user"] as? Bool) == true
                    || stepStatus == "WAITING_FOR_APPROVAL"
                    || stepStatus == "WAITING_FOR_USER"
                    || stepStatus == "PENDING_APPROVAL" {
                    waitingForApproval = true
                    sawTerminalState = true
                    if !summaryAssigned {
                        lastActionSummary = (obj["summary"] as? String) ?? "Waiting for approval"
                        summaryAssigned = true
                    }
                }
            }

            if stepType == "PLANNER_RESPONSE" || obj["tool_calls"] != nil {
                if !sawTerminalState {
                    let toolCalls = (obj["tool_calls"] as? [[String: Any]]) ?? []
                    if !toolCalls.isEmpty {
                        let lastTC = toolCalls.last!
                        let toolName = (lastTC["name"] as? String) ?? "tool"
                        let lowerName = toolName.lowercased()
                        let args = (lastTC["args"] as? [String: Any]) ?? (lastTC["arguments"] as? [String: Any])

                        let isNotifyBlocked = lowerName == "notify_user" && Self.argIsTrue(args?["BlockedOnUser"])
                        let isRequestFeedback = Self.argIsTrue(args?["RequestFeedback"])
                        let isApprovalTool = Self.approvalToolNames.contains(lowerName) || isNotifyBlocked || isRequestFeedback

                        if !sawResultAfterPlanner && !sawUserReplyAfterPrompt {
                            if isApprovalTool {
                                waitingForApproval = true
                                if !summaryAssigned {
                                    lastActionSummary = "Waiting for \(toolName)"
                                    summaryAssigned = true
                                }
                            } else {
                                hasInFlightToolCall = true
                                if !summaryAssigned {
                                    lastActionSummary = Self.formatToolSummary(toolName: toolName, args: args)
                                    summaryAssigned = true
                                }
                            }
                        } else if !summaryAssigned {
                            lastActionSummary = Self.formatToolSummary(toolName: toolName, args: args)
                            summaryAssigned = true
                        }
                    } else if !sawResultAfterPlanner && !sawUserReplyAfterPrompt {
                        if stepStatus == "RUNNING" || stepStatus == "IN_PROGRESS" {
                            hasInFlightToolCall = true
                            if !summaryAssigned {
                                lastActionSummary = "Generating response"
                                summaryAssigned = true
                            }
                        } else if stepStatus == "DONE" || stepStatus == "COMPLETED" || stepStatus.isEmpty {
                            hasCompletedFinalTurn = true
                            if !summaryAssigned {
                                lastActionSummary = "Completed turn"
                                summaryAssigned = true
                            }
                        }
                    }
                    sawTerminalState = true
                }

                // Once we have seen the most recent planner turn, context %, and path, stop scanning
                if sawTerminalState && detectedPath != nil && latestContextPercent != nil {
                    break
                }
            }
        }

        // If tail didn't mention the project path, read only a tiny 4 KB header (never full file)
        if detectedPath == nil,
           let headText = Self.readHeadUTF8(at: transcriptURL, maxBytes: 4_096) {
            detectedPath = Self.extractProjectPath(fromLine: headText, projects: projects)
        }

        let status = resolvePulseStatus(
            age: age,
            waitingForApproval: waitingForApproval,
            hasInFlightToolCall: hasInFlightToolCall,
            hasCompletedFinalTurn: hasCompletedFinalTurn
        )

        let resolvedProject = Self.resolveProjectIdentity(
            detectedPath: detectedPath,
            fallbackName: "Antigravity (\(convId.prefix(8)))",
            projects: projects
        )

        return AgentSessionPulse(
            id: "antigravity:\(convId)",
            harness: .antigravity,
            projectName: resolvedProject.name,
            projectPath: resolvedProject.path,
            status: status,
            lastActivity: mtime,
            estimatedContextPercent: latestContextPercent,
            lastActionSummary: lastActionSummary,
            sessionFilePath: transcriptURL.path
        )
    }

    // MARK: - Claude Code Scanner

    private func scanClaudeCodeSessions(
        projects: [ProjectProfile],
        now: Date,
        cutoff: Date
    ) -> [AgentSessionPulse] {
        let fm = FileManager.default
        guard let claudeRoot = configuration.claudeProjectsRoot,
              let projDirs = try? fm.contentsOfDirectory(
                  at: claudeRoot,
                  includingPropertiesForKeys: [.isDirectoryKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        var results: [AgentSessionPulse] = []

        for projDir in projDirs {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: projDir.path, isDirectory: &isDir), isDir.boolValue else { continue }
            guard let files = try? fm.contentsOfDirectory(
                at: projDir,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for fileURL in files where fileURL.pathExtension == "jsonl" {
                guard let vals = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                      vals.isRegularFile == true,
                      let mtime = vals.contentModificationDate,
                      mtime >= cutoff else {
                    continue
                }

                if let pulse = parseClaudeTail(
                    sessionId: fileURL.deletingPathExtension().lastPathComponent,
                    encodedFolder: projDir.lastPathComponent,
                    fileURL: fileURL,
                    mtime: mtime,
                    projects: projects,
                    now: now
                ) {
                    results.append(pulse)
                }
            }
        }

        return results
    }

    private func parseClaudeTail(
        sessionId: String,
        encodedFolder: String,
        fileURL: URL,
        mtime: Date,
        projects: [ProjectProfile],
        now: Date
    ) -> AgentSessionPulse? {
        guard let tailText = Self.readTailUTF8(
            at: fileURL,
            maxBytes: configuration.tailReadBytes,
            requireCompleteJSONLine: true
        ) else {
            return nil
        }

        let lines = Self.splitJSONLines(tailText)
        let age = max(0, now.timeIntervalSince(mtime))

        var latestContextPercent: Int?
        var waitingForApproval = false
        var hasInFlightToolCall = false
        var hasCompletedFinalTurn = false
        var lastActionSummary = "Active Claude Code session"
        var summaryAssigned = false
        var detectedCwd: String?
        var sawUserMessageOrResult = false
        var sawTerminalState = false

        for line in lines.reversed() {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            if detectedCwd == nil, let cwd = obj["cwd"] as? String, !cwd.isEmpty {
                detectedCwd = cwd
            }

            let eventType = (obj["type"] as? String ?? "").lowercased()

            // Explicit permission / approval event types
            if !sawTerminalState && !sawUserMessageOrResult {
                if eventType == "permission_request"
                    || eventType == "approval_request"
                    || eventType == "permission_prompt"
                    || (obj["waiting_for_approval"] as? Bool) == true
                    || (obj["requires_approval"] as? Bool) == true {
                    waitingForApproval = true
                    sawTerminalState = true
                    if !summaryAssigned {
                        let tool = (obj["tool_name"] as? String) ?? (obj["tool"] as? String)
                        lastActionSummary = tool.map { "Approval needed: \($0)" } ?? "Waiting for permission approval"
                        summaryAssigned = true
                    }
                    continue
                }
            }

            if eventType == "result" || eventType == "cost-state" || eventType == "last-prompt" {
                if !sawTerminalState {
                    hasCompletedFinalTurn = true
                    sawTerminalState = true
                    if !summaryAssigned {
                        lastActionSummary = "Completed turn"
                        summaryAssigned = true
                    }
                }
                continue
            }

            if eventType == "user" {
                sawUserMessageOrResult = true
                if !sawTerminalState {
                    // User just submitted a prompt or tool_result; Claude is processing next turn
                    hasInFlightToolCall = (age < configuration.completedWindowSeconds)
                    sawTerminalState = true
                    if !summaryAssigned {
                        lastActionSummary = "Thinking on user input"
                        summaryAssigned = true
                    }
                }
                continue
            }

            if eventType == "assistant" {
                let message = obj["message"] as? [String: Any]
                if latestContextPercent == nil, let message {
                    latestContextPercent = Self.estimateClaudeContextPercent(fromMessage: message)
                }

                if !sawTerminalState {
                    let stopReason = (message?["stop_reason"] as? String ?? "").lowercased()
                    let contentBlocks = (message?["content"] as? [[String: Any]]) ?? []
                    let toolUses = contentBlocks.filter { ($0["type"] as? String) == "tool_use" }

                    if let lastTool = toolUses.last {
                        let toolName = (lastTool["name"] as? String) ?? "tool"
                        let lowerTool = toolName.lowercased()
                        let input = lastTool["input"] as? [String: Any]
                        if !sawUserMessageOrResult {
                            if Self.approvalToolNames.contains(lowerTool) {
                                waitingForApproval = true
                                lastActionSummary = "Waiting for \(toolName)"
                            } else {
                                hasInFlightToolCall = true
                                lastActionSummary = Self.formatToolSummary(toolName: toolName, args: input)
                            }
                            summaryAssigned = true
                            sawTerminalState = true
                        }
                    } else if stopReason == "tool_use" && !sawUserMessageOrResult {
                        hasInFlightToolCall = true
                        lastActionSummary = "Running tool"
                        summaryAssigned = true
                        sawTerminalState = true
                    } else if stopReason == "end_turn" || stopReason == "stop_sequence" || !contentBlocks.isEmpty {
                        hasCompletedFinalTurn = true
                        lastActionSummary = "Completed turn"
                        summaryAssigned = true
                        sawTerminalState = true
                    }
                }
            }

            // Also handle flat synthetic tool_use records
            if eventType == "tool_use" && !sawTerminalState && !sawUserMessageOrResult {
                let toolName = (obj["name"] as? String) ?? "tool"
                let lowerTool = toolName.lowercased()
                let input = obj["input"] as? [String: Any]
                if Self.approvalToolNames.contains(lowerTool) {
                    waitingForApproval = true
                    lastActionSummary = "Waiting for \(toolName)"
                } else {
                    hasInFlightToolCall = true
                    lastActionSummary = Self.formatToolSummary(toolName: toolName, args: input)
                }
                summaryAssigned = true
                sawTerminalState = true
            }

            if sawTerminalState && detectedCwd != nil && latestContextPercent != nil {
                break
            }
        }

        // Match project by cwd or encoded Claude folder name
        var resolvedPath = detectedCwd
        if resolvedPath == nil {
            let lowerFolder = encodedFolder.lowercased()
            if let matchedProj = projects.first(where: { proj in
                ContextUsageService.encodeClaudeProjectPath(proj.path) == lowerFolder
                    || ContextUsageService.encodeClaudeProjectPath(
                        URL(fileURLWithPath: proj.path).resolvingSymlinksInPath().path
                    ) == lowerFolder
            }) {
                resolvedPath = matchedProj.path
            }
        }

        let status = resolvePulseStatus(
            age: age,
            waitingForApproval: waitingForApproval,
            hasInFlightToolCall: hasInFlightToolCall,
            hasCompletedFinalTurn: hasCompletedFinalTurn
        )

        let fallbackName = encodedFolder.split(separator: "-").last.map(String.init) ?? "Claude Code"
        let resolvedProject = Self.resolveProjectIdentity(
            detectedPath: resolvedPath,
            fallbackName: fallbackName,
            projects: projects
        )

        return AgentSessionPulse(
            id: "claude:\(sessionId)",
            harness: .claudeCode,
            projectName: resolvedProject.name,
            projectPath: resolvedProject.path,
            status: status,
            lastActivity: mtime,
            estimatedContextPercent: latestContextPercent,
            lastActionSummary: lastActionSummary,
            sessionFilePath: fileURL.path
        )
    }

    // MARK: - OpenCode Scanner

    private func scanOpenCodeSessions(
        projects: [ProjectProfile],
        now: Date,
        cutoff: Date
    ) -> [AgentSessionPulse] {
        let fm = FileManager.default
        guard let openCodeRoot = configuration.openCodeDataRoot,
              fm.fileExists(atPath: openCodeRoot.path) else {
            return []
        }

        var results: [AgentSessionPulse] = []
        var seenIds: Set<String> = []

        // 1. OpenCode v2 SQLite database (read-only, only opened if db or wal was modified within window)
        let dbURL = openCodeRoot.appendingPathComponent("opencode.db")
        let walURL = openCodeRoot.appendingPathComponent("opencode.db-wal")
        let dbMtime = (try? dbURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        let walMtime = (try? walURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        let latestDBMtime = [dbMtime, walMtime].compactMap { $0 }.max()

        if let latestDBMtime, latestDBMtime >= cutoff, fm.fileExists(atPath: dbURL.path) {
            let dbPulses = queryOpenCodeSQLite(dbURL: dbURL, projects: projects, now: now, cutoff: cutoff)
            for pulse in dbPulses where seenIds.insert(pulse.id).inserted {
                results.append(pulse)
            }
        }

        // 2. File-based OpenCode session logs (storage/session/*/*.json, sessions/*.jsonl)
        let sessionSearchDirs = [
            openCodeRoot.appendingPathComponent("storage/session", isDirectory: true),
            openCodeRoot.appendingPathComponent("sessions", isDirectory: true)
        ]
        for dir in sessionSearchDirs where fm.fileExists(atPath: dir.path) {
            guard let enumerator = fm.enumerator(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for case let fileURL as URL in enumerator {
                let ext = fileURL.pathExtension.lowercased()
                guard ext == "json" || ext == "jsonl" else { continue }
                guard let vals = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                      vals.isRegularFile == true,
                      let mtime = vals.contentModificationDate,
                      mtime >= cutoff else { continue }

                if let pulse = parseOpenCodeSessionFile(
                    fileURL: fileURL,
                    mtime: mtime,
                    projects: projects,
                    now: now
                ), seenIds.insert(pulse.id).inserted {
                    results.append(pulse)
                }
            }
        }

        // 3. Lightweight tail fallback on log/opencode.log if no structured session records were found
        if results.isEmpty {
            let logURL = openCodeRoot.appendingPathComponent("log/opencode.log")
            if let vals = try? logURL.resourceValues(forKeys: [.contentModificationDateKey]),
               let mtime = vals.contentModificationDate,
               mtime >= cutoff,
               let pulse = parseOpenCodeLogTail(logURL: logURL, mtime: mtime, projects: projects, now: now) {
                results.append(pulse)
            }
        }

        return results
    }

    private func queryOpenCodeSQLite(
        dbURL: URL,
        projects: [ProjectProfile],
        now: Date,
        cutoff: Date
    ) -> [AgentSessionPulse] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db else {
            if let db { sqlite3_close(db) }
            return []
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 200)

        let cutoffMs = Int64((cutoff.timeIntervalSince1970 * 1_000.0).rounded())
        let sql = """
        SELECT id, directory, title, model, tokens_input, tokens_cache_read, permission, time_updated, time_busy, time_idle, idle_outcome
        FROM session_v2
        WHERE time_updated >= ?1
        ORDER BY time_updated DESC
        LIMIT 20;
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, cutoffMs)

        var pulses: [AgentSessionPulse] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = Self.sqliteText(stmt, column: 0) ?? UUID().uuidString
            let directory = Self.sqliteText(stmt, column: 1) ?? ""
            let title = Self.sqliteText(stmt, column: 2) ?? ""
            let model = Self.sqliteText(stmt, column: 3) ?? ""
            let tokensIn = Int(sqlite3_column_int64(stmt, 4))
            let tokensCache = Int(sqlite3_column_int64(stmt, 5))
            let permission = Self.sqliteText(stmt, column: 6) ?? ""
            let updatedMs = sqlite3_column_int64(stmt, 7)
            let busyMs = sqlite3_column_int64(stmt, 8)
            let idleMs = sqlite3_column_int64(stmt, 9)
            let idleOutcome = Self.sqliteText(stmt, column: 10) ?? ""

            let lastActivity = Date(timeIntervalSince1970: TimeInterval(updatedMs) / 1_000.0)
            let age = max(0, now.timeIntervalSince(lastActivity))

            let isWaitingApproval = !permission.isEmpty && permission != "null" && permission != "{}" && permission != "[]"
            let isBusy = busyMs > 0 && busyMs >= idleMs
            let isCompleted = !isBusy && (!idleOutcome.isEmpty || idleMs > 0)

            let status = resolvePulseStatus(
                age: age,
                waitingForApproval: isWaitingApproval,
                hasInFlightToolCall: isBusy,
                hasCompletedFinalTurn: isCompleted
            )

            let totalTokens = tokensIn + tokensCache
            let contextPercent: Int?
            if totalTokens > 0 {
                let window = model.lowercased().contains("gemini") ? 1_000_000 : 200_000
                contextPercent = min(100, max(0, Int((Double(totalTokens) / Double(window)) * 100.0)))
            } else {
                contextPercent = nil
            }

            let summary: String
            if isWaitingApproval {
                summary = "Waiting for permission"
            } else if !title.isEmpty {
                summary = title
            } else if isBusy {
                summary = "Running OpenCode task"
            } else {
                summary = "OpenCode session"
            }

            let resolvedProject = Self.resolveProjectIdentity(
                detectedPath: directory.isEmpty ? nil : directory,
                fallbackName: "OpenCode",
                projects: projects
            )

            pulses.append(AgentSessionPulse(
                id: "opencode:\(id)",
                harness: .openCode,
                projectName: resolvedProject.name,
                projectPath: resolvedProject.path,
                status: status,
                lastActivity: lastActivity,
                estimatedContextPercent: contextPercent,
                lastActionSummary: summary,
                sessionFilePath: dbURL.path
            ))
        }

        return pulses
    }

    private func parseOpenCodeSessionFile(
        fileURL: URL,
        mtime: Date,
        projects: [ProjectProfile],
        now: Date
    ) -> AgentSessionPulse? {
        guard let tailText = Self.readTailUTF8(
            at: fileURL,
            maxBytes: configuration.tailReadBytes,
            requireCompleteJSONLine: fileURL.pathExtension.lowercased() == "jsonl"
        ) else {
            return nil
        }

        let lines = Self.splitJSONLines(tailText)
        let age = max(0, now.timeIntervalSince(mtime))

        var detectedPath: String?
        var waitingForApproval = false
        var hasInFlightToolCall = false
        var hasCompletedFinalTurn = false
        var summary = "Active OpenCode session"
        var contextPercent: Int?

        // Single JSON object or JSONL tail
        let candidates = lines.isEmpty ? [tailText] : Array(lines.reversed())
        for raw in candidates {
            guard let data = raw.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            if detectedPath == nil {
                detectedPath = (obj["directory"] as? String)
                    ?? (obj["cwd"] as? String)
                    ?? (obj["projectPath"] as? String)
                    ?? Self.extractProjectPath(fromLine: raw, projects: projects)
            }

            if contextPercent == nil {
                if let pct = obj["contextPercent"] as? Int {
                    contextPercent = min(100, max(0, pct))
                } else if let tokens = obj["tokens_input"] as? Int {
                    let cache = (obj["tokens_cache_read"] as? Int) ?? 0
                    contextPercent = min(100, max(0, Int((Double(tokens + cache) / 200_000.0) * 100.0)))
                }
            }

            let rawStatus = ((obj["status"] as? String) ?? (obj["state"] as? String) ?? "").lowercased()
            if rawStatus.contains("approval") || rawStatus.contains("permission") || rawStatus.contains("waiting")
                || (obj["waiting_for_approval"] as? Bool) == true
                || (obj["requires_approval"] as? Bool) == true {
                waitingForApproval = true
                summary = (obj["title"] as? String) ?? (obj["summary"] as? String) ?? "Waiting for approval"
                break
            } else if rawStatus == "running" || rawStatus == "busy" || rawStatus == "in_progress" {
                hasInFlightToolCall = true
                summary = (obj["title"] as? String) ?? (obj["summary"] as? String) ?? "Running OpenCode task"
                break
            } else if rawStatus == "completed" || rawStatus == "done" || rawStatus == "idle" {
                hasCompletedFinalTurn = true
                summary = (obj["title"] as? String) ?? (obj["summary"] as? String) ?? "Completed turn"
                break
            }
        }

        let status = resolvePulseStatus(
            age: age,
            waitingForApproval: waitingForApproval,
            hasInFlightToolCall: hasInFlightToolCall,
            hasCompletedFinalTurn: hasCompletedFinalTurn
        )

        let sessionId = fileURL.deletingPathExtension().lastPathComponent
        let resolvedProject = Self.resolveProjectIdentity(
            detectedPath: detectedPath,
            fallbackName: "OpenCode",
            projects: projects
        )

        return AgentSessionPulse(
            id: "opencode:\(sessionId)",
            harness: .openCode,
            projectName: resolvedProject.name,
            projectPath: resolvedProject.path,
            status: status,
            lastActivity: mtime,
            estimatedContextPercent: contextPercent,
            lastActionSummary: summary,
            sessionFilePath: fileURL.path
        )
    }

    private func parseOpenCodeLogTail(
        logURL: URL,
        mtime: Date,
        projects: [ProjectProfile],
        now: Date
    ) -> AgentSessionPulse? {
        guard let tailText = Self.readTailUTF8(at: logURL, maxBytes: configuration.tailReadBytes) else {
            return nil
        }

        let lines = tailText.split(separator: "\n", omittingEmptySubsequences: true)
        var detectedPath: String?
        var waitingForApproval = false
        var sawResolutionAfterPrompt = false
        var summary = "OpenCode activity"

        for rawLine in lines.reversed().prefix(80) {
            let line = String(rawLine)
            if detectedPath == nil {
                if let range = line.range(of: "path=") {
                    let after = line[range.upperBound...]
                    let token = after.prefix { $0 != " " && $0 != "\t" && $0 != "\"" }
                    if token.hasPrefix("/") {
                        detectedPath = String(token)
                    }
                } else {
                    detectedPath = Self.extractProjectPath(fromLine: line, projects: projects)
                }
            }
            if !waitingForApproval && !sawResolutionAfterPrompt {
                let lower = line.lowercased()
                if lower.contains("permission") && (lower.contains("wait") || lower.contains("ask") || lower.contains("prompt")) {
                    waitingForApproval = true
                    summary = "Waiting for permission"
                } else if (lower.contains("permission") && (lower.contains("grant") || lower.contains("approv") || lower.contains("allow") || lower.contains("deni")))
                    || lower.contains("session idle")
                    || lower.contains("turn completed") {
                    sawResolutionAfterPrompt = true
                }
            }
            if detectedPath != nil && (waitingForApproval || sawResolutionAfterPrompt) {
                break
            }
        }

        let age = max(0, now.timeIntervalSince(mtime))
        let status = resolvePulseStatus(
            age: age,
            waitingForApproval: waitingForApproval,
            hasInFlightToolCall: false,
            hasCompletedFinalTurn: age >= configuration.runningThresholdSeconds
        )

        let resolvedProject = Self.resolveProjectIdentity(
            detectedPath: detectedPath,
            fallbackName: "OpenCode",
            projects: projects
        )

        return AgentSessionPulse(
            id: "opencode:log",
            harness: .openCode,
            projectName: resolvedProject.name,
            projectPath: resolvedProject.path,
            status: status,
            lastActivity: mtime,
            estimatedContextPercent: nil,
            lastActionSummary: summary,
            sessionFilePath: logURL.path
        )
    }

    // MARK: - Status & Parsing Helpers

    private func resolvePulseStatus(
        age: TimeInterval,
        waitingForApproval: Bool,
        hasInFlightToolCall: Bool,
        hasCompletedFinalTurn: Bool
    ) -> AgentPulseStatus {
        if waitingForApproval {
            return .waitingForApproval
        }
        if hasInFlightToolCall || age < configuration.runningThresholdSeconds {
            return .running
        }
        if hasCompletedFinalTurn && age < configuration.completedWindowSeconds {
            return .completed
        }
        return .idle
    }

    private static let maxProgressiveTailBytes: Int = 1_048_576

    private static func readTailUTF8(
        at url: URL,
        maxBytes: Int,
        requireCompleteJSONLine: Bool = false
    ) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        let fileSize: UInt64
        do {
            fileSize = try handle.seekToEnd()
        } catch {
            return nil
        }
        guard fileSize > 0 else { return nil }

        let initialLimit = max(1_024, maxBytes)
        let capBytes = max(initialLimit, Self.maxProgressiveTailBytes)
        var windowBytes = initialLimit

        while true {
            let limit = UInt64(windowBytes)
            let startOffset = fileSize > limit ? fileSize - limit : 0
            do {
                try handle.seek(toOffset: startOffset)
            } catch {
                return nil
            }

            guard let data = try? handle.read(upToCount: windowBytes), !data.isEmpty else {
                return nil
            }

            let rawText = String(decoding: data, as: UTF8.self)
            var candidateText = rawText
            var hasCompleteLine = (startOffset == 0)

            // If we sought into the middle of a file, drop the leading partial line.
            if startOffset > 0 {
                if let firstNewline = rawText.firstIndex(of: "\n") {
                    let after = rawText.index(after: firstNewline)
                    if after < rawText.endIndex {
                        candidateText = String(rawText[after...])
                        hasCompleteLine = !candidateText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    } else {
                        // Only newline in the window was the trailing EOF newline of a >windowBytes line.
                        candidateText = ""
                        hasCompleteLine = false
                    }
                } else {
                    candidateText = ""
                    hasCompleteLine = false
                }
            }

            if !requireCompleteJSONLine {
                if hasCompleteLine || startOffset == 0 || windowBytes >= capBytes {
                    return candidateText.isEmpty ? rawText : candidateText
                }
            } else {
                let completeLines = splitJSONLines(candidateText)
                let hasValidJSONObjectLine = completeLines.contains { line in
                    line.hasPrefix("{") && line.hasSuffix("}")
                }
                if hasValidJSONObjectLine || startOffset == 0 || windowBytes >= capBytes {
                    return candidateText
                }
            }

            let nextWindow = min(capBytes, windowBytes * 4)
            if nextWindow <= windowBytes {
                return candidateText
            }
            windowBytes = nextWindow
        }
    }

    private static func readHeadUTF8(at url: URL, maxBytes: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes), !data.isEmpty else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func splitJSONLines(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func estimateAntigravityContextPercent(from obj: [String: Any]) -> Int? {
        let inputTokens = (obj["input_tokens"] as? Int) ?? 0
        let cacheRead = (obj["cache_read_tokens"] as? Int) ?? 0
        let total = inputTokens + cacheRead
        guard total > 0 else { return nil }
        let model = (obj["model"] as? String ?? "").lowercased()
        let window: Double = model.contains("claude") ? 200_000.0 : 1_000_000.0
        return min(100, max(0, Int((Double(total) / window) * 100.0)))
    }

    private static func estimateClaudeContextPercent(fromMessage message: [String: Any]) -> Int? {
        guard let usage = message["usage"] as? [String: Any] else { return nil }
        let input = (usage["input_tokens"] as? Int) ?? 0
        let cacheCreate = (usage["cache_creation_input_tokens"] as? Int) ?? 0
        let cacheRead = (usage["cache_read_input_tokens"] as? Int) ?? 0
        let total = input + cacheCreate + cacheRead
        guard total > 0 else { return nil }
        let model = (message["model"] as? String ?? "").lowercased()
        let window: Double = model.contains("1m") ? 1_000_000.0 : 200_000.0
        return min(100, max(0, Int((Double(total) / window) * 100.0)))
    }

    private static func argIsTrue(_ value: Any?) -> Bool {
        if let b = value as? Bool { return b }
        if let s = value as? String {
            return s.trimmingCharacters(in: CharacterSet(charactersIn: "\" \t")).lowercased() == "true"
        }
        return false
    }

    private static func formatToolSummary(toolName: String, args: [String: Any]?) -> String {
        if let summary = args?["toolSummary"] as? String {
            let cleaned = summary.trimmingCharacters(in: CharacterSet(charactersIn: "\" \t"))
            if !cleaned.isEmpty { return cleaned }
        }
        if let desc = args?["description"] as? String, !desc.isEmpty {
            return desc
        }
        if let pathVal = (args?["Path"] as? String)
            ?? (args?["AbsolutePath"] as? String)
            ?? (args?["file_path"] as? String) {
            let cleaned = pathVal.trimmingCharacters(in: CharacterSet(charactersIn: "\" \t"))
            let fileName = URL(fileURLWithPath: cleaned).lastPathComponent
            if !fileName.isEmpty {
                return "\(toolName) \(fileName)"
            }
        }
        return "Running \(toolName)"
    }

    private static func projectsSortedByPathDepth(_ projects: [ProjectProfile]) -> [(project: ProjectProfile, normalizedPath: String)] {
        projects
            .compactMap { proj -> (ProjectProfile, String)? in
                guard !proj.path.isEmpty else { return nil }
                let norm = ContextUsageService.normalizePathForMatching(proj.path)
                guard !norm.isEmpty else { return nil }
                return (proj, norm)
            }
            .sorted { lhs, rhs in
                if lhs.1.count != rhs.1.count {
                    return lhs.1.count > rhs.1.count
                }
                return lhs.0.path < rhs.0.path
            }
    }

    private static func extractProjectPath(fromLine line: String, projects: [ProjectProfile]) -> String? {
        let lowerLine = line.lowercased().replacingOccurrences(of: "\\/", with: "/")
        // First match registered projects using exact segment boundaries, deepest path first
        for entry in projectsSortedByPathDepth(projects) {
            if containsPathBoundary(entry.normalizedPath, in: lowerLine) {
                return entry.project.path
            }
        }
        // Fallback: extract first /Users/... or /tmp/... path segment
        for prefix in ["/Users/", "/Volumes/", "/tmp/", "/var/"] {
            if let range = line.range(of: prefix) {
                let tail = line[range.lowerBound...]
                let pathChars = tail.prefix { ch in
                    ch != "\"" && ch != "'" && ch != "\n" && ch != "\r" && ch != "\\" && ch != "," && ch != ")" && ch != "}"
                }
                let candidate = String(pathChars).trimmingCharacters(in: .whitespaces)
                if candidate.count > prefix.count {
                    let parts = candidate.split(separator: "/")
                    if parts.count >= 3 {
                        return "/" + parts.prefix(4).joined(separator: "/")
                    }
                    return candidate
                }
            }
        }
        return nil
    }

    private static func containsPathBoundary(_ normalizedProjectPath: String, in lowerLine: String) -> Bool {
        var searchStart = lowerLine.startIndex
        while let range = lowerLine.range(of: normalizedProjectPath, range: searchStart..<lowerLine.endIndex) {
            let afterIdx = range.upperBound
            if afterIdx == lowerLine.endIndex {
                return true
            }
            let nextChar = lowerLine[afterIdx]
            if nextChar == "/" || nextChar == "\"" || nextChar == "'" || nextChar == " " || nextChar == "\n" || nextChar == "\t" || nextChar == "," || nextChar == "}" || nextChar == ")" || nextChar == "\\" {
                return true
            }
            searchStart = afterIdx
        }
        return false
    }

    private static func resolveProjectIdentity(
        detectedPath: String?,
        fallbackName: String,
        projects: [ProjectProfile]
    ) -> (name: String, path: String) {
        guard let detectedPath, !detectedPath.isEmpty else {
            return (fallbackName, "")
        }
        let normDetected = ContextUsageService.normalizePathForMatching(detectedPath)
        if let matched = projectsSortedByPathDepth(projects).first(where: { entry in
            normDetected == entry.normalizedPath || normDetected.hasPrefix(entry.normalizedPath + "/")
        }) {
            return (matched.project.name, matched.project.path)
        }
        let folderName = URL(fileURLWithPath: detectedPath).lastPathComponent
        return (folderName.isEmpty ? fallbackName : folderName, detectedPath)
    }

    private static func sqliteText(_ stmt: OpaquePointer, column: Int32) -> String? {
        guard let cStr = sqlite3_column_text(stmt, column) else { return nil }
        return String(cString: cStr)
    }
}
