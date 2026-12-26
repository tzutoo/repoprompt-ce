#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif
import Foundation
import RepoPromptC
import RepoPromptPlatform

package enum GitProcessCaptureError: Error, Equatable {
    case stdoutByteLimitExceeded
    case stderrByteLimitExceeded
    case timedOut
}

package enum GitProcessRepositoryBinding {
    /// Deliberate app discovery only; MCP root grants use scoped layout resolution.
    case discovery
    case inferred
    case exactObjectRead(GitRepositoryLayout)
    case exactWorktree(GitRepositoryLayout)
}

/// Cancellation handle returned by `GitProcessPipeDrain.monitor`. Wraps
/// the platform dispatch source behind a cancel-only surface so Windows
/// can substitute a descriptor poll thread (there is no fd-based
/// DispatchSourceRead there, and `FileHandle.readabilityHandler` crashes
/// the Windows bundle for anonymous-pipe descriptors).
package final class GitProcessPipeMonitorHandle: @unchecked Sendable {
    private let cancelAction: @Sendable () -> Void

    init(_ cancelAction: @escaping @Sendable () -> Void) {
        self.cancelAction = cancelAction
    }

    package func cancel() {
        cancelAction()
    }
}

/// The source owns the original handle. The drain serializes reads and final
/// closure on a duplicate so it can finish even while the source is cancelling.
package final class GitProcessPipeDrain: @unchecked Sendable {
    private enum DescriptorReadResult {
        case data(Data)
        case unavailable
        case terminal
    }

    private static let readBufferSize = 64 * 1024

    private let lock = NSLock()
    private let continuation: AsyncStream<Data>.Continuation
    private let byteLimit: Int?
    private var ownedDescriptor: Int32?
    private var emittedByteCount = 0
    private var exceededByteLimit = false
    private var isFinished = false

    private init(
        continuation: AsyncStream<Data>.Continuation,
        byteLimit: Int?,
        ownedDescriptor: Int32? = nil
    ) {
        self.continuation = continuation
        self.byteLimit = byteLimit
        self.ownedDescriptor = ownedDescriptor
    }

    package var didExceedByteLimit: Bool {
        lock.lock()
        defer { lock.unlock() }
        return exceededByteLimit
    }

    #if DEBUG
        package var ownedDescriptorForTesting: Int32? {
            lock.lock()
            defer { lock.unlock() }
            return ownedDescriptor
        }
    #endif

    deinit {
        if let ownedDescriptor {
            _ = rpce_close_fd(ownedDescriptor)
        }
    }

    /// Cancel on EOF or after reaping. The cancel handler is the only place that
    /// closes the original descriptor, once dispatch has stopped monitoring it.
    static func monitor(
        _ handle: FileHandle,
        descriptor: Int32? = nil,
        read: @escaping @Sendable () -> Bool
    ) -> GitProcessPipeMonitorHandle {
        #if os(Windows)
            // DispatchSourceRead has no fd-based variant on Windows, and
            // FileHandle.readabilityHandler crashes the bundle when the
            // corelibs monitor watches anonymous-pipe CRT descriptors.
            // Poll the descriptor with the shim's PeekNamedPipe-based
            // rpce_poll_fd on a dedicated thread instead, preserving the
            // monitor contract: cancel stops the poller and waits for it
            // to join; the spawner retains handle ownership and closing.
            // (On POSIX the cancel handler closes the handle, which is
            // safe there because Darwin FileHandle tracks closed state.)
            final class PollBox: @unchecked Sendable {
                private let lock = NSLock()
                private var stopped = false
                private var joined = false
                weak var thread: Thread?

                func stop() {
                    lock.lock()
                    stopped = true
                    lock.unlock()
                }

                var isStopped: Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    return stopped
                }

                var isJoined: Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    return joined
                }

                func markJoined() {
                    lock.lock()
                    joined = true
                    lock.unlock()
                }
            }

            // FileHandle.fileDescriptor is unavailable on Windows, so the
            // descriptor must come from the spawner (SpawnedProcess fds).
            // BISECT (temporary): inert monitor — no poll thread. The
            // previous descriptor poll-thread variant still crashed the
            // Windows test bundle seconds into the first git-spawning
            // test, with zero assertion output. Draining then happens
            // only via finishReading() after reap; outputs larger than
            // the pipe buffer will stall until the timeout path, which
            // surfaces as a hang (CI timeout) rather than a crash and
            // distinguishes monitor-thread faults from spawn faults.
            _ = descriptor
            return GitProcessPipeMonitorHandle {}
            let box = PollBox()
            let thread = Thread {
                while !box.isStopped {
                    var revents: Int32 = 0
                    let ready = rpce_poll_fd(descriptor, RPCE_POLLIN, 25, &revents)
                    if box.isStopped { break }
                    if ready > 0 || revents != 0 {
                        if read() { break }
                    } else if ready < 0, read() {
                        break
                    }
                }
                box.stop()
                // Deliberately do not close the handle here: corelibs
                // FileHandle.close() does not reliably invalidate the fd,
                // so the owner's dealloc would close it a second time,
                // racing fd reuse across spawns. The spawner owns closing.
                box.markJoined()
            }
            box.thread = thread
            thread.name = "GitProcessPipeDrainPoll"
            thread.start()
            return GitProcessPipeMonitorHandle {
                box.stop()
                if Thread.current !== box.thread {
                    // The poller wakes at least every 25ms; wait for it to
                    // stop dispatching drain reads before proceeding.
                    while !box.isJoined {
                        Thread.sleep(forTimeInterval: 0.001)
                    }
                }
            }
        #else
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor ?? handle.fileDescriptor, queue: .global(qos: .userInitiated))
            #if canImport(Darwin)
                source.setEventHandler { [weak source] in
                    if read() { source?.cancel() }
                }
                source.setCancelHandler { try? handle.close() }
            #else
                // DispatchSourceRead is a value type off Darwin, so the handler
                // cannot capture it weakly. A box holds the source and the
                // cancel handler clears it to break the retain cycle.
                final class ReadSourceBox: @unchecked Sendable {
                    var source: DispatchSourceRead?
                }
                let box = ReadSourceBox()
                box.source = source
                source.setEventHandler { [box] in
                    if read() {
                        let current = box.source
                        box.source = nil
                        current?.cancel()
                    }
                }
                source.setCancelHandler { [box] in
                    box.source = nil
                    try? handle.close()
                }
            #endif
            source.resume()
            return GitProcessPipeMonitorHandle { source.cancel() }
        #endif
    }

    package static func makeStream() -> (stream: AsyncStream<Data>, drain: GitProcessPipeDrain) {
        makeStream(byteLimit: nil, ownedDescriptor: nil)
    }

    /// Duplicates `descriptor` (non-owning; typically
    /// `SpawnedProcess.stdoutDescriptor`) and switches the duplicate to
    /// nonblocking reads owned by the drain.
    package static func makeStream(
        readingFromDescriptor descriptor: Int32,
        byteLimit: Int? = nil
    ) throws -> (stream: AsyncStream<Data>, drain: GitProcessPipeDrain) {
        let duplicateDescriptor = rpce_dup_cloexec(descriptor)
        guard duplicateDescriptor >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }

        guard PlatformPOSIX.setNonBlocking(duplicateDescriptor, true) == 0 else {
            let failureErrno = errno
            _ = rpce_close_fd(duplicateDescriptor)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(failureErrno))
        }

        return makeStream(byteLimit: byteLimit, ownedDescriptor: duplicateDescriptor)
    }

    private static func makeStream(
        byteLimit: Int?,
        ownedDescriptor: Int32?
    ) -> (stream: AsyncStream<Data>, drain: GitProcessPipeDrain) {
        var drain: GitProcessPipeDrain?
        let stream = AsyncStream<Data>(bufferingPolicy: .unbounded) { continuation in
            drain = GitProcessPipeDrain(
                continuation: continuation,
                byteLimit: byteLimit,
                ownedDescriptor: ownedDescriptor
            )
        }
        return (stream, drain!)
    }

    /// Returns true when the source should stop monitoring readability.
    @discardableResult
    package func consumeAvailableData() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return consumeOnceLocked() == .finished
    }

    /// Drains every currently available chunk, stopping at EAGAIN or EOF.
    /// Linux read sources are edge-triggered, so one event must consume all
    /// pending data or the EOF transition is never delivered again.
    /// Returns true only when terminal.
    @discardableResult
    package func drainAvailableData() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var result = consumeOnceLocked()
        while result == .progress {
            result = consumeOnceLocked()
        }
        return result == .finished
    }

    private enum ConsumeOnceResult {
        case progress, unavailable, finished
    }

    private func consumeOnceLocked() -> ConsumeOnceResult {
        guard !isFinished, let ownedDescriptor else { return .finished }

        switch Self.readChunk(from: ownedDescriptor) {
        case let .data(data):
            yieldLocked(data)
            return .progress
        case .unavailable:
            return .unavailable
        case .terminal:
            finishLocked()
            return .finished
        }
    }

    package func finishReading() {
        lock.lock()
        defer { lock.unlock() }
        guard !isFinished, let ownedDescriptor else { return }

        while true {
            switch Self.readChunk(from: ownedDescriptor) {
            case let .data(data):
                yieldLocked(data)
            case .unavailable, .terminal:
                finishLocked()
                return
            }
        }
    }

    package func consume(read: () -> Data) {
        lock.lock()
        defer { lock.unlock() }
        guard !isFinished else { return }

        let data = read()
        if !data.isEmpty {
            yieldLocked(data)
        }
    }

    package func finish(
        readRemaining: () -> Data,
        onWillLock: (() -> Void)? = nil
    ) {
        onWillLock?()
        lock.lock()
        defer { lock.unlock() }
        guard !isFinished else { return }

        let data = readRemaining()
        if !data.isEmpty {
            yieldLocked(data)
        }
        finishLocked()
    }

    package func cancel() {
        lock.lock()
        defer { lock.unlock() }
        guard !isFinished else { return }

        finishLocked()
    }

    private func finishLocked() {
        isFinished = true
        if let ownedDescriptor {
            self.ownedDescriptor = nil
            _ = close(ownedDescriptor)
        }
        continuation.finish()
    }

    private func yieldLocked(_ data: Data) {
        guard !data.isEmpty else { return }
        guard let byteLimit else {
            continuation.yield(data)
            return
        }

        let remaining = max(0, byteLimit - emittedByteCount)
        if remaining > 0 {
            let retained = data.prefix(remaining)
            continuation.yield(Data(retained))
            emittedByteCount += retained.count
        }
        if data.count > remaining {
            exceededByteLimit = true
        }
    }

    private static func readChunk(from descriptor: Int32) -> DescriptorReadResult {
        var buffer = [UInt8](repeating: 0, count: readBufferSize)
        while true {
            let count = buffer.withUnsafeMutableBytes { bytes in
                PlatformPOSIX.readNonBlocking(descriptor, bytes.baseAddress, bytes.count)
            }
            if count > 0 {
                return .data(Data(buffer.prefix(Int(count))))
            }
            if count == 0 {
                return .terminal
            }
            if errno == EINTR {
                continue
            }
            if errno == EAGAIN || errno == EWOULDBLOCK {
                return .unavailable
            }
            return .terminal
        }
    }
}
