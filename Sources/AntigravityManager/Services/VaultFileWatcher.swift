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
/// Produces zero idle polling wakeups and automatically re-arms watches on atomic file replacement (rename/delete).
public final class VaultFileWatcher: @unchecked Sendable {
    public struct WatchTarget: Sendable, Hashable {
        public let kind: WatchedLocationKind
        public let url: URL
        public let isFile: Bool

        public init(kind: WatchedLocationKind, url: URL, isFile: Bool = false) {
            self.kind = kind
            self.url = url
            self.isFile = isFile
        }
    }

    private struct ActiveSource {
        let target: WatchTarget
        let source: DispatchSourceFileSystemObject
        let fd: Int32
    }

    private let queue = DispatchQueue(label: "com.nikolastanojevic.agymg.vault-file-watcher", qos: .utility)
    private let explicitTargets: [WatchTarget]?
    private let debounceInterval: TimeInterval

    private var activeSources: [WatchTarget: ActiveSource] = [:]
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
            WatchTarget(kind: .antigravityConfig, url: PathConstants.globalConfigDirectory, isFile: false),
            WatchTarget(kind: .claudeConfig, url: PathConstants.claudeConfigFile, isFile: true),
            WatchTarget(kind: .claudeSkills, url: PathConstants.claudeGlobalSkillsDirectory, isFile: false),
            WatchTarget(kind: .agentsSkills, url: PathConstants.agentsGlobalSkillsDirectory, isFile: false),
            WatchTarget(kind: .openCodeConfig, url: PathConstants.openCodeConfigDirectory, isFile: false),
            WatchTarget(kind: .vault, url: PathConstants.vaultDirectory, isFile: false),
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

        let fd = Darwin.open(resolvedURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let mask: DispatchSource.FileSystemEvent = target.isFile
            ? [.write, .rename, .delete, .attrib, .extend]
            : [.write, .rename, .delete, .extend]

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
        pendingDebounceItems[target.kind]?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.running else { return }
            self.pendingDebounceItems.removeValue(forKey: target.kind)
            let event = WatchedEvent(kind: target.kind, url: target.url, timestamp: Date())
            self.onEventHandler?(event)
            for continuation in self.continuations.values {
                continuation.yield(event)
            }
        }
        pendingDebounceItems[target.kind] = workItem
        queue.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
    }
}
