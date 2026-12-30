import Foundation

public struct PlatformPeerCredentials: Sendable, Equatable {
    public let pid: Int32?
    public let uid: UInt32?
    public let userSID: String?

    public init(pid: Int32?, uid: UInt32? = nil, userSID: String? = nil) {
        self.pid = pid
        self.uid = uid
        self.userSID = userSID
    }
}

public protocol PlatformIPCStream: Sendable {
    var peerCredentials: PlatformPeerCredentials { get }
    func readChunk(maxBytes: Int) async throws -> Data
    func writeAll(_ data: Data) async throws
    func shutdownAndClose()
}

public protocol PlatformIPCServer: Sendable {
    var endpointDisplay: String { get }
    func start(onConnection: @escaping @Sendable (any PlatformIPCStream) async -> Void) throws
    func stop() async
}

public struct PlatformFileEvent: Sendable, Equatable {
    public struct Flags: OptionSet, Sendable, Equatable {
        public let rawValue: UInt32

        public init(rawValue: UInt32) {
            self.rawValue = rawValue
        }

        public static let itemCreated = Flags(rawValue: 1 << 0)
        public static let itemRemoved = Flags(rawValue: 1 << 1)
        public static let itemModified = Flags(rawValue: 1 << 2)
        public static let itemRenamed = Flags(rawValue: 1 << 3)
        public static let isDirectory = Flags(rawValue: 1 << 4)
        public static let mustScanSubDirs = Flags(rawValue: 1 << 5)
        public static let rootChanged = Flags(rawValue: 1 << 6)
        public static let historyDone = Flags(rawValue: 1 << 7)
    }

    public let path: String
    public let flags: Flags
    public let eventID: UInt64

    public init(path: String, flags: Flags, eventID: UInt64) {
        self.path = path
        self.flags = flags
        self.eventID = eventID
    }
}

public protocol PlatformFileWatcher: Sendable {
    func start(
        roots: [String],
        latencySeconds: Double,
        onBatch: @escaping @Sendable ([PlatformFileEvent]) -> Void
    ) throws
    func stop()
}

public struct PlatformProcessID: Hashable, Codable, Sendable {
    public let rawValue: Int64

    public init(rawValue: Int64) {
        self.rawValue = rawValue
    }
}

public enum PlatformProcessExitStatus: Sendable, Equatable {
    case exited(Int32)
    case signaled(Int32)
}

public protocol PlatformProcessHandle: Sendable {
    var pid: PlatformProcessID { get }
    func waitForExit() async -> PlatformProcessExitStatus
    func terminateProcessTree(gracePeriod: Duration) async
}
