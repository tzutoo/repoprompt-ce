import Foundation
import RepoPromptPlatform

/// A cooperative transaction lock. The sidecar inode survives atomic JSON replacement
/// and is never removed: the kernel descriptor lock, not file existence, owns the lease.
package enum GlobalSettingsTransactionLock {
    enum LockError: Error {
        case busy
        case unavailable(Int32)
    }

    package static func lockURL(for settingsURL: URL) -> URL {
        settingsURL.appendingPathExtension("lock")
    }

    package static func withLock<T>(for settingsURL: URL, _ operation: () throws -> T) throws -> T {
        do {
            return try PlatformFileIO.withExclusiveLock(at: lockURL(for: settingsURL), nonBlocking: true, operation)
        } catch PlatformFileIOError.lockContended {
            throw LockError.busy
        } catch let PlatformFileIOError.osError(_, code) {
            throw LockError.unavailable(code)
        }
    }
}
