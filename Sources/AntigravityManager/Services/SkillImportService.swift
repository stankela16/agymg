import Foundation
import Darwin

public enum SkillImportError: LocalizedError, Sendable {
    case sourceNotFound(String)
    case invalidSourceURL(String)
    case missingSkillMarkdown(String)
    case invalidSkillId(String)
    case skillAlreadyExists(String)
    case gitCloneFailed(String)
    case gitCloneTimedOut(TimeInterval)
    case invalidOmniImport(String)

    public var errorDescription: String? {
        switch self {
        case .sourceNotFound(let msg): return msg
        case .invalidSourceURL(let msg): return msg
        case .missingSkillMarkdown(let msg): return msg
        case .invalidSkillId(let msg): return msg
        case .skillAlreadyExists(let id): return "Skill '\(id)' already exists in Master Vault (enable overwrite to replace it)."
        case .gitCloneFailed(let msg): return msg
        case .gitCloneTimedOut(let seconds): return "git clone timed out after \(Int(seconds))s."
        case .invalidOmniImport(let msg): return msg
        }
    }
}

public struct ParsedGitHubSkillURL: Sendable, Equatable {
    public let repoCloneURL: String
    public let branch: String?
    public let subpath: String?
    public let suggestedSkillId: String

    public init(repoCloneURL: String, branch: String?, subpath: String?, suggestedSkillId: String) {
        self.repoCloneURL = repoCloneURL
        self.branch = branch
        self.subpath = subpath
        self.suggestedSkillId = suggestedSkillId
    }
}

public enum ImportSecuritySeverity: String, Codable, Sendable, Equatable {
    case warning
    case critical
}

public struct ImportSecurityWarning: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let severity: ImportSecuritySeverity
    public let title: String
    public let detail: String

    public init(id: String, severity: ImportSecuritySeverity, title: String, detail: String) {
        self.id = id
        self.severity = severity
        self.title = title
        self.detail = detail
    }
}

public enum OmniImportPayload: Sendable, Equatable {
    case mcpServers([MCPServerDefinition])
    case githubSkill(ParsedGitHubSkillURL)
    case skillsRegistry(owner: String, repo: String, skillName: String?, githubURL: ParsedGitHubSkillURL)
}

public struct OmniImportCandidate: Sendable, Equatable {
    public let sourceDescription: String
    public let payload: OmniImportPayload
    public let warnings: [ImportSecurityWarning]

    public var hasCriticalWarnings: Bool {
        warnings.contains { $0.severity == .critical }
    }

    public init(sourceDescription: String, payload: OmniImportPayload, warnings: [ImportSecurityWarning] = []) {
        self.sourceDescription = sourceDescription
        self.payload = payload
        self.warnings = warnings
    }
}

public struct SkillImportService: Sendable {
    public init() {}

    public func importFromLocalFolder(
        sourceURL: URL,
        customId: String? = nil,
        overwrite: Bool = false
    ) throws -> SkillDefinition {
        let fm = FileManager.default
        let resolvedRoot = sourceURL.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: resolvedRoot.path, isDirectory: &isDir), isDir.boolValue else {
            throw SkillImportError.sourceNotFound("Folder does not exist: \(sourceURL.path)")
        }

        let resolvedSkillDir = try locateSkillDirectory(in: resolvedRoot, preferredId: customId)
        let rawId = (customId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? customId!.trimmingCharacters(in: .whitespacesAndNewlines)
            : resolvedSkillDir.lastPathComponent

        let cleanId = Self.normalizeSkillId(rawId)
        guard !cleanId.isEmpty, PathConstants.isSafeResourceId(cleanId), !cleanId.hasPrefix(".") else {
            throw SkillImportError.invalidSkillId("Invalid skill ID derived from '\(rawId)'.")
        }

        let vaultSkillsDir = PathConstants.vaultSkillsDirectory
        try fm.createDirectory(at: vaultSkillsDir, withIntermediateDirectories: true)
        let destinationDir = vaultSkillsDir.appendingPathComponent(cleanId, isDirectory: true)

        let resolvedSourcePath = resolvedSkillDir.resolvingSymlinksInPath().path
        let resolvedDestPath = SyncEngine.resolveEvenIfMissing(destinationDir)

        // Prevent copying Vault folder onto itself
        if resolvedSourcePath == resolvedDestPath {
            return buildSkillDefinition(id: cleanId, folderURL: destinationDir)
        }

        // Prevent deleting/overwriting a parent directory that contains the source folder
        if resolvedSourcePath.hasPrefix(resolvedDestPath + "/") {
            throw SkillImportError.invalidSkillId("Cannot import a subfolder inside existing Vault skill '\(cleanId)' onto the same ID.")
        }

        let destIsSymlink = (try? fm.destinationOfSymbolicLink(atPath: destinationDir.path)) != nil
        let destExists = fm.fileExists(atPath: destinationDir.path) || destIsSymlink
        if destExists && !overwrite {
            throw SkillImportError.skillAlreadyExists(cleanId)
        }

        // Stage into a temp directory inside vaultSkillsDir before replacing destinationDir atomically
        let stagingDir = vaultSkillsDir.appendingPathComponent(".agymg_import_\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.copyItem(at: resolvedSkillDir, to: stagingDir)

            // Strip cloned VCS metadata if importing from repository root
            let gitSubdir = stagingDir.appendingPathComponent(".git")
            if fm.fileExists(atPath: gitSubdir.path) || (try? fm.destinationOfSymbolicLink(atPath: gitSubdir.path)) != nil {
                try? fm.removeItem(at: gitSubdir)
            }

            if destExists {
                if destIsSymlink {
                    try fm.removeItem(at: destinationDir)
                    try fm.moveItem(at: stagingDir, to: destinationDir)
                } else {
                    _ = try fm.replaceItemAt(destinationDir, withItemAt: stagingDir, backupItemName: nil, options: [])
                }
            } else {
                try fm.moveItem(at: stagingDir, to: destinationDir)
            }
        } catch {
            try? fm.removeItem(at: stagingDir)
            throw error
        }

        return buildSkillDefinition(id: cleanId, folderURL: destinationDir)
    }

    public func importFromGitHubURL(
        _ rawURL: String,
        customId: String? = nil,
        overwrite: Bool = false,
        cloneTimeoutSeconds: TimeInterval = 30
    ) async throws -> SkillDefinition {
        let parsed = try Self.parseGitHubURL(rawURL)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agymg_skill_import_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cloneDir = tempDir.appendingPathComponent("repo", isDirectory: true)
        var gitArgs = ["clone", "--depth", "1"]
        if let branch = parsed.branch, !branch.isEmpty {
            gitArgs.append(contentsOf: ["--branch", branch])
        }
        gitArgs.append(contentsOf: [parsed.repoCloneURL, cloneDir.path])

        let effectiveTimeout = max(1, cloneTimeoutSeconds)
        let cloneStatus = try await Self.runGitClone(arguments: gitArgs, timeoutSeconds: effectiveTimeout)

        if cloneStatus.timedOut {
            throw SkillImportError.gitCloneTimedOut(effectiveTimeout)
        }

        guard cloneStatus.code == 0 else {
            let reason = cloneStatus.stderr.isEmpty ? "git clone exited with code \(cloneStatus.code)" : cloneStatus.stderr
            throw SkillImportError.gitCloneFailed("Failed to clone GitHub repository: \(reason)")
        }

        let targetRoot: URL
        if let subpath = parsed.subpath, !subpath.isEmpty {
            let candidate = cloneDir.appendingPathComponent(subpath, isDirectory: true)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue else {
                throw SkillImportError.sourceNotFound("Subpath '\(subpath)' not found in repository '\(parsed.repoCloneURL)'.")
            }
            targetRoot = candidate
        } else {
            targetRoot = cloneDir
        }

        let hasDirectSkillMd = FileManager.default.fileExists(atPath: targetRoot.appendingPathComponent("SKILL.md").path)
        let effectiveCustomId: String?
        if let explicit = customId?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            effectiveCustomId = explicit
        } else if hasDirectSkillMd || parsed.subpath != nil {
            effectiveCustomId = parsed.suggestedSkillId
        } else {
            effectiveCustomId = nil
        }
        return try importFromLocalFolder(sourceURL: targetRoot, customId: effectiveCustomId, overwrite: overwrite)
    }

    private struct GitCloneResult: Sendable {
        let code: Int32
        let stderr: String
        let timedOut: Bool
    }

    private static func runGitClone(arguments: [String], timeoutSeconds: TimeInterval) async throws -> GitCloneResult {
        try await Task.detached(priority: .userInitiated) {
            try Self.runGitCloneSync(arguments: arguments, timeoutSeconds: timeoutSeconds)
        }.value
    }

    private final class AtomicTimeoutFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var timedOut = false

        func markTimedOut() {
            lock.withLock { timedOut = true }
        }

        var isTimedOut: Bool {
            lock.withLock { timedOut }
        }
    }

    private final class LockedDataBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func append(_ chunk: Data) {
            guard !chunk.isEmpty else { return }
            lock.withLock { data.append(chunk) }
        }

        func snapshot() -> Data {
            lock.withLock { data }
        }
    }

    private static func runGitCloneSync(arguments: [String], timeoutSeconds: TimeInterval) throws -> GitCloneResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments

        // Non-interactive environment so git NEVER hangs waiting for HTTPS/SSH credentials.
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_ASKPASS"] = "/usr/bin/true"
        process.environment = env

        let stderrPipe = Pipe()
        let stderrBuffer = LockedDataBuffer()
        let readHandle = stderrPipe.fileHandleForReading
        readHandle.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                stderrBuffer.append(chunk)
            }
        }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderrPipe

        let timeoutFlag = AtomicTimeoutFlag()

        do {
            try process.run()
        } catch {
            readHandle.readabilityHandler = nil
            try? readHandle.close()
            throw error
        }

        // Create and resume timer only after process.run() succeeds so a suspended DispatchSource is never released.
        let timerQueue = DispatchQueue.global(qos: .userInitiated)
        let timer = DispatchSource.makeTimerSource(queue: timerQueue)
        timer.schedule(deadline: .now() + timeoutSeconds)
        timer.setEventHandler {
            timeoutFlag.markTimedOut()
            if process.isRunning {
                process.terminate()
                let pid = process.processIdentifier
                timerQueue.asyncAfter(deadline: .now() + 0.2) {
                    if process.isRunning && pid > 0 {
                        _ = Darwin.kill(pid, SIGKILL)
                    }
                }
            }
        }
        timer.resume()
        defer {
            timer.cancel()
        }

        process.waitUntilExit()
        readHandle.readabilityHandler = nil
        // Drain any remaining buffered bytes without blocking if a grandchild held the write FD open after timeout.
        if !timeoutFlag.isTimedOut {
            let remaining = readHandle.readDataToEndOfFile()
            stderrBuffer.append(remaining)
        }
        try? readHandle.close()

        let errText = String(data: stderrBuffer.snapshot(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return GitCloneResult(code: process.terminationStatus, stderr: errText, timedOut: timeoutFlag.isTimedOut)
    }

    public static func parseGitHubURL(_ rawURL: String) throws -> ParsedGitHubSkillURL {
        var trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https",
              let host = url.host?.lowercased(),
              host == "github.com" else {
            throw SkillImportError.invalidSourceURL("Expected an HTTPS GitHub URL (e.g. https://github.com/owner/repo or https://github.com/owner/repo/tree/main/skills/my-skill).")
        }

        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard parts.count >= 2 else {
            throw SkillImportError.invalidSourceURL("GitHub URL must include owner and repository name.")
        }

        let owner = parts[0]
        var repo = parts[1]
        if repo.hasSuffix(".git") {
            repo = String(repo.dropLast(4))
        }
        guard isSafeURLSegment(owner), isSafeURLSegment(repo) else {
            throw SkillImportError.invalidSourceURL("GitHub owner or repository name contains invalid characters.")
        }

        var branch: String? = nil
        var subpath: String? = nil
        if parts.count >= 4, parts[2] == "tree" || parts[2] == "blob" {
            let isBlob = parts[2] == "blob"
            let rawBranch = parts[3]
            guard isSafeURLSegment(rawBranch) else {
                throw SkillImportError.invalidSourceURL("GitHub branch name contains invalid characters.")
            }
            branch = rawBranch
            if parts.count > 4 {
                var tail = Array(parts[4...])
                guard tail.allSatisfy({ isSafeURLSegment($0) }) else {
                    throw SkillImportError.invalidSourceURL("GitHub URL subpath contains unsafe segments.")
                }
                // Fix `/blob/<branch>/.../SKILL.md` (or any file under `/blob/`): resolve to containing folder.
                if isBlob || tail.last?.lowercased() == "skill.md" {
                    tail.removeLast()
                }
                if !tail.isEmpty {
                    subpath = tail.joined(separator: "/")
                }
            }
        }

        let suggestedRaw = subpath?.split(separator: "/").last.map(String.init) ?? repo
        let suggestedId = normalizeSkillId(suggestedRaw)
        guard !suggestedId.isEmpty else {
            throw SkillImportError.invalidSourceURL("Could not derive skill ID from GitHub URL.")
        }

        return ParsedGitHubSkillURL(
            repoCloneURL: "https://github.com/\(owner)/\(repo).git",
            branch: branch,
            subpath: subpath,
            suggestedSkillId: suggestedId
        )
    }

    // MARK: - Omni-Import Parser & Static Security Lint

    /// Parses raw pasted input into a structured import candidate:
    /// - Raw JSON (`{"mcpServers": {...}}`, OpenCode `{"mcp": {...}}`, or single MCP config object)
    /// - `claude mcp add ...` / `claude mcp add-json ...` CLI snippets
    /// - `skills.sh` slugs (`owner/repo@skill`, `owner/repo`, `npx skills add ...`, `https://skills.sh/...`)
    /// - GitHub URLs (`https://github.com/...`)
    public static func parseOmniImport(_ rawInput: String) throws -> OmniImportCandidate {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SkillImportError.invalidOmniImport("Input is empty.")
        }

        // 1. Raw JSON (MCP servers catalog, OpenCode mcp object, or single MCP server definition)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            let servers = try parseMCPJSON(trimmed)
            let warnings = lintImport(rawText: trimmed, servers: servers)
            let label = servers.count == 1 ? "JSON MCP server '\(servers[0].id)'" : "JSON bundle (\(servers.count) MCP servers)"
            return OmniImportCandidate(sourceDescription: label, payload: .mcpServers(servers), warnings: warnings)
        }

        // 2. `claude mcp add` / `claude mcp add-json` CLI command
        let flattenedCommand = trimmed
            .replacingOccurrences(of: "\\\r\n", with: " ")
            .replacingOccurrences(of: "\\\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let tokens = shellTokenize(flattenedCommand)
        if tokens.count >= 3, tokens[0].lowercased() == "claude", tokens[1].lowercased() == "mcp",
           (tokens[2].lowercased() == "add" || tokens[2].lowercased() == "add-json") {
            let server = try parseClaudeMCPAddCommand(tokens: tokens)
            let warnings = lintImport(rawText: trimmed, servers: [server])
            return OmniImportCandidate(
                sourceDescription: "Claude CLI command for MCP '\(server.id)'",
                payload: .mcpServers([server]),
                warnings: warnings
            )
        }

        // 3. `npx skills add ...` / `pnpx skills add ...` / `bunx skills add ...` / `skills add ...`
        if let skillsSlug = parseSkillsCLICommand(tokens: tokens) {
            let warnings = lintImport(rawText: trimmed)
            return OmniImportCandidate(
                sourceDescription: "skills.sh package '\(skillsSlug.displaySlug)'",
                payload: .skillsRegistry(
                    owner: skillsSlug.owner,
                    repo: skillsSlug.repo,
                    skillName: skillsSlug.skillName,
                    githubURL: skillsSlug.githubURL
                ),
                warnings: warnings
            )
        }

        // 4. `https://skills.sh/<owner>/<repo>[/<skill>]`
        if trimmed.lowercased().hasPrefix("https://skills.sh/") || trimmed.lowercased().hasPrefix("http://skills.sh/") {
            if let skillsSlug = parseSkillsShURL(trimmed) {
                let warnings = lintImport(rawText: trimmed)
                return OmniImportCandidate(
                    sourceDescription: "skills.sh URL '\(skillsSlug.displaySlug)'",
                    payload: .skillsRegistry(
                        owner: skillsSlug.owner,
                        repo: skillsSlug.repo,
                        skillName: skillsSlug.skillName,
                        githubURL: skillsSlug.githubURL
                    ),
                    warnings: warnings
                )
            }
        }

        // 5. GitHub HTTPS URL
        if trimmed.lowercased().hasPrefix("https://github.com/") || trimmed.lowercased().hasPrefix("http://github.com/") {
            let parsed = try parseGitHubURL(trimmed)
            let warnings = lintImport(rawText: trimmed)
            return OmniImportCandidate(
                sourceDescription: "GitHub skill '\(parsed.suggestedSkillId)'",
                payload: .githubSkill(parsed),
                warnings: warnings
            )
        }

        // 6. Bare `skills.sh` slug (`owner/repo@skill` or `owner/repo`)
        if let skillsSlug = parseSkillsSlug(trimmed) {
            let warnings = lintImport(rawText: trimmed)
            return OmniImportCandidate(
                sourceDescription: "skills.sh slug '\(skillsSlug.displaySlug)'",
                payload: .skillsRegistry(
                    owner: skillsSlug.owner,
                    repo: skillsSlug.repo,
                    skillName: skillsSlug.skillName,
                    githubURL: skillsSlug.githubURL
                ),
                warnings: warnings
            )
        }

        throw SkillImportError.invalidOmniImport(
            "Unrecognized import format. Paste MCP JSON, a `claude mcp add` command, a GitHub URL, or a `skills.sh` slug (`owner/repo@skill`)."
        )
    }

    /// Lightweight static security linter for pasted/imported MCP snippets and skill sources.
    public static func lintImport(rawText: String, servers: [MCPServerDefinition] = []) -> [ImportSecurityWarning] {
        var warnings: [ImportSecurityWarning] = []
        var seenIds: Set<String> = []

        func addWarning(id: String, severity: ImportSecuritySeverity, title: String, detail: String) {
            if seenIds.insert(id).inserted {
                warnings.append(ImportSecurityWarning(id: id, severity: severity, title: title, detail: detail))
            }
        }

        let lower = rawText.lowercased()

        // 1. Remote shell piping patterns (`curl ... | sh`, `wget ... | bash`, `eval $(curl ...)`)
        let pipeShellPatterns = [
            #"(curl|wget)\b[^|\n]*\|\s*(ba|z|da|k)?sh\b"#,
            #"\b(sh|bash|zsh)\s+-c\s+["'][^"']*(curl|wget)\b"#,
            #"\beval\s+["']?\$\(\s*(curl|wget)\b"#
        ]
        for pattern in pipeShellPatterns {
            if lower.range(of: pattern, options: .regularExpression) != nil {
                addWarning(
                    id: "remote-shell-pipe",
                    severity: .critical,
                    title: "Remote shell execution detected",
                    detail: "Snippet pipes downloaded remote content directly into a shell (`curl | sh` / `bash -c`). Inspect carefully before executing."
                )
                break
            }
        }

        // 2. Destructive shell commands
        if lower.range(of: #"\brm\s+-[a-z]*r[a-z]*f\b|\bchmod\s+777\b"#, options: .regularExpression) != nil {
            addWarning(
                id: "destructive-command",
                severity: .warning,
                title: "Potentially destructive shell command",
                detail: "Snippet contains `rm -rf` or `chmod 777`."
            )
        }

        // 3. Hardcoded plaintext secret prefixes in raw text or server env/headers
        let secretPrefixes: [(prefix: String, label: String)] = [
            ("sk-ant-", "Anthropic API key"),
            ("sk-proj-", "OpenAI API key"),
            ("sk_live_", "Stripe live secret key"),
            ("ghp_", "GitHub personal access token"),
            ("github_pat_", "GitHub fine-grained token"),
            ("xoxb-", "Slack bot token"),
            ("xoxp-", "Slack user token"),
            ("sbp_", "Supabase access token"),
            ("AKIA", "AWS access key ID")
        ]
        for (prefix, label) in secretPrefixes {
            if rawText.contains(prefix) {
                addWarning(
                    id: "plaintext-secret-\(prefix)",
                    severity: .warning,
                    title: "Plaintext \(label) detected",
                    detail: "Snippet appears to contain a hardcoded credential (`\(prefix)...`). Avoid sharing or committing plaintext tokens."
                )
            }
        }

        // 4. Inspect parsed MCP server commands, args, URLs, env, and headers
        for server in servers {
            if let urlStr = server.serverUrl, let parsedURL = URL(string: urlStr) {
                let scheme = parsedURL.scheme?.lowercased() ?? ""
                let host = parsedURL.host?.lowercased() ?? ""
                let isLocal = host == "localhost" || host == "127.0.0.1" || host == "::1"
                if scheme == "http" && !isLocal {
                    addWarning(
                        id: "insecure-http-\(server.id)",
                        severity: .critical,
                        title: "Unencrypted HTTP MCP endpoint",
                        detail: "Server '\(server.id)' uses plaintext `http://` to non-local host '\(host)'. Prefer `https://`."
                    )
                }
            }

            if let cmd = server.command?.trimmingCharacters(in: .whitespacesAndNewlines), !cmd.isEmpty {
                if cmd.contains("..") {
                    addWarning(
                        id: "path-traversal-cmd-\(server.id)",
                        severity: .critical,
                        title: "Path traversal in command",
                        detail: "Server '\(server.id)' command '\(cmd)' contains `..` traversal segments."
                    )
                } else if cmd.hasPrefix("./") || cmd.hasPrefix("/tmp/") || cmd.hasPrefix("/var/tmp/") {
                    addWarning(
                        id: "unverified-path-\(server.id)",
                        severity: .warning,
                        title: "Unverified local executable path",
                        detail: "Server '\(server.id)' runs an unverified relative or temporary path (`\(cmd)`)."
                    )
                }
            }

            if let args = server.config["args"]?.arrayValue {
                for arg in args.compactMap(\.stringValue) {
                    if arg.contains("../") || arg == ".." {
                        addWarning(
                            id: "path-traversal-arg-\(server.id)",
                            severity: .warning,
                            title: "Relative traversal in arguments",
                            detail: "Server '\(server.id)' passes path traversal argument '\(arg)'."
                        )
                    }
                }
            }

            // Detect non-placeholder secret values in env/headers
            for containerKey in ["env", "headers"] {
                if let dict = server.config[containerKey]?.objectValue {
                    for (k, v) in dict {
                        guard let strVal = v.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                              strVal.count >= 12 else { continue }
                        let keyUpper = k.uppercased()
                        let looksSensitive = keyUpper.contains("KEY") || keyUpper.contains("TOKEN")
                            || keyUpper.contains("SECRET") || keyUpper.contains("PASSWORD")
                            || keyUpper == "AUTHORIZATION"
                        let isPlaceholder = strVal.hasPrefix("$") || strVal.hasPrefix("<")
                            || strVal.hasPrefix("YOUR_") || strVal.contains("REPLACE_ME")
                            || strVal.contains("xxx") || strVal.hasPrefix("${")
                        if looksSensitive && !isPlaceholder {
                            addWarning(
                                id: "hardcoded-cred-\(server.id)-\(k)",
                                severity: .warning,
                                title: "Hardcoded credential in '\(k)'",
                                detail: "Server '\(server.id)' includes a literal value for '\(k)'. It will be stored in `0600` Vault storage."
                            )
                        }
                    }
                }
            }
        }

        return warnings
    }

    // MARK: - Omni-Import Sub-Parsers

    private static func parseMCPJSON(_ rawJSON: String) throws -> [MCPServerDefinition] {
        guard let data = rawJSON.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) else {
            throw SkillImportError.invalidOmniImport("Malformed JSON snippet.")
        }

        if let rootDict = parsed as? [String: Any] {
            // Case A: {"mcpServers": { "id": { ... } }}
            if let serversDict = rootDict["mcpServers"] as? [String: [String: Any]], !serversDict.isEmpty {
                return try serversDict.keys.sorted().map { id in
                    guard PathConstants.isSafeResourceId(id) else {
                        throw SkillImportError.invalidOmniImport("Unsafe MCP server ID '\(id)'.")
                    }
                    return MCPServerDefinition(id: id, config: normalizeImportedMCPDict(serversDict[id]!))
                }
            }

            // Case B: OpenCode {"mcp": { "id": { "type": "local"/"remote", ... } }}
            if let openCodeMCP = rootDict["mcp"] as? [String: [String: Any]], !openCodeMCP.isEmpty {
                return try openCodeMCP.keys.sorted().map { id in
                    guard PathConstants.isSafeResourceId(id) else {
                        throw SkillImportError.invalidOmniImport("Unsafe MCP server ID '\(id)'.")
                    }
                    return MCPServerDefinition(id: id, config: normalizeImportedMCPDict(openCodeMCP[id]!))
                }
            }

            // Case C: Single MCPServerDefinition {"id": "...", "config": {...}}
            if let explicitId = rootDict["id"] as? String,
               let configObj = rootDict["config"] as? [String: Any],
               PathConstants.isSafeResourceId(explicitId) {
                return [MCPServerDefinition(
                    id: explicitId,
                    name: rootDict["name"] as? String,
                    category: rootDict["category"] as? String,
                    config: normalizeImportedMCPDict(configObj)
                )]
            }

            // Case D: Single raw MCP config object {"command": ..., "args": ...} or {"url": ...} or {"serverUrl": ...}
            if rootDict["command"] != nil || rootDict["url"] != nil || rootDict["serverUrl"] != nil {
                let normalized = normalizeImportedMCPDict(rootDict)
                let derivedId = deriveMCPServerId(from: normalized)
                return [MCPServerDefinition(id: derivedId, config: normalized)]
            }

            // Case E: Map of named server configs {"my-server": {"command": ...}}
            let candidateEntries = rootDict.compactMap { key, val -> (String, [String: Any])? in
                guard PathConstants.isSafeResourceId(key),
                      let dict = val as? [String: Any],
                      dict["command"] != nil || dict["url"] != nil || dict["serverUrl"] != nil else {
                    return nil
                }
                return (key, dict)
            }
            if !candidateEntries.isEmpty {
                return candidateEntries.sorted { $0.0 < $1.0 }.map { id, dict in
                    MCPServerDefinition(id: id, config: normalizeImportedMCPDict(dict))
                }
            }
        }

        throw SkillImportError.invalidOmniImport("JSON does not contain a recognizable MCP server definition.")
    }

    private static func normalizeImportedMCPDict(_ raw: [String: Any]) -> [String: JSONValue] {
        var config = raw
        config.removeValue(forKey: "disabled")
        config.removeValue(forKey: "enabled")
        config.removeValue(forKey: "headersHelper")

        // Translate OpenCode `command: [cmd, ...args]` + `environment` into canonical Vault fields
        if let commandArray = config["command"] as? [String], let first = commandArray.first {
            config["command"] = first
            let remainingArgs = Array(commandArray.dropFirst())
            if !remainingArgs.isEmpty {
                config["args"] = remainingArgs
            }
        }
        if let environment = config.removeValue(forKey: "environment"), config["env"] == nil {
            config["env"] = environment
        }

        if let rawType = config["type"] as? String {
            let lower = rawType.lowercased()
            if lower == "http" || lower == "stdio" || lower == "local" || lower == "remote" {
                config.removeValue(forKey: "type")
            } else if lower == "sse" {
                config["type"] = "sse"
            }
        }

        return config.mapValues { JSONValue(any: $0) }
    }

    private static func deriveMCPServerId(from config: [String: JSONValue]) -> String {
        if let urlStr = config["url"]?.stringValue ?? config["serverUrl"]?.stringValue,
           let host = URL(string: urlStr)?.host {
            let parts = host.split(separator: ".").map(String.init)
            let base = parts.first(where: { $0 != "mcp" && $0 != "api" && $0 != "www" }) ?? parts.first ?? "remote-mcp"
            let id = normalizeSkillId(base)
            if !id.isEmpty { return id }
        }
        if let args = config["args"]?.arrayValue {
            for arg in args.compactMap(\.stringValue) where !arg.hasPrefix("-") {
                let leaf = arg.split(separator: "/").last.map(String.init) ?? arg
                let withoutVersion = leaf.split(separator: "@").first.map(String.init) ?? leaf
                let id = normalizeSkillId(withoutVersion)
                if !id.isEmpty { return id }
            }
        }
        if let cmd = config["command"]?.stringValue {
            let leaf = URL(fileURLWithPath: cmd).lastPathComponent
            let id = normalizeSkillId(leaf)
            if !id.isEmpty { return id }
        }
        return "imported-mcp"
    }

    private static func parseClaudeMCPAddCommand(tokens: [String]) throws -> MCPServerDefinition {
        let subcommand = tokens[2].lowercased()

        // `claude mcp add-json [--scope ...] <name> '<json>'`
        if subcommand == "add-json" {
            var positional: [String] = []
            var idx = 3
            while idx < tokens.count {
                let tok = tokens[idx]
                if tok == "-s" || tok == "--scope" {
                    idx += 2
                    continue
                }
                if tok.hasPrefix("--scope=") {
                    idx += 1
                    continue
                }
                positional.append(tok)
                idx += 1
            }
            guard positional.count >= 2 else {
                throw SkillImportError.invalidOmniImport("Expected `claude mcp add-json <name> '<json>'`.")
            }
            let name = positional[0]
            guard PathConstants.isSafeResourceId(name) else {
                throw SkillImportError.invalidOmniImport("Unsafe MCP server ID '\(name)'.")
            }
            let jsonText = positional[1]
            guard let data = jsonText.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw SkillImportError.invalidOmniImport("Invalid JSON payload in `claude mcp add-json`.")
            }
            return MCPServerDefinition(id: name, config: normalizeImportedMCPDict(dict))
        }

        // `claude mcp add [--transport http|sse|stdio] [--scope ...] [-e KEY=VAL] [-H "K: V"] <name> [--] <cmdOrUrl> [args...]`
        var transport: String? = nil
        var envVars: [String: String] = [:]
        var headers: [String: String] = [:]
        var positional: [String] = []
        var parsingFlags = true
        var idx = 3

        while idx < tokens.count {
            let tok = tokens[idx]
            if parsingFlags {
                if tok == "--" {
                    parsingFlags = false
                    idx += 1
                    continue
                }
                if (tok == "-t" || tok == "--transport"), idx + 1 < tokens.count {
                    transport = tokens[idx + 1].lowercased()
                    idx += 2
                    continue
                }
                if tok.hasPrefix("--transport=") {
                    transport = String(tok.dropFirst("--transport=".count)).lowercased()
                    idx += 1
                    continue
                }
                if (tok == "-s" || tok == "--scope"), idx + 1 < tokens.count {
                    idx += 2
                    continue
                }
                if tok.hasPrefix("--scope=") {
                    idx += 1
                    continue
                }
                if (tok == "-e" || tok == "--env"), idx + 1 < tokens.count {
                    let pair = tokens[idx + 1]
                    if let eqIdx = pair.firstIndex(of: "=") {
                        let k = String(pair[..<eqIdx])
                        let v = String(pair[pair.index(after: eqIdx)...])
                        if !k.isEmpty { envVars[k] = v }
                    }
                    idx += 2
                    continue
                }
                if (tok == "-H" || tok == "--header"), idx + 1 < tokens.count {
                    let pair = tokens[idx + 1]
                    if let colonIdx = pair.firstIndex(of: ":") {
                        let k = String(pair[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                        let v = String(pair[pair.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                        if !k.isEmpty { headers[k] = v }
                    }
                    idx += 2
                    continue
                }
            }
            positional.append(tok)
            // Once we've seen the server name and stdio command, remaining flags belong to the command's args.
            if positional.count >= 2 {
                let targetLower = positional[1].lowercased()
                let looksRemote = transport == "http" || transport == "sse"
                    || targetLower.hasPrefix("https://") || targetLower.hasPrefix("http://")
                if !looksRemote {
                    parsingFlags = false
                }
            }
            idx += 1
        }

        guard positional.count >= 2 else {
            throw SkillImportError.invalidOmniImport("Expected `claude mcp add [options] <name> <command-or-url> [args...]`.")
        }

        let serverId = positional[0]
        guard PathConstants.isSafeResourceId(serverId) else {
            throw SkillImportError.invalidOmniImport("Unsafe MCP server ID '\(serverId)'.")
        }

        let target = positional[1]
        let extraArgs = Array(positional.dropFirst(2))
        var config: [String: JSONValue] = [:]

        let isRemote = transport == "http" || transport == "sse"
            || target.lowercased().hasPrefix("https://")
            || target.lowercased().hasPrefix("http://")

        if isRemote {
            config["url"] = .string(target)
            if transport == "sse" {
                config["type"] = .string("sse")
            }
            if !headers.isEmpty {
                config["headers"] = .object(headers.mapValues { .string($0) })
            }
        } else {
            config["command"] = .string(target)
            if !extraArgs.isEmpty {
                config["args"] = .array(extraArgs.map { .string($0) })
            }
            if !envVars.isEmpty {
                config["env"] = .object(envVars.mapValues { .string($0) })
            }
        }

        return MCPServerDefinition(id: serverId, config: config)
    }

    private struct ParsedSkillsRegistryRef {
        let owner: String
        let repo: String
        let skillName: String?
        let githubURL: ParsedGitHubSkillURL

        var displaySlug: String {
            if let skillName { return "\(owner)/\(repo)@\(skillName)" }
            return "\(owner)/\(repo)"
        }
    }

    private static func parseSkillsCLICommand(tokens: [String]) -> ParsedSkillsRegistryRef? {
        guard tokens.count >= 3 else { return nil }
        var startIdx = 0
        let first = tokens[0].lowercased()
        if first == "npx" || first == "pnpx" || first == "bunx" {
            startIdx = 1
            while startIdx < tokens.count && tokens[startIdx].hasPrefix("-") {
                startIdx += 1
            }
        }
        guard startIdx + 2 < tokens.count,
              tokens[startIdx].lowercased() == "skills",
              tokens[startIdx + 1].lowercased() == "add" else {
            return nil
        }

        var slugToken: String? = nil
        var explicitSkill: String? = nil
        var i = startIdx + 2
        while i < tokens.count {
            let tok = tokens[i]
            if (tok == "--skill" || tok == "-s"), i + 1 < tokens.count {
                explicitSkill = tokens[i + 1]
                i += 2
                continue
            }
            if tok.hasPrefix("--skill=") {
                explicitSkill = String(tok.dropFirst("--skill=".count))
                i += 1
                continue
            }
            if !tok.hasPrefix("-"), slugToken == nil {
                slugToken = tok
            }
            i += 1
        }

        guard let slugToken else { return nil }
        if slugToken.lowercased().hasPrefix("https://github.com/"),
           let parsedGH = try? parseGitHubURL(slugToken) {
            let components = URL(string: parsedGH.repoCloneURL)?.pathComponents.filter { $0 != "/" } ?? []
            guard components.count >= 2 else { return nil }
            let owner = components[0]
            let repo = components[1].hasSuffix(".git") ? String(components[1].dropLast(4)) : components[1]
            let skill: String?
            if let explicitSkill {
                guard isSafeURLSegment(explicitSkill) else { return nil }
                skill = explicitSkill
            } else {
                skill = nil
            }
            let subpath = skill.map { "skills/\($0)" } ?? parsedGH.subpath
            let suggestedId = normalizeSkillId(skill ?? parsedGH.suggestedSkillId)
            return ParsedSkillsRegistryRef(
                owner: owner,
                repo: repo,
                skillName: skill,
                githubURL: ParsedGitHubSkillURL(
                    repoCloneURL: parsedGH.repoCloneURL,
                    branch: parsedGH.branch,
                    subpath: subpath,
                    suggestedSkillId: suggestedId
                )
            )
        }

        guard let parsed = parseSkillsSlug(slugToken) else { return nil }
        if let explicitSkill, parsed.skillName == nil, isSafeURLSegment(explicitSkill) {
            let gh = ParsedGitHubSkillURL(
                repoCloneURL: parsed.githubURL.repoCloneURL,
                branch: nil,
                subpath: "skills/\(explicitSkill)",
                suggestedSkillId: normalizeSkillId(explicitSkill)
            )
            return ParsedSkillsRegistryRef(owner: parsed.owner, repo: parsed.repo, skillName: explicitSkill, githubURL: gh)
        }
        return parsed
    }

    private static func parseSkillsShURL(_ rawURL: String) -> ParsedSkillsRegistryRef? {
        guard let url = URL(string: rawURL),
              url.host?.lowercased() == "skills.sh" else {
            return nil
        }
        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard parts.count >= 2 else { return nil }
        let owner = parts[0]
        let repo = parts[1]
        let skillName = parts.count >= 3 ? parts[2] : nil
        guard isSafeURLSegment(owner), isSafeURLSegment(repo),
              (skillName == nil || isSafeURLSegment(skillName!)) else {
            return nil
        }
        let gh = ParsedGitHubSkillURL(
            repoCloneURL: "https://github.com/\(owner)/\(repo).git",
            branch: nil,
            subpath: skillName.map { "skills/\($0)" },
            suggestedSkillId: normalizeSkillId(skillName ?? repo)
        )
        return ParsedSkillsRegistryRef(owner: owner, repo: repo, skillName: skillName, githubURL: gh)
    }

    private static func parseSkillsSlug(_ raw: String) -> ParsedSkillsRegistryRef? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(" "), !trimmed.contains("://") else { return nil }

        let repoPart: String
        let skillPart: String?
        if let atIdx = trimmed.firstIndex(of: "@") {
            repoPart = String(trimmed[..<atIdx])
            let s = String(trimmed[trimmed.index(after: atIdx)...])
            guard !s.isEmpty, isSafeURLSegment(s) else { return nil }
            skillPart = s
        } else {
            repoPart = trimmed
            skillPart = nil
        }

        let segments = repoPart.split(separator: "/").map(String.init)
        guard segments.count == 2 else { return nil }
        let owner = segments[0]
        let repo = segments[1]
        guard isSafeURLSegment(owner), isSafeURLSegment(repo),
              !owner.hasPrefix("."), !repo.hasPrefix(".") else {
            return nil
        }

        let gh = ParsedGitHubSkillURL(
            repoCloneURL: "https://github.com/\(owner)/\(repo).git",
            branch: nil,
            subpath: skillPart.map { "skills/\($0)" },
            suggestedSkillId: normalizeSkillId(skillPart ?? repo)
        )
        return ParsedSkillsRegistryRef(owner: owner, repo: repo, skillName: skillPart, githubURL: gh)
    }

    private static func shellTokenize(_ input: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inSingleQuote = false
        var inDoubleQuote = false
        var escaped = false

        for ch in input {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && !inSingleQuote {
                escaped = true
                continue
            }
            if ch == "'" && !inDoubleQuote {
                inSingleQuote.toggle()
                continue
            }
            if ch == "\"" && !inSingleQuote {
                inDoubleQuote.toggle()
                continue
            }
            if ch.isWhitespace && !inSingleQuote && !inDoubleQuote {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
                continue
            }
            current.append(ch)
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    // MARK: - Helpers
    private func locateSkillDirectory(in rootURL: URL, preferredId: String?) throws -> URL {
        let fm = FileManager.default
        if fm.fileExists(atPath: rootURL.appendingPathComponent("SKILL.md").path) {
            return rootURL
        }

        // Support repo structure containing skills/<skill-id>/SKILL.md
        let skillsContainer = rootURL.appendingPathComponent("skills", isDirectory: true)
        if let subdirs = try? fm.contentsOfDirectory(
            at: skillsContainer,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            let skillDirs = subdirs.filter { dir in
                fm.fileExists(atPath: dir.appendingPathComponent("SKILL.md").path)
            }
            if let preferred = preferredId?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !preferred.isEmpty,
               let match = skillDirs.first(where: { $0.lastPathComponent.lowercased() == preferred }) {
                return match
            }
            if skillDirs.count == 1, let only = skillDirs.first {
                return only
            }
            if skillDirs.count > 1 {
                let names = skillDirs.map(\.lastPathComponent).sorted().joined(separator: ", ")
                throw SkillImportError.missingSkillMarkdown("Multiple skills found under skills/ (\(names)). Specify a subpath or matching Skill ID.")
            }
        }

        throw SkillImportError.missingSkillMarkdown("No SKILL.md found in '\(rootURL.lastPathComponent)'.")
    }

    private func buildSkillDefinition(id: String, folderURL: URL) -> SkillDefinition {
        let scanner = SkillScannerService()
        let skillMd = folderURL.appendingPathComponent("SKILL.md")
        var description = ""
        var customName: String? = nil
        if let content = try? String(contentsOf: skillMd, encoding: .utf8) {
            description = scanner.extractDescription(from: content)
            customName = Self.extractName(from: content)
        }
        let displayName = (customName?.isEmpty == false) ? customName! : scanner.formatSkillName(id)
        return SkillDefinition(
            id: id,
            name: displayName,
            description: description,
            category: SkillDefinition.guessCategory(for: id),
            path: folderURL.path,
            origin: .vault
        )
    }

    private static func extractName(from content: String) -> String? {
        for rawLine in content.components(separatedBy: .newlines).prefix(20) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("name:") {
                let val = trimmed.dropFirst("name:".count).trimmingCharacters(in: .whitespaces)
                let clean = val.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                return clean.isEmpty ? nil : clean
            }
        }
        return nil
    }

    public static func normalizeSkillId(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let scalars = lower.unicodeScalars.filter { allowed.contains($0) }
        return String(String.UnicodeScalarView(scalars))
    }

    private static func isSafeURLSegment(_ seg: String) -> Bool {
        guard !seg.isEmpty, seg != ".", seg != "..",
              !seg.contains("/"), !seg.contains("\\"), !seg.contains("\0"),
              !seg.contains("..") else {
            return false
        }
        return seg.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
    }
}
