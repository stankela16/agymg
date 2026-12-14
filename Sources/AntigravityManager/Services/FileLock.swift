import Foundation
import Darwin

@_silgen_name("flock")
private func posixFlock(_ fd: Int32, _ operation: Int32) -> Int32

public enum FileLockError: LocalizedError, Sendable {
    case openFailed(path: String, errno: Int32)
    case lockFailed(path: String, errno: Int32)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let path, let code):
            return "Failed to open lock file at \(path): \(String(cString: strerror(code))) (errno \(code))"
        case .lockFailed(let path, let code):
            return "Failed to acquire flock on \(path): \(String(cString: strerror(code))) (errno \(code))"
        }
    }
}

/// Cross-process POSIX `flock` advisory lock helper using isolated lock files under `<vault>/locks/`.
/// Keeping locks out of watched config/Vault roots prevents lock creation from triggering filesystem watchers.
/// Safe against same-thread re-entrancy via a thread-local set of active lock paths.
public enum FileLock {
    private static let threadDictionaryKey = "com.nikolastanojevic.agymg.activeFileLocks"

    /// Computes a deterministic lock file path inside `<vault>/locks/` for the canonical target file.
    /// Resolves parent symlinks even when the target leaf does not exist yet so concurrent writers agree on one lock file.
    public static func lockFileURL(for targetURL: URL) -> URL {
        let canonicalPath = SyncEngine.resolveEvenIfMissing(targetURL)
        let canonical = URL(fileURLWithPath: canonicalPath)
        let rawName = canonical.lastPathComponent.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let safeName = rawName.isEmpty ? "file" : rawName
        let pathHash = PathConstants.stableShortHash(canonical.path, length: 12)
        return PathConstants.vaultLocksDirectory.appendingPathComponent("\(safeName)-\(pathHash).lock")
    }

    /// Acquires an advisory `flock` on the sidecar `.lock` file for `targetURL`, runs `body`, and releases the lock.
    public static func withFileLock<T>(
        at targetURL: URL,
        shared: Bool = false,
        body: () throws -> T
    ) throws -> T {
        let lockURL = lockFileURL(for: targetURL)
        let lockKey = lockURL.standardizedFileURL.path

        // Guard against same-thread self-deadlock on re-entrant exclusive locks.
        let threadDict = Thread.current.threadDictionary
        var activeLocks = (threadDict[threadDictionaryKey] as? Set<String>) ?? []
        if activeLocks.contains(lockKey) {
            return try body()
        }

        let parentDir = lockURL.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parentDir.path) {
            try FileManager.default.createDirectory(
                at: parentDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }

        let fd = Darwin.open(lockURL.path, O_CREAT | O_RDWR, mode_t(0o600))
        guard fd >= 0 else {
            throw FileLockError.openFailed(path: lockURL.path, errno: errno)
        }
        var st = stat()
        if Darwin.fstat(fd, &st) == 0, (st.st_mode & 0o777) != 0o600 {
            _ = Darwin.fchmod(fd, mode_t(0o600))
        }

        let operation = shared ? LOCK_SH : LOCK_EX
        while posixFlock(fd, operation) != 0 {
            let code = errno
            if code == EINTR {
                continue
            }
            Darwin.close(fd)
            throw FileLockError.lockFailed(path: lockURL.path, errno: code)
        }

        activeLocks.insert(lockKey)
        threadDict[threadDictionaryKey] = activeLocks

        defer {
            var current = (threadDict[threadDictionaryKey] as? Set<String>) ?? []
            current.remove(lockKey)
            threadDict[threadDictionaryKey] = current
            _ = posixFlock(fd, LOCK_UN)
            _ = Darwin.close(fd)
        }

        return try body()
    }
}

/// Top-level convenience wrapper for `FileLock.withFileLock(at:shared:body:)`.
public func withFileLock<T>(
    at targetURL: URL,
    shared: Bool = false,
    body: () throws -> T
) throws -> T {
    try FileLock.withFileLock(at: targetURL, shared: shared, body: body)
}
