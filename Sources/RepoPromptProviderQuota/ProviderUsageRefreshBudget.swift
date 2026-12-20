import Foundation
import RepoPromptPlatform

/// Durable, non-secret admission metadata. Conservative rolling-day caps survive relaunches.
/// A corrupt/unwritable record denies background work; manual refresh remains independent.
package actor ProviderUsageRefreshBudget {
    private let url: URL
    private let now: @Sendable () -> Date
    private var records: [String: [Date]]?
    private var unavailable = false

    package init(url: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.url = url
        self.now = now
    }

    private static func fileSystemPath(for url: URL) -> String {
        url.withUnsafeFileSystemRepresentation { pointer in
            guard let pointer else { return url.path }
            return String(cString: pointer)
        }
    }

    package func reserve(profile: String, minimumGap: TimeInterval, dailyLimit: Int) -> Bool {
        guard !profile.isEmpty, minimumGap > 0, dailyLimit > 0, !unavailable else { return false }
        let urlPath = Self.fileSystemPath(for: url)
        do {
            if records == nil {
                if FileManager.default.fileExists(atPath: urlPath) {
                    let size = try FileManager.default.attributesOfItem(atPath: urlPath)[.size] as? NSNumber
                    guard let size, size.intValue <= 65536 else { unavailable = true
                        return false
                    }
                    let loaded = try JSONDecoder().decode([String: [Date]].self, from: Data(contentsOf: url))
                    guard loaded.count <= 32, loaded.values.allSatisfy({ $0.count <= 12 }) else { unavailable = true
                        return false
                    }
                    records = loaded
                } else { records = [:] }
            }
            let time = now()
            var next = records ?? [:]
            for key in Array(next.keys) {
                let retained = (next[key] ?? []).filter { time.timeIntervalSince($0) < 86400 }
                next[key] = retained.isEmpty ? nil : retained
            }
            let history = next[profile] ?? []
            guard history.count < dailyLimit, history.allSatisfy({ time.timeIntervalSince($0) >= minimumGap }) else { return false }
            guard next[profile] != nil || next.count < 32 else { return false }
            next[profile] = history + [time]
            #if os(Windows)
                let dirAttributes: [FileAttributeKey: Any]? = nil
                let fileAttributes: [FileAttributeKey: Any]? = nil
            #else
                let dirAttributes: [FileAttributeKey: Any]? = [.posixPermissions: 0o700]
                let fileAttributes: [FileAttributeKey: Any]? = [.posixPermissions: 0o600]
            #endif
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: dirAttributes)
            let data = try JSONEncoder().encode(next)
            // The temporary inode already has private permissions; atomic rename cannot expose metadata.
            let temporary = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            let temporaryPath = Self.fileSystemPath(for: temporary)
            guard FileManager.default.createFile(atPath: temporaryPath, contents: data, attributes: fileAttributes) else { return false }
            defer { try? FileManager.default.removeItem(at: temporary) }
            if FileManager.default.fileExists(atPath: urlPath) {
                // Atomically replaces the destination with the 0o600 temporary
                // inode (corelibs replaceItemAt is unreliable off-Darwin).
                try PlatformFileIO.atomicRename(from: temporary, to: url)
            } else { try FileManager.default.moveItem(at: temporary, to: url) }
            records = next
            return true
        } catch {
            unavailable = true
            return false
        }
    }
}
