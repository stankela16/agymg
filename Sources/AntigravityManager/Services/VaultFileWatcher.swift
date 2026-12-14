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

    private static let maxChildSourcesPerTarget = 128
    private static let rearmRetryDelays: [TimeInterval] = [0.05, 0.15, 0.4]

    private let queue = DispatchQueue(label: "com.nikolastanojevic.agymg.vault-file-watcher", qos: .utility)
    private let queueKey = DispatchSpecificKey<UInt8>()
    private let explicitTargets: [WatchTarget]?
    private let debounceInterval: TimeInterval

    private var configuredTargets: [WatchTarget] = []
    private var activeSources: [WatchTarget: ActiveSource] = [:]
    private var activeChildSources: [WatchTarget: [String: ActiveSource]] = [:]
    private var parentFallbackSources: [WatchTarget: ActiveSource] = [:]
    private var pendingRearmItems: [WatchTarget: DispatchWorkItem] = [:]
    private var lastFingerprints: [WatchTarget: TargetFingerprint] = [:]
    private var pendingDebounceItems: [WatchedLocationKind: DispatchWorkItem] = [:]
    private var continuations: [UUID: AsyncStream<WatchedEvent>.Continuation] = [:]
    private var onEventHandler: (@Sendable (WatchedEvent) -> Void)?
    private var running = false
    private var runGeneration: UInt64 = 0

    public init(
        targets: [WatchTarget]? = nil,
        debounceInterval: TimeInterval = 0.5
    ) {
        self.explicitTargets = targets
        self.debounceInterval = max(0.01, debounceInterval)
        self.queue.setSpecific(key: queueKey, value: 1)
    }

    deinit {
        stop()
    }

    public var isRunning: Bool {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            return running
        }
        return queue.sync { running }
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

        let startBlock = {
            if let onEvent {
                self.onEventHandler = onEvent
            }
            guard !self.running else { return }
            self.running = true
            self.runGeneration &+= 1

            let rawTargets = self.explicitTargets ?? Self.defaultTargets()
            var seenTargets: Set<WatchTarget> = []
            let targets = rawTargets.filter { seenTargets.insert($0).inserted }
            self.configuredTargets = targets
            self.lastFingerprints.removeAll()
            for target in targets {
                self.lastFingerprints[target] = Self.computeFingerprint(for: target)
                if !self.installSourceIfPresent(for: target) {
                    self.installParentFallback(for: target)
                }
            }
        }

        if DispatchQueue.getSpecific(key: queueKey) != nil {
            startBlock()
        } else {
            queue.sync(execute: startBlock)
        }
    }

    /// Stops all filesystem watchers and releases all open file descriptors.
    public func stop() {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            stopLocked()
        } else {
            queue.sync {
                self.stopLocked()
            }
        }
    }

    private func stopLocked() {
        running = false
        runGeneration &+= 1

        for (_, item) in pendingDebounceItems {
            item.cancel()
        }
        pendingDebounceItems.removeAll()

        for (_, item) in pendingRearmItems {
            item.cancel()
        }
        pendingRearmItems.removeAll()

        for (_, active) in activeSources {
            active.source.cancel()
        }
        activeSources.removeAll()

        for (_, children) in activeChildSources {
            for (_, child) in children {
                child.source.cancel()
            }
        }
        activeChildSources.removeAll()

        for (_, fallback) in parentFallbackSources {
            fallback.source.cancel()
        }
        parentFallbackSources.removeAll()

        configuredTargets.removeAll()
        lastFingerprints.removeAll()

        let currentContinuations = continuations.values
        continuations.removeAll()
        for cont in currentContinuations {
            cont.finish()
        }
    }

    @discardableResult
    private func installSourceIfPresent(for target: WatchTarget) -> Bool {
        guard running else { return false }
        let fm = FileManager.default
        let resolvedURL = target.url.resolvingSymlinksInPath()
        guard fm.fileExists(atPath: resolvedURL.path) else { return false }

        // Cancel any previous source or fallback before installing so no DispatchSource/FD can leak.
        if let existing = activeSources.removeValue(forKey: target) {
            existing.source.cancel()
        }
        if let fallback = parentFallbackSources.removeValue(forKey: target) {
            fallback.source.cancel()
        }
        pendingRearmItems.removeValue(forKey: target)?.cancel()

        // Capture baseline fingerprint once so atomic re-arms keep the pre-change baseline for delta detection.
        if lastFingerprints[target] == nil {
            lastFingerprints[target] = Self.computeFingerprint(for: target)
        }

        let fd = Darwin.open(resolvedURL.path, O_EVTONLY)
        guard fd >= 0 else { return false }

        let mask: DispatchSource.FileSystemEvent = [.write, .rename, .delete, .extend]
        let gen = runGeneration

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: mask,
            queue: queue
        )

        source.setEventHandler { [weak self] in
            guard let self, self.running, self.runGeneration == gen else { return }
            let flags = source.data
            self.scheduleDebouncedEvent(for: target)

            // Atomic renames replace the inode of a watched file (e.g. ~/.claude.json); re-arm the FD on the new inode.
            if flags.contains(.delete) || flags.contains(.rename) {
                self.rearmSource(for: target, attempt: 0)
            } else if !target.isFile {
                self.reconcileChildSources(for: target)
            }
        }

        source.setCancelHandler {
            Darwin.close(fd)
        }

        activeSources[target] = ActiveSource(target: target, source: source, fd: fd)
        source.resume()

        if !target.isFile {
            reconcileChildSources(for: target)
        }
        return true
    }

    private func cancelChildSources(for target: WatchTarget) {
        if let children = activeChildSources.removeValue(forKey: target) {
            for (_, child) in children {
                child.source.cancel()
            }
        }
    }

    /// Watches child files inside directory targets directly so in-place writes (`O_TRUNC` / `write()`)
    /// trigger `EVFILT_VNODE` events even though parent directory entries do not change.
    private func reconcileChildSources(for target: WatchTarget) {
        guard running, !target.isFile else { return }
        let fm = FileManager.default
        let resolvedDir = target.url.resolvingSymlinksInPath()
        var desiredPaths: [String] = []

        if let watchedFiles = target.watchedFiles {
            for filename in watchedFiles {
                let path = resolvedDir.appendingPathComponent(filename).resolvingSymlinksInPath().path
                var st = Darwin.stat()
                if stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG {
                    desiredPaths.append(path)
                }
            }
        } else if let names = try? fm.contentsOfDirectory(atPath: resolvedDir.path) {
            for name in names.sorted() where !Self.isIgnoredEntryName(name) {
                if desiredPaths.count >= Self.maxChildSourcesPerTarget { break }
                let childURL = resolvedDir.appendingPathComponent(name)
                var st = Darwin.stat()
                guard stat(childURL.path, &st) == 0 else { continue }
                let fileType = st.st_mode & S_IFMT
                if fileType == S_IFREG {
                    desiredPaths.append(childURL.resolvingSymlinksInPath().path)
                } else if fileType == S_IFDIR {
                    for manifest in ["SKILL.md", "plugin.json", "mcp_config.json"] {
                        if desiredPaths.count >= Self.maxChildSourcesPerTarget { break }
                        let manifestURL = childURL.appendingPathComponent(manifest).resolvingSymlinksInPath()
                        var mst = Darwin.stat()
                        if stat(manifestURL.path, &mst) == 0, (mst.st_mode & S_IFMT) == S_IFREG {
                            desiredPaths.append(manifestURL.path)
                        }
                    }
                }
            }
        }

        let desiredSet = Set(desiredPaths)
        var current = activeChildSources[target] ?? [:]

        // Cancel removed or stale-inode child watchers.
        for (path, existing) in current {
            var pathStat = Darwin.stat()
            var fdStat = Darwin.stat()
            let keep = desiredSet.contains(path)
                && stat(path, &pathStat) == 0
                && fstat(existing.fd, &fdStat) == 0
                && pathStat.st_ino == fdStat.st_ino
                && pathStat.st_dev == fdStat.st_dev
            if !keep {
                existing.source.cancel()
                current.removeValue(forKey: path)
            }
        }

        let gen = runGeneration
        let mask: DispatchSource.FileSystemEvent = [.write, .rename, .delete, .extend]
        for path in desiredPaths where current[path] == nil {
            let fd = Darwin.open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: mask,
                queue: queue
            )
            source.setEventHandler { [weak self] in
                guard let self, self.running, self.runGeneration == gen else { return }
                let flags = source.data
                self.scheduleDebouncedEvent(for: target)
                if flags.contains(.delete) || flags.contains(.rename) {
                    if let removed = self.activeChildSources[target]?.removeValue(forKey: path) {
                        removed.source.cancel()
                    }
                    self.queue.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                        guard let self, self.running, self.runGeneration == gen else { return }
                        self.reconcileChildSources(for: target)
                    }
                }
            }
            source.setCancelHandler {
                Darwin.close(fd)
            }
            current[path] = ActiveSource(target: target, source: source, fd: fd)
            source.resume()
        }

        if current.isEmpty {
            activeChildSources.removeValue(forKey: target)
        } else {
            activeChildSources[target] = current
        }
    }

    /// Watches the nearest existing ancestor directory when `target` is temporarily missing
    /// (e.g. absent at `start()` or unlinked across a >50ms replacement window) and removes itself once `target` appears.
    private func installParentFallback(for target: WatchTarget) {
        guard running, activeSources[target] == nil else { return }
        let fm = FileManager.default
        var ancestor = target.url.deletingLastPathComponent().standardizedFileURL
        while !fm.fileExists(atPath: ancestor.path) {
            let parent = ancestor.deletingLastPathComponent().standardizedFileURL
            if parent.path == ancestor.path {
                return
            }
            ancestor = parent
        }

        let resolvedAncestor = ancestor.resolvingSymlinksInPath()
        if let existing = parentFallbackSources[target] {
            var ancStat = Darwin.stat()
            var fdStat = Darwin.stat()
            if stat(resolvedAncestor.path, &ancStat) == 0,
               fstat(existing.fd, &fdStat) == 0,
               ancStat.st_ino == fdStat.st_ino,
               ancStat.st_dev == fdStat.st_dev {
                return
            }
            existing.source.cancel()
            parentFallbackSources.removeValue(forKey: target)
        }

        let fd = Darwin.open(resolvedAncestor.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let gen = runGeneration
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            guard let self, self.running, self.runGeneration == gen else { return }
            if self.installSourceIfPresent(for: target) {
                self.scheduleDebouncedEvent(for: target)
            } else {
                // If an intermediate directory was created (e.g. ~/.config before ~/.config/opencode), step closer.
                self.installParentFallback(for: target)
            }
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        parentFallbackSources[target] = ActiveSource(target: target, source: source, fd: fd)
        source.resume()
    }

    private func rearmSource(for target: WatchTarget, attempt: Int = 0) {
        guard running else { return }
        if let existing = activeSources.removeValue(forKey: target) {
            existing.source.cancel()
        }
        cancelChildSources(for: target)
        pendingRearmItems.removeValue(forKey: target)?.cancel()

        // Immediately arm a parent-directory fallback so late recreation (>400ms) is never missed.
        installParentFallback(for: target)

        let delayIndex = min(attempt, Self.rearmRetryDelays.count - 1)
        let delay = Self.rearmRetryDelays[delayIndex]
        let gen = runGeneration
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.running, self.runGeneration == gen else { return }
            self.pendingRearmItems.removeValue(forKey: target)
            if self.installSourceIfPresent(for: target) {
                self.scheduleDebouncedEvent(for: target)
            } else if attempt + 1 < Self.rearmRetryDelays.count {
                self.rearmSource(for: target, attempt: attempt + 1)
            } else {
                // Keep parentFallbackSources[target] active until the file/dir reappears.
                self.installParentFallback(for: target)
            }
        }
        pendingRearmItems[target] = workItem
        queue.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func scheduleDebouncedEvent(for target: WatchTarget) {
        let kind = target.kind
        let gen = runGeneration
        pendingDebounceItems[kind]?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.running, self.runGeneration == gen else { return }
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
