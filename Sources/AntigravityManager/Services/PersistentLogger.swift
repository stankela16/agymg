import Foundation
import OSLog
import Darwin

public enum PersistentLogLevel: String, Sendable {
    case debug = "DEBUG"
    case info = "INFO"
    case warning = "WARN"
    case error = "ERROR"
}

/// Unified `os.Logger` + size-capped rotating file logger (`<vaultDirectory>/logs/agymg.log`).
/// File writes are disabled by default under `XCTest` unless an explicit custom log URL is provided.
public final class PersistentLogger: @unchecked Sendable {
    public static let subsystem = "com.nikolastanojevic.agymg"
    public static let defaultMaxFileBytes: UInt64 = 512 * 1024 // 512 KB

    public static let shared = PersistentLogger()

    private let lock = NSLock()
    private let explicitLogFileURL: URL?
    private let maxFileBytes: UInt64
    private let osLogger: Logger

    public init(
        logFileURL: URL? = nil,
        maxFileBytes: UInt64 = PersistentLogger.defaultMaxFileBytes,
        category: String = "engine"
    ) {
        self.explicitLogFileURL = logFileURL
        self.maxFileBytes = max(1024, maxFileBytes)
        self.osLogger = Logger(subsystem: Self.subsystem, category: category)
    }

    public func debug(_ message: String, category: String = "engine") {
        log(level: .debug, category: category, message: message)
    }

    public func info(_ message: String, category: String = "engine") {
        log(level: .info, category: category, message: message)
    }

    public func warning(_ message: String, category: String = "engine") {
        log(level: .warning, category: category, message: message)
    }

    public func error(_ message: String, category: String = "engine") {
        log(level: .error, category: category, message: message)
    }

    public func log(level: PersistentLogLevel, category: String = "engine", message: String) {
        if !PathConstants.isRunningUnderTests {
            switch level {
            case .debug:
                osLogger.debug("[\(category, privacy: .public)] \(message, privacy: .public)")
            case .info:
                osLogger.info("[\(category, privacy: .public)] \(message, privacy: .public)")
            case .warning:
                osLogger.warning("[\(category, privacy: .public)] \(message, privacy: .public)")
            case .error:
                osLogger.error("[\(category, privacy: .public)] \(message, privacy: .public)")
            }
        }

        guard let targetURL = resolvedLogFileURL() else { return }
        writeLine(level: level, category: category, message: message, to: targetURL)
    }

    private func resolvedLogFileURL() -> URL? {
        if let explicit = explicitLogFileURL {
            return explicit
        }
        // Disabled in unit tests unless explicitly configured with a custom URL.
        if PathConstants.isRunningUnderTests {
            return nil
        }
        return PathConstants.vaultLogFile
    }

    private func writeLine(level: PersistentLogLevel, category: String, message: String, to fileURL: URL) {
        lock.lock()
        defer { lock.unlock() }

        let fm = FileManager.default
        let dirURL = fileURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: dirURL.path) {
            try? fm.createDirectory(at: dirURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            _ = Darwin.chmod(dirURL.path, 0o700)
        }

        rotateIfNeeded(at: fileURL, fileManager: fm)

        let timestamp = ISO8601DateFormatter().string(from: Date())
        let singleLine = message.replacingOccurrences(of: "\n", with: " \\n ")
        let entry = "\(timestamp) [\(level.rawValue)] [\(category)] \(singleLine)\n"
        guard let data = entry.data(using: .utf8) else { return }

        if !fm.fileExists(atPath: fileURL.path) {
            _ = fm.createFile(atPath: fileURL.path, contents: data, attributes: [.posixPermissions: 0o600])
            _ = Darwin.chmod(fileURL.path, 0o600)
            return
        }

        guard let handle = try? FileHandle(forWritingTo: fileURL) else { return }
        defer { try? handle.close() }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            // Avoid recursive logging failures.
        }
    }

    private func rotateIfNeeded(at fileURL: URL, fileManager fm: FileManager) {
        guard let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
              let size = (attrs[.size] as? NSNumber)?.uint64Value,
              size >= maxFileBytes else {
            return
        }

        let rotatedURL = fileURL.deletingLastPathComponent()
            .appendingPathComponent("\(fileURL.lastPathComponent).1")
        if fm.fileExists(atPath: rotatedURL.path) {
            try? fm.removeItem(at: rotatedURL)
        }
        try? fm.moveItem(at: fileURL, to: rotatedURL)
        _ = Darwin.chmod(rotatedURL.path, 0o600)
    }
}
