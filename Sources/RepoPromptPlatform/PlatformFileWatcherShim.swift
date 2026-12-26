import Foundation
import RepoPromptC

#if !canImport(CoreServices)
    public typealias FSEventStreamEventFlags = UInt32
    public typealias FSEventStreamEventId = UInt64

    public let kFSEventStreamEventIdSinceNow: UInt64 = 0xFFFF_FFFF_FFFF_FFFF
    public let kFSEventStreamEventFlagNone: UInt32 = 0x0000_0000
    public let kFSEventStreamEventFlagMustScanSubDirs: UInt32 = 0x0000_0001
    public let kFSEventStreamEventFlagUserDropped: UInt32 = 0x0000_0002
    public let kFSEventStreamEventFlagKernelDropped: UInt32 = 0x0000_0004
    public let kFSEventStreamEventFlagEventIdsWrapped: UInt32 = 0x0000_0008
    public let kFSEventStreamEventFlagHistoryDone: UInt32 = 0x0000_0010
    public let kFSEventStreamEventFlagRootChanged: UInt32 = 0x0000_0020
    public let kFSEventStreamEventFlagMount: UInt32 = 0x0000_0040
    public let kFSEventStreamEventFlagUnmount: UInt32 = 0x0000_0080
    public let kFSEventStreamEventFlagItemCreated: UInt32 = 0x0000_0100
    public let kFSEventStreamEventFlagItemRemoved: UInt32 = 0x0000_0200
    public let kFSEventStreamEventFlagItemInodeMetaMod: UInt32 = 0x0000_0400
    public let kFSEventStreamEventFlagItemRenamed: UInt32 = 0x0000_0800
    public let kFSEventStreamEventFlagItemModified: UInt32 = 0x0000_1000
    public let kFSEventStreamEventFlagItemFinderInfoMod: UInt32 = 0x0000_2000
    public let kFSEventStreamEventFlagItemChangeOwner: UInt32 = 0x0000_4000
    public let kFSEventStreamEventFlagItemXattrMod: UInt32 = 0x0000_8000
    public let kFSEventStreamEventFlagItemIsFile: UInt32 = 0x0001_0000
    public let kFSEventStreamEventFlagItemIsDir: UInt32 = 0x0002_0000
    public let kFSEventStreamEventFlagItemIsSymlink: UInt32 = 0x0004_0000
    public let kFSEventStreamEventFlagOwnEvent: UInt32 = 0x0008_0000
    public let kFSEventStreamEventFlagItemIsHardlink: UInt32 = 0x0010_0000
    public let kFSEventStreamEventFlagItemIsLastHardlink: UInt32 = 0x0020_0000
    public let kFSEventStreamEventFlagItemCloned: UInt32 = 0x0040_0000

    public func FSEventsGetCurrentEventId() -> FSEventStreamEventId {
        UInt64(Date().timeIntervalSince1970 * 1_000_000)
    }
#endif

public struct PlatformWatchEvent: Sendable, Equatable {
    public let path: String
    public let flags: UInt32
    public let eventID: UInt64

    public init(path: String, flags: UInt32, eventID: UInt64) {
        self.path = path
        self.flags = flags
        self.eventID = eventID
    }
}

/// Cross-platform recursive directory watcher wrapping `repo_platform_watcher.h`
/// (`inotify` on Linux, `ReadDirectoryChangesW` on Windows).
public final class PlatformDirectoryWatcher: @unchecked Sendable {
    private final class CallbackBox {
        let handler: @Sendable ([PlatformWatchEvent]) -> Void

        init(handler: @escaping @Sendable ([PlatformWatchEvent]) -> Void) {
            self.handler = handler
        }
    }

    private var handle: OpaquePointer?
    private var callbackBox: Unmanaged<CallbackBox>?
    private let lock = NSLock()

    public init?(
        rootPath: String,
        initialEventID: UInt64 = 0,
        onEvents: @escaping @Sendable ([PlatformWatchEvent]) -> Void
    ) {
        let box = Unmanaged.passRetained(CallbackBox(handler: onEvents))
        let ptr = rootPath.withCString { cPath in
            rpce_watcher_start(
                cPath,
                initialEventID,
                { context, rawEvents, count in
                    guard let context, let rawEvents, count > 0 else { return }
                    let box = Unmanaged<CallbackBox>.fromOpaque(context).takeUnretainedValue()
                    var events: [PlatformWatchEvent] = []
                    events.reserveCapacity(count)
                    for index in 0 ..< count {
                        let ev = rawEvents[index]
                        guard let cPath = ev.path else { continue }
                        events.append(
                            PlatformWatchEvent(
                                path: String(cString: cPath),
                                flags: ev.flags,
                                eventID: ev.event_id
                            )
                        )
                    }
                    if !events.isEmpty {
                        box.handler(events)
                    }
                },
                box.toOpaque()
            )
        }
        guard let ptr else {
            box.release()
            return nil
        }
        handle = ptr
        callbackBox = box
    }

    public func latestEventID() -> UInt64 {
        lock.lock()
        let current = handle
        lock.unlock()
        guard let current else { return 0 }
        return rpce_watcher_latest_event_id(current)
    }

    public func stop() {
        lock.lock()
        let current = handle
        let box = callbackBox
        handle = nil
        callbackBox = nil
        lock.unlock()
        if let current {
            rpce_watcher_stop(current)
        }
        box?.release()
    }

    deinit {
        stop()
    }
}
