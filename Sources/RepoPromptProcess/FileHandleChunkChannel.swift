import Foundation
import RepoPromptPlatform

// SEARCH-HELPER: FileHandleChunkChannel, AsyncStream, chunk ordering, readabilityHandler, backpressure
/// Provides an ordered, single-consumer async stream of `Data` chunks from a `FileHandle`.
///
/// Two producer shapes share one ordered continuation:
/// - Manual: the owner feeds chunks via `yield(_:)` (e.g. from `readabilityHandler`
///   callbacks, which fire on arbitrary dispatch queues) and ends the stream with
///   `finish()`. Wrapping each callback in a standalone `Task` can reorder chunks
///   because actor task scheduling is not guaranteed FIFO; this channel instead
///   feeds chunks into an `AsyncStream.Continuation` protected by a platform lock,
///   preserving the order in which the OS delivers data.
/// - Adopting: the channel takes ownership of a pipe handle and reads it serially
///   (DispatchIO on POSIX platforms, a blocking reader queue on Windows). Only the
///   cleanup path closes the adopted handle, after the last read callback, even if
///   a descendant keeps writing. `close()` retires the channel early without EOF.
///
/// A single consumer task iterates `stream` to process chunks in the exact order they arrived.
package final class FileHandleChunkChannel: @unchecked Sendable {
    package let stream: AsyncStream<Data>
    private let continuationLock: PlatformLockedState<AsyncStream<Data>.Continuation>
    private let closeLock = PlatformLockedState<Bool>(initialState: false)
    private let channel: DispatchIO?
    private let adoptedHandle: FileHandle?

    package init(bufferingPolicy: AsyncStream<Data>.Continuation.BufferingPolicy = .unbounded) {
        var captured: AsyncStream<Data>.Continuation?
        stream = AsyncStream<Data>(bufferingPolicy: bufferingPolicy) { continuation in
            captured = continuation
        }
        guard let captured else {
            fatalError("FileHandleChunkChannel: failed to capture AsyncStream continuation")
        }
        continuationLock = PlatformLockedState(initialState: captured)
        channel = nil
        adoptedHandle = nil
    }

    package init(adopting handle: FileHandle, label: String) {
        let (stream, continuation) = AsyncStream<Data>.makeStream()
        self.stream = stream
        continuationLock = PlatformLockedState(initialState: continuation)
        #if os(Windows)
            channel = nil
            adoptedHandle = handle
            let queue = DispatchQueue(label: label, qos: .userInitiated)
            queue.async { [weak self] in
                while !(self?.isClosed ?? true) {
                    let chunk: Data
                    do {
                        chunk = (try handle.read(upToCount: 64 * 1024)) ?? Data()
                    } catch {
                        break
                    }
                    if chunk.isEmpty {
                        break
                    }
                    if let self {
                        yield(chunk)
                    } else {
                        continuation.yield(chunk)
                    }
                }
                if !(self?.isClosed ?? true) {
                    try? handle.close()
                }
                continuation.finish()
            }
        #else
            adoptedHandle = nil
            let queue = DispatchQueue(label: label, qos: .userInitiated)
            let dispatchChannel = DispatchIO(type: .stream, fileDescriptor: handle.fileDescriptor, queue: queue) { _ in
                try? handle.close()
                continuation.finish()
            }
            // Deliver short protocol messages immediately while the process stays alive.
            dispatchChannel.setLimit(lowWater: 1)
            dispatchChannel.setLimit(highWater: 64 * 1024)
            channel = dispatchChannel
            dispatchChannel.read(offset: 0, length: Int.max, queue: queue) { [weak self] done, bytes, _ in
                if let bytes, !bytes.isEmpty {
                    continuation.yield(Data(bytes))
                }
                if done {
                    self?.channel?.close()
                }
            }
        #endif
    }

    private var isClosed: Bool {
        closeLock.withLock { $0 }
    }

    /// Enqueue a data chunk. Safe to call from any thread (including `readabilityHandler` dispatch queues).
    package func yield(_ data: Data) {
        continuationLock.withLock { continuation in
            _ = continuation.yield(data)
        }
    }

    /// Signal that no more chunks will be produced (e.g. EOF or shutdown).
    package func finish() {
        continuationLock.withLock { continuation in
            continuation.finish()
        }
    }

    /// Retire the channel. Idempotent. For an adopted handle, stops reading and
    /// closes the handle without waiting for EOF; the stream finishes once the
    /// final read callback (or the reader loop) ends.
    package func close() {
        let alreadyClosed = closeLock.withLock { state -> Bool in
            let wasClosed = state
            state = true
            return wasClosed
        }
        guard !alreadyClosed else { return }
        #if !os(Windows)
            if let channel {
                channel.close(flags: .stop)
                return
            }
        #endif
        if let adoptedHandle {
            try? adoptedHandle.close()
        }
        finish()
    }

    deinit {
        close()
    }
}
