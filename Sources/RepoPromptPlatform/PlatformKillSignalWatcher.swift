import Dispatch
import Foundation
import RepoPromptC

public enum PlatformKillSignalTarget: Sendable, Equatable {
    case file(URL)
    case namedEvent(String)

    public var nativeIdentifier: String {
        switch self {
        case let .file(url):
            PlatformPath.fileSystemPath(from: url)
        case let .namedEvent(name):
            name
        }
    }

    public static func makeDefault(directory: URL, token: String) -> PlatformKillSignalTarget {
        #if os(Windows)
            return .namedEvent("Local\\RepoPromptCE-Kill-\(token)")
        #else
            return .file(directory.appendingPathComponent("kill-\(token).signal", isDirectory: false))
        #endif
    }
}

public enum PlatformKillSignalSender {
    public static func trigger(_ target: PlatformKillSignalTarget) throws {
        if case let .file(url) = target {
            let parent = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: parent,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        let identifier = target.nativeIdentifier
        let rc = identifier.withCString { cIdent in
            rpce_kill_signal_trigger_path(cIdent)
        }
        guard rc == 0 else {
            throw PlatformIPCError.writeFailed(code: rc)
        }
    }
}

public final class PlatformKillSignalWatcher: @unchecked Sendable {
    public let target: PlatformKillSignalTarget

    private let lock = NSLock()
    private var isRunning = false
    private var stopWaitHandle = rpce_ipc_handle_t(raw: -1)
    private var stopTriggerHandle = rpce_ipc_handle_t(raw: -1)
    private let finishedSemaphore = DispatchSemaphore(value: 1)

    public init(target: PlatformKillSignalTarget) {
        self.target = target
    }

    deinit {
        stop()
    }

    public func start(
        pollMilliseconds: UInt32 = 25,
        onKilled: @escaping @Sendable () -> Void
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !isRunning else { return }

        var waitHandle = rpce_ipc_handle_t(raw: -1)
        var triggerHandle = rpce_ipc_handle_t(raw: -1)
        let rc = rpce_ipc_stop_signal_create(&waitHandle, &triggerHandle)
        guard rc == 0 else {
            throw PlatformIPCError.listenFailed(endpoint: target.nativeIdentifier, code: rc)
        }

        stopWaitHandle = waitHandle
        stopTriggerHandle = triggerHandle
        isRunning = true
        finishedSemaphore.wait()

        let identifier = target.nativeIdentifier
        let waitHandleSnapshot = waitHandle
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer { self?.finishedSemaphore.signal() }
            let waitRC = identifier.withCString { cIdent in
                rpce_kill_signal_wait(cIdent, waitHandleSnapshot, pollMilliseconds)
            }
            if waitRC == 0 {
                onKilled()
            }
        }
    }

    public func stop() {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return
        }
        isRunning = false
        let trigger = stopTriggerHandle
        let wait = stopWaitHandle
        lock.unlock()

        rpce_ipc_stop_signal_trigger(trigger)
        finishedSemaphore.wait()
        finishedSemaphore.signal()

        lock.lock()
        stopWaitHandle = rpce_ipc_handle_t(raw: -1)
        stopTriggerHandle = rpce_ipc_handle_t(raw: -1)
        lock.unlock()

        rpce_ipc_stop_signal_close(wait, trigger)
    }
}
