import Foundation
import Observation

@MainActor
@Observable
public final class SkillEditorState {
    public let skill: SkillDefinition

    public var content: String = ""
    public var originalContent: String = ""
    public var isLoading: Bool = true
    public var errorMessage: String? = nil
    public var statusFeedback: String? = nil
    public var targetFileURL: URL? = nil
    public var availableFiles: [URL] = []
    public private(set) var hasForkedToVault: Bool = false

    @ObservationIgnored private var loadGeneration: UInt64 = 0
    @ObservationIgnored private var feedbackClearTask: Task<Void, Never>?

    public init(skill: SkillDefinition) {
        self.skill = skill
    }

    public var isReadOnly: Bool {
        !hasForkedToVault && skill.origin == .builtin
    }

    public var isModified: Bool {
        content != originalContent
    }

    public var lineCount: Int {
        Self.countLines(in: content)
    }

    /// Zero-allocation line counter supporting LF, CR, and CRLF line endings.
    public nonisolated static func countLines(in text: String) -> Int {
        guard !text.isEmpty else { return 1 }
        var count = 1
        var prevCR = false
        for byte in text.utf8 {
            if byte == 0x0D { // \r
                count += 1
                prevCR = true
            } else if byte == 0x0A { // \n
                if !prevCR {
                    count += 1
                }
                prevCR = false
            } else {
                prevCR = false
            }
        }
        return count
    }

    public var characterCount: Int {
        content.count
    }

    // MARK: - Asynchronous Off-Main-Actor Loading

    /// Discovers skill markdown/reference/script files and loads the initial file off `@MainActor`.
    public func discoverAndLoadFilesAsync() async {
        loadGeneration &+= 1
        let generation = loadGeneration
        isLoading = true
        errorMessage = nil

        let skillPath = skill.path
        let fallbackTemplate = Self.fallbackTemplate(for: skill)

        let discovery = await Task.detached(priority: .userInitiated) {
            let baseDir = URL(fileURLWithPath: skillPath)
            let files = Self.discoverFiles(at: baseDir)
            if let first = files.first {
                do {
                    let readText = try String(contentsOf: first, encoding: .utf8)
                    return DiscoveryLoadResult.loaded(files: files, targetURL: first, text: readText)
                } catch {
                    return DiscoveryLoadResult.failed(
                        files: files,
                        targetURL: first,
                        message: "Could not read file (\(first.lastPathComponent)): \(error.localizedDescription)"
                    )
                }
            } else {
                let fallbackURL = baseDir.appendingPathComponent("SKILL.md")
                return DiscoveryLoadResult.fallback(targetURL: fallbackURL, template: fallbackTemplate)
            }
        }.value

        guard !Task.isCancelled, generation == loadGeneration else { return }
        applyDiscoveryResult(discovery)
    }

    /// Loads a single skill file off `@MainActor`.
    public func loadFileAsync(url: URL) async {
        loadGeneration &+= 1
        let generation = loadGeneration
        targetFileURL = url
        isLoading = true
        errorMessage = nil

        let readResult: Result<String, Error> = await Task.detached(priority: .userInitiated) {
            do {
                return .success(try String(contentsOf: url, encoding: .utf8))
            } catch {
                return .failure(error)
            }
        }.value

        guard !Task.isCancelled, generation == loadGeneration else { return }
        switch readResult {
        case .success(let readText):
            content = readText
            originalContent = readText
            isLoading = false
        case .failure(let error):
            errorMessage = "Could not read file (\(url.lastPathComponent)): \(error.localizedDescription)"
            isLoading = false
        }
    }

    /// Saves modified editable files before switching asynchronously to another file in the skill bundle.
    public func switchToFileAsync(_ url: URL, onSave: ((String) -> Void)? = nil) async {
        if isModified && !isReadOnly {
            saveChanges(onSave: onSave)
        }
        await loadFileAsync(url: url)
    }

    // MARK: - Synchronous Compatibility APIs (Used by Legacy Views & Tests)

    public func discoverAndLoadFiles() {
        loadGeneration &+= 1
        let baseDir = URL(fileURLWithPath: skill.path)
        let files = Self.discoverFiles(at: baseDir)

        if let first = files.first {
            availableFiles = files
            loadFile(url: first)
        } else {
            let fallbackURL = baseDir.appendingPathComponent("SKILL.md")
            applyDiscoveryResult(.fallback(targetURL: fallbackURL, template: Self.fallbackTemplate(for: skill)))
        }
    }

    public func switchToFile(_ url: URL, onSave: ((String) -> Void)? = nil) {
        if isModified && !isReadOnly {
            saveChanges(onSave: onSave)
        }
        loadFile(url: url)
    }

    public func loadFile(url: URL) {
        loadGeneration &+= 1
        targetFileURL = url
        isLoading = true
        errorMessage = nil

        do {
            let readText = try String(contentsOf: url, encoding: .utf8)
            content = readText
            originalContent = readText
            isLoading = false
        } catch {
            errorMessage = "Could not read file (\(url.lastPathComponent)): \(error.localizedDescription)"
            isLoading = false
        }
    }

    // MARK: - Editing, Saving & Forking

    public func discardChanges() {
        content = originalContent
        statusFeedback = "Changes discarded"
    }

    public func saveChanges(onSave: ((String) -> Void)? = nil) {
        guard !isReadOnly else {
            statusFeedback = "Error: Built-in skills are read-only. Fork to Master Vault to edit."
            return
        }
        guard let url = targetFileURL else { return }
        do {
            let parentDir = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
            try content.write(to: url, atomically: true, encoding: .utf8)
            originalContent = content
            let savedMessage = "✓ Saved: \(url.lastPathComponent)"
            statusFeedback = savedMessage
            onSave?(content)

            feedbackClearTask?.cancel()
            feedbackClearTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled, let self else { return }
                if self.statusFeedback == savedMessage {
                    self.statusFeedback = nil
                }
            }
        } catch {
            statusFeedback = "Error: \(error.localizedDescription)"
        }
    }

    @discardableResult
    public func forkToVault() -> SkillDefinition? {
        guard PathConstants.isSafeResourceId(skill.id) else {
            statusFeedback = "Error forking to Vault: invalid skill ID '\(skill.id)'"
            return nil
        }

        var sourceURL = URL(fileURLWithPath: skill.path)
        if sourceURL.lastPathComponent.lowercased() == "skill.md" {
            sourceURL = sourceURL.deletingLastPathComponent()
        }
        let vaultSkillsDir = PathConstants.vaultSkillsDirectory
        let targetURL = vaultSkillsDir.appendingPathComponent(skill.id)
        let fm = FileManager.default

        do {
            try fm.createDirectory(at: vaultSkillsDir, withIntermediateDirectories: true)

            let resolvedSource = sourceURL.resolvingSymlinksInPath().path
            let resolvedTarget = (fm.fileExists(atPath: targetURL.path) ? targetURL.resolvingSymlinksInPath() : targetURL.standardizedFileURL).path
            if resolvedSource == resolvedTarget && fm.fileExists(atPath: targetURL.path) {
                var newSkill = skill
                newSkill.origin = .vault
                newSkill.path = targetURL.path
                hasForkedToVault = true
                rebindEditorToVaultDirectory(targetURL, previousSourceDir: sourceURL)
                statusFeedback = "✓ Forked to Master Vault (\(skill.id))"
                return newSkill
            }

            let stagingURL = vaultSkillsDir.appendingPathComponent(".agymg_fork_\(UUID().uuidString)")
            do {
                try fm.copyItem(at: sourceURL, to: stagingURL)
                if fm.fileExists(atPath: targetURL.path) {
                    try fm.removeItem(at: targetURL)
                }
                try fm.moveItem(at: stagingURL, to: targetURL)
            } catch {
                try? fm.removeItem(at: stagingURL)
                throw error
            }

            var newSkill = skill
            newSkill.origin = .vault
            newSkill.path = targetURL.path
            hasForkedToVault = true
            rebindEditorToVaultDirectory(targetURL, previousSourceDir: sourceURL)
            statusFeedback = "✓ Forked to Master Vault (\(skill.id))"
            return newSkill
        } catch {
            statusFeedback = "Error forking to Vault: \(error.localizedDescription)"
            return nil
        }
    }

    /// Rebuilds `availableFiles` from the forked Vault directory, maps the active file's relative path
    /// into the Vault fork (falling back to Vault `SKILL.md`), and reloads content so the editor never
    /// points back at read-only built-in files or mismatches `targetFileURL` and `content`.
    private func rebindEditorToVaultDirectory(_ vaultSkillDir: URL, previousSourceDir: URL) {
        let previousURL = targetFileURL
        let forkedFiles = Self.discoverFiles(at: vaultSkillDir)
        availableFiles = forkedFiles

        let resolvedSourcePrefix = previousSourceDir.resolvingSymlinksInPath().path
        let rawSourcePrefix = previousSourceDir.standardizedFileURL.path

        var mappedURL: URL? = nil
        if let previousURL {
            let candidatePaths = [
                previousURL.resolvingSymlinksInPath().path,
                previousURL.standardizedFileURL.path
            ]
            for candidatePath in candidatePaths {
                let prefixWithSlash: String
                if candidatePath.hasPrefix(resolvedSourcePrefix + "/") {
                    prefixWithSlash = resolvedSourcePrefix + "/"
                } else if candidatePath.hasPrefix(rawSourcePrefix + "/") {
                    prefixWithSlash = rawSourcePrefix + "/"
                } else {
                    continue
                }
                let relativePath = String(candidatePath.dropFirst(prefixWithSlash.count))
                if !relativePath.isEmpty {
                    let candidateVaultFile = vaultSkillDir.appendingPathComponent(relativePath)
                    if FileManager.default.fileExists(atPath: candidateVaultFile.path) {
                        mappedURL = candidateVaultFile
                        break
                    }
                }
            }
        }

        let fallbackMain = vaultSkillDir.appendingPathComponent("SKILL.md")
        let nextURL: URL
        if let mappedURL {
            nextURL = mappedURL
        } else if let firstDiscovered = forkedFiles.first {
            nextURL = firstDiscovered
        } else {
            nextURL = fallbackMain
        }

        targetFileURL = nextURL
        if let reloaded = try? String(contentsOf: nextURL, encoding: .utf8) {
            content = reloaded
            originalContent = reloaded
            errorMessage = nil
        }
    }

    // MARK: - Nonisolated File Discovery Helpers

    private enum DiscoveryLoadResult: Sendable {
        case loaded(files: [URL], targetURL: URL, text: String)
        case failed(files: [URL], targetURL: URL, message: String)
        case fallback(targetURL: URL, template: String)
    }

    private func applyDiscoveryResult(_ result: DiscoveryLoadResult) {
        switch result {
        case .loaded(let files, let targetURL, let text):
            availableFiles = files
            targetFileURL = targetURL
            content = text
            originalContent = text
            errorMessage = nil
            isLoading = false
        case .failed(let files, let targetURL, let message):
            availableFiles = files
            targetFileURL = targetURL
            errorMessage = message
            isLoading = false
        case .fallback(let targetURL, let template):
            availableFiles = []
            targetFileURL = targetURL
            content = template
            originalContent = template
            errorMessage = nil
            isLoading = false
        }
    }

    private nonisolated static func discoverFiles(at baseDir: URL) -> [URL] {
        var files: [URL] = []
        let fm = FileManager.default

        if baseDir.pathExtension.lowercased() == "md" {
            files.append(baseDir)
        } else {
            let mainMd = baseDir.appendingPathComponent("SKILL.md")
            if fm.fileExists(atPath: mainMd.path) {
                files.append(mainMd)
            }
            files.append(contentsOf: listDirectoryFiles(at: baseDir.appendingPathComponent("references")))
            files.append(contentsOf: listDirectoryFiles(at: baseDir.appendingPathComponent("scripts")))
        }
        return files
    }

    private nonisolated static func listDirectoryFiles(at url: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: []))?
            .filter { fileURL in
                guard !fileURL.lastPathComponent.hasPrefix(".") else { return false }
                let isDirectory = (try? fileURL.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                return !isDirectory
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
    }

    private nonisolated static func fallbackTemplate(for skill: SkillDefinition) -> String {
        """
        ---
        name: \(skill.id)
        description: \(skill.description.isEmpty ? "Skill description here" : skill.description)
        ---

        # \(skill.name)

        Write skill instructions and rules here.
        """
    }
}
