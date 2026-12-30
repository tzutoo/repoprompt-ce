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

    public static func parentProcessID() -> Int32 {
        Int32(truncatingIfNeeded: rpce_parent_process_id())
    }

    public static func executablePath(forPID pid: Int32) -> String? {
        guard pid > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: 4096)
        guard rpce_process_executable_path(Int64(pid), &buffer, buffer.count) == 0 else {
            return nil
        }
        let nullIndex = buffer.firstIndex(of: 0) ?? buffer.count
        let path = String(decoding: buffer[..<nullIndex].map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return path.isEmpty ? nil : path
    }

    public struct PeerCredentials: Equatable, Sendable {
        public let pid: Int32?
        public let uid: UInt32?
    }

    public static func socketPeerCredentials(fd: Int32) -> PeerCredentials? {
        var creds = rpce_peer_credentials_t()
        guard rpce_socket_peer_credentials(fd, &creds) == 0 else {
            return nil
        }
        return PeerCredentials(
            pid: creds.has_pid && creds.pid > 0 ? Int32(clamping: creds.pid) : nil,
            uid: creds.has_uid ? creds.uid : nil
        )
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
