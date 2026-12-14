import Foundation
import Darwin

public enum WatchedLocationKind: String, Sendable, Equatable, Hashable {
    case antigravityConfig
    case claudeConfig
    case claudeSkills
    case agentsSkills
    case openCodeConfig
    case vault
    case custom
}

public struct WatchedEvent: Sendable, Equatable {
    public let kind: WatchedLocationKind
    public let url: URL
    public let timestamp: Date

    public init(kind: WatchedLocationKind, url: URL, timestamp: Date = Date()) {
        self.kind = kind
        self.url = url
        self.timestamp = timestamp
    }
}

/// Event-driven, debounced `DispatchSourceFileSystemObject` watcher for Vault and agent config directories.
/// Produces zero idle polling wakeups, fingerprints real watched files (`mtime_ns` + `size` + `inode`) to suppress
/// noise (`.lock`, `.tmp`, `cache/`, `logs/`, `locks/`, duplicate OS events), and automatically re-arms watches on
/// atomic file replacement (rename/delete).
public final class VaultFileWatcher: @unchecked Sendable {
    public struct WatchTarget: Sendable, Hashable {
        public let kind: WatchedLocationKind
        public let url: URL
        public let isFile: Bool
        /// Optional explicit list of filenames inside a watched directory whose fingerprints trigger events.
        /// When `nil`, all non-noise top-level entries in the directory are fingerprinted.
        public let watchedFiles: [String]?

        public init(
            kind: WatchedLocationKind,
            url: URL,
            isFile: Bool = false,
            watchedFiles: [String]? = nil
        ) {
            self.kind = kind
            self.url = url
            self.isFile = isFile
            self.watchedFiles = watchedFiles
        }
    }

    private struct ActiveSource {
        let target: WatchTarget
        let source: DispatchSourceFileSystemObject
        let fd: Int32
    }

    private struct FileStamp: Equatable {
        let exists: Bool
        let inode: UInt64
        let size: Int64
        let mtimeSec: Int
        let mtimeNsec: Int

        static let missing = FileStamp(exists: false, inode: 0, size: 0, mtimeSec: 0, mtimeNsec: 0)
    }

    private struct TargetFingerprint: Equatable {
        let entries: [String: FileStamp]
    }

    private let queue = DispatchQueue(label: "com.nikolastanojevic.agymg.vault-file-watcher", qos: .utility)
    private let explicitTargets: [WatchTarget]?
    private let debounceInterval: TimeInterval

    private var configuredTargets: [WatchTarget] = []
    private var activeSources: [WatchTarget: ActiveSource] = [:]
    private var lastFingerprints: [WatchTarget: TargetFingerprint] = [:]
    private var pendingDebounceItems: [WatchedLocationKind: DispatchWorkItem] = [:]
    private var continuations: [UUID: AsyncStream<WatchedEvent>.Continuation] = [:]
    private var onEventHandler: (@Sendable (WatchedEvent) -> Void)?
    private var running = false

    public init(
        targets: [WatchTarget]? = nil,
        debounceInterval: TimeInterval = 0.5
    ) {
        self.explicitTargets = targets
        self.debounceInterval = max(0.01, debounceInterval)
    }

    deinit {
        stop()
    }

    public var isRunning: Bool {
        queue.sync { running }
    }

    public static func defaultTargets() -> [WatchTarget] {
        [
            WatchTarget(
                kind: .antigravityConfig,
                url: PathConstants.globalConfigDirectory,
                isFile: false,
                watchedFiles: ["mcp_config.json", "config.json"]
            ),
            WatchTarget(kind: .claudeConfig, url: PathConstants.claudeConfigFile, isFile: true),
            WatchTarget(kind: .claudeSkills, url: PathConstants.claudeGlobalSkillsDirectory, isFile: false),
            WatchTarget(kind: .agentsSkills, url: PathConstants.agentsGlobalSkillsDirectory, isFile: false),
            WatchTarget(
                kind: .openCodeConfig,
                url: PathConstants.openCodeConfigDirectory,
                isFile: false,
                watchedFiles: ["opencode.json", "opencode.jsonc"]
            ),
            WatchTarget(
                kind: .vault,
                url: PathConstants.vaultDirectory,
                isFile: false,
                watchedFiles: ["master_mcp.json", "projects.json", "global_selection.json", "presets.json"]
            ),
            WatchTarget(kind: .vault, url: PathConstants.vaultSkillsDirectory, isFile: false),
            WatchTarget(kind: .vault, url: PathConstants.vaultPluginsDirectory, isFile: false)
        ]
    }

    /// Returns an `AsyncStream<WatchedEvent>` receiving debounced filesystem change events.
    public func events() -> AsyncStream<WatchedEvent> {
        AsyncStream { continuation in
            let id = UUID()
            let watcherQueue = self.queue
            watcherQueue.async { [weak self] in
                guard let self else {
                    continuation.finish()
                    return
                }
                self.continuations[id] = continuation
            }
            continuation.onTermination = { [weak self] _ in
                watcherQueue.async { [weak self] in
                    self?.continuations.removeValue(forKey: id)
                }
            }
        }
    }

    /// Starts watching configured targets. Automatically no-ops under `XCTest` when using live defaults without custom directories.
    public func start(onEvent: (@Sendable (WatchedEvent) -> Void)? = nil) {
        if explicitTargets == nil && PathConstants.isRunningUnderTests && PathConstants.customGeminiDirectory == nil {
            return
        }

        queue.sync {
            if let onEvent {
                self.onEventHandler = onEvent
            }
            guard !self.running else { return }
            self.running = true

            let targets = self.explicitTargets ?? Self.defaultTargets()
            self.configuredTargets = targets
            self.lastFingerprints.removeAll()
            for target in targets {
                self.installSourceIfPresent(for: target)
            }
        }
    }

    /// Stops all filesystem watchers and releases all open file descriptors.
    public func stop() {
        queue.sync {
            self.running = false
            for (_, item) in self.pendingDebounceItems {
                item.cancel()
            }
            self.pendingDebounceItems.removeAll()

            for (_, active) in self.activeSources {
                active.source.cancel()
            }
            self.activeSources.removeAll()
            self.configuredTargets.removeAll()
            self.lastFingerprints.removeAll()

            let currentContinuations = self.continuations.values
            self.continuations.removeAll()
            for cont in currentContinuations {
                cont.finish()
            }
        }
    }

    private func installSourceIfPresent(for target: WatchTarget) {
        guard running else { return }
        let fm = FileManager.default
        let resolvedURL = target.url.resolvingSymlinksInPath()
        guard fm.fileExists(atPath: resolvedURL.path) else { return }

        // Capture baseline fingerprint once so atomic re-arms keep the pre-change baseline for delta detection.
        if lastFingerprints[target] == nil {
            lastFingerprints[target] = Self.computeFingerprint(for: target)
        }

        let fd = Darwin.open(resolvedURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let mask: DispatchSource.FileSystemEvent = [.write, .rename, .delete, .extend]

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: mask,
            queue: queue
        )

        source.setEventHandler { [weak self] in
            guard let self, self.running else { return }
            let flags = source.data
            self.scheduleDebouncedEvent(for: target)

            // Atomic renames replace the inode of a watched file (e.g. ~/.claude.json); re-arm the FD on the new inode.
            if flags.contains(.delete) || flags.contains(.rename) {
                self.rearmSource(for: target)
            }
        }

        source.setCancelHandler {
            Darwin.close(fd)
        }

        activeSources[target] = ActiveSource(target: target, source: source, fd: fd)
        source.resume()
    }

    private func rearmSource(for target: WatchTarget) {
        if let existing = activeSources.removeValue(forKey: target) {
            existing.source.cancel()
        }
        queue.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.installSourceIfPresent(for: target)
        }
    }

    private func scheduleDebouncedEvent(for target: WatchTarget) {
        let kind = target.kind
        pendingDebounceItems[kind]?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.running else { return }
            self.pendingDebounceItems.removeValue(forKey: kind)

            // Verify across all watched targets of this kind that at least one real watched file actually changed.
            var changedTarget: WatchTarget? = nil
            for candidate in self.configuredTargets where candidate.kind == kind {
                let currentFingerprint = Self.computeFingerprint(for: candidate)
                if self.lastFingerprints[candidate] != currentFingerprint {
                    self.lastFingerprints[candidate] = currentFingerprint
                    if changedTarget == nil {
                        changedTarget = candidate
                    }
                }
            }
            guard let emittedTarget = changedTarget else { return }

            let event = WatchedEvent(kind: kind, url: emittedTarget.url, timestamp: Date())
            self.onEventHandler?(event)
            for continuation in self.continuations.values {
                continuation.yield(event)
            }
        }
        pendingDebounceItems[kind] = workItem
        queue.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
    }

    // MARK: - Content Fingerprinting & Noise Filtering

    static func isIgnoredEntryName(_ name: String) -> Bool {
        if name.isEmpty || name.hasPrefix(".") {
            return true
        }
        let lower = name.lowercased()
        if lower == "locks" || lower == "cache" || lower == "logs" || lower == "backups" || lower == "synced" {
            return true
        }
        if lower == "active_context.json" || lower == "usage_index.json" {
            return true
        }
        if lower.hasSuffix(".lock")
            || lower.hasSuffix(".tmp")
            || lower.hasSuffix(".bak")
            || lower.hasSuffix(".backup")
            || lower.hasSuffix(".log")
            || lower.hasSuffix(".swp")
            || lower.hasSuffix(".part") {
            return true
        }
        if lower.contains(".corrupt-") || lower.contains(".tmp.") || lower.contains(".log.") {
            return true
        }
        return false
    }

    private static func fileStamp(atPath path: String, followSymlinks: Bool) -> FileStamp {
        var st = Darwin.stat()
        let rc = followSymlinks ? stat(path, &st) : lstat(path, &st)
        guard rc == 0 else { return .missing }
        return FileStamp(
            exists: true,
            inode: st.st_ino,
            size: st.st_size,
            mtimeSec: st.st_mtimespec.tv_sec,
            mtimeNsec: st.st_mtimespec.tv_nsec
        )
    }

    private static func computeFingerprint(for target: WatchTarget) -> TargetFingerprint {
        let resolvedURL = target.url.resolvingSymlinksInPath()
        if target.isFile {
            let stamp = fileStamp(atPath: resolvedURL.path, followSymlinks: true)
            return TargetFingerprint(entries: [resolvedURL.lastPathComponent: stamp])
        }

        var entries: [String: FileStamp] = [:]
        if let watchedFiles = target.watchedFiles {
            for filename in watchedFiles {
                let filePath = resolvedURL.appendingPathComponent(filename).path
                entries[filename] = fileStamp(atPath: filePath, followSymlinks: true)
            }
            return TargetFingerprint(entries: entries)
        }

        guard let names = try? FileManager.default.contentsOfDirectory(atPath: resolvedURL.path) else {
            return TargetFingerprint(entries: [:])
        }

        for name in names where !isIgnoredEntryName(name) {
            let childURL = resolvedURL.appendingPathComponent(name)
            entries[name] = fileStamp(atPath: childURL.path, followSymlinks: false)

            // For skill/plugin subdirectories, also stamp key manifest files so edits inside them change the fingerprint.
            var resolvedStat = Darwin.stat()
            if stat(childURL.path, &resolvedStat) == 0,
               (resolvedStat.st_mode & S_IFMT) == S_IFDIR {
                for manifest in ["SKILL.md", "plugin.json", "mcp_config.json"] {
                    let manifestPath = childURL.appendingPathComponent(manifest).path
                    let stamp = fileStamp(atPath: manifestPath, followSymlinks: true)
                    if stamp.exists {
                        entries["\(name)/\(manifest)"] = stamp
                    }
                }
            }
        }
        return TargetFingerprint(entries: entries)
    }
}
