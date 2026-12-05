import Foundation
import Logging
import RepoPromptC

public struct PlatformHostMemorySnapshot: Sendable, Equatable {
    public let totalBytes: UInt64
    public let availableBytes: UInt64

    public init(totalBytes: UInt64, availableBytes: UInt64) {
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
    }
}

public enum PlatformHostMetrics {
    public static func memorySnapshot() -> PlatformHostMemorySnapshot? {
        var total: UInt64 = 0
        var available: UInt64 = 0
        guard rpce_host_memory_bytes(&total, &available) == 0 else {
            return nil
        }
        return PlatformHostMemorySnapshot(totalBytes: total, availableBytes: available)
    }

    public static func openHandleCount() -> UInt32? {
        var count: UInt32 = 0
        guard rpce_host_open_handle_count(&count) == 0 else {
            return nil
        }
        return count
    }

    public static func configureStdioBinaryMode() -> Int32 {
        rpce_set_stdio_binary_mode()
    }
}

/// Cross-platform debug flag lookup reading environment variables on all OSes,
/// plus `UserDefaults.standard` on macOS only for existing debug toggles.
public enum PlatformDebugFlags {
    public static func bool(
        environmentKey: String,
        macOSDefaultsKey: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        if let raw = environment[environmentKey]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !raw.isEmpty
        {
            return raw == "1" || raw == "true" || raw == "yes" || raw == "on"
        }
        #if os(macOS)
            if let macOSDefaultsKey {
                return UserDefaults.standard.bool(forKey: macOSDefaultsKey)
            }
        #endif
        return false
    }
}

public enum PlatformLogging {
    public static func logger(category: String) -> Logger {
        Logger(label: "com.repoprompt.ce.\(category)")
    }
}
