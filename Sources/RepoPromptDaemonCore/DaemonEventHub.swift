import Foundation

/// Bounded per-subscriber outbound frame queue with coalesced `snapshot_required` overflow handling.
///
/// Ensures slow or stalled consumers never stall `DaemonEventHub.publish` or exhaust daemon memory.
private final class DaemonSubscriberQueue: @unchecked Sendable {
    private let lock = NSLock()
    private let capacity: Int
    private var frames: [DaemonWireFrame] = []
    private var closed = false
    private var coalescedSnapshotIndex: Int?
    private var droppedSinceCoalesce = 0
    private var waiter: CheckedContinuation<DaemonWireFrame?, Never>?

    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    @discardableResult
    func enqueue(_ frame: DaemonWireFrame, currentSeq: UInt64) -> Bool {
        var resumeWaiter: CheckedContinuation<DaemonWireFrame?, Never>?
        var frameToDeliver: DaemonWireFrame?

        lock.lock()
        if closed {
            lock.unlock()
            return false
        }

        if let pendingWaiter = waiter, frames.isEmpty {
            waiter = nil
            resumeWaiter = pendingWaiter
            frameToDeliver = frame
            lock.unlock()
            resumeWaiter?.resume(returning: frameToDeliver)
            return true
        }

        if let snapshotIdx = coalescedSnapshotIndex, case .event = frame {
            droppedSinceCoalesce += 1
            frames[snapshotIdx] = .event(
                makeCoalescedSnapshotFrame(currentSeq: currentSeq, droppedCount: droppedSinceCoalesce)
            )
            lock.unlock()
            return true
        }

        if frames.count < capacity {
            frames.append(frame)
            lock.unlock()
            return true
        }

        // Queue is full: drop queued event deltas and coalesce into a single snapshot_required event.
        if case .interactionRequest = frame {
            // Preserve interactive requests if possible by dropping queued event deltas first.
            frames.removeAll { existing in
                if case .event = existing { return true }
                return false
            }
            coalescedSnapshotIndex = nil
            droppedSinceCoalesce += 1
            if frames.count < capacity {
                frames.append(frame)
            }
            let snapshotFrame = makeCoalescedSnapshotFrame(currentSeq: currentSeq, droppedCount: droppedSinceCoalesce)
            if frames.count < capacity {
                coalescedSnapshotIndex = frames.count
                frames.append(.event(snapshotFrame))
            }
            lock.unlock()
            return true
        }

        // Drop all queued event deltas and maintain a single coalesced snapshot_required event.
        let beforeCount = frames.count
        var preservedInteractions: [DaemonWireFrame] = []
        preservedInteractions.reserveCapacity(4)
        for existing in frames {
            if case .interactionRequest = existing {
                preservedInteractions.append(existing)
            }
        }
        let droppedEvents = beforeCount - preservedInteractions.count + 1
        droppedSinceCoalesce += max(1, droppedEvents)
        frames = preservedInteractions
        let snapshotFrame = makeCoalescedSnapshotFrame(currentSeq: currentSeq, droppedCount: droppedSinceCoalesce)
        if frames.count >= capacity {
            frames.removeFirst(frames.count - (capacity - 1))
        }
        coalescedSnapshotIndex = frames.count
        frames.append(.event(snapshotFrame))
        lock.unlock()
        return true
    }

    func dequeue() async -> DaemonWireFrame? {
        await withCheckedContinuation { continuation in
            var immediate: DaemonWireFrame?
            var isDone = false

            lock.lock()
            if !frames.isEmpty {
                immediate = frames.removeFirst()
                if let idx = coalescedSnapshotIndex {
                    if idx == 0 {
                        coalescedSnapshotIndex = nil
                        droppedSinceCoalesce = 0
                    } else {
                        coalescedSnapshotIndex = idx - 1
                    }
                }
            } else if closed {
                isDone = true
            } else {
                waiter = continuation
            }
            lock.unlock()

            if let immediate {
                continuation.resume(returning: immediate)
            } else if isDone {
                continuation.resume(returning: nil)
            }
        }
    }

    func close() {
        var pendingWaiter: CheckedContinuation<DaemonWireFrame?, Never>?
        lock.lock()
        guard !closed else {
            lock.unlock()
            return
        }
        closed = true
        frames.removeAll()
        coalescedSnapshotIndex = nil
        pendingWaiter = waiter
        waiter = nil
        lock.unlock()
        pendingWaiter?.resume(returning: nil)
    }

    private func makeCoalescedSnapshotFrame(currentSeq: UInt64, droppedCount: Int) -> DaemonEventFrame {
        DaemonEventFrame(
            seq: currentSeq,
            topic: "snapshot_required",
            sessionId: nil,
            workspaceId: nil,
            timestampISO8601: DaemonTimestamp.nowISO8601(),
            payload: .object([
                "reason": .string("slow_consumer"),
                "currentSeq": .int(Int(currentSeq)),
                "droppedCount": .int(droppedCount)
            ])
        )
    }
}

/// Authoritative duplex event hub for `RepoPromptDaemonHost`.
///
/// Owns strictly monotonic event sequence numbers, a fixed-size replay ring buffer (default 512),
/// per-subscriber bounded outbound queues (default 256) with coalesced `snapshot_required` on
/// backpressure, and automatic cleanup on subscriber disconnect or write failure.
public actor DaemonEventHub {
    private struct SubscriberEntry {
        let id: UUID
        let topics: Set<String>?
        let queue: DaemonSubscriberQueue
        let sendFrame: @Sendable (DaemonWireFrame) async throws -> Void
        let onDisconnect: (@Sendable (UUID) async -> Void)?
        var drainTask: Task<Void, Never>?
    }

    public nonisolated let daemonInstanceId: String
    public nonisolated let ringCapacity: Int
    public nonisolated let subscriberQueueCapacity: Int

    private var sequence: UInt64 = 0
    private var ringBuffer: [DaemonEventFrame] = []
    private var subscribers: [UUID: SubscriberEntry] = [:]

    public init(
        ringCapacity: Int = DaemonProtocolConstants.defaultEventRingCapacity,
        subscriberQueueCapacity: Int = DaemonProtocolConstants.defaultSubscriberQueueCapacity,
        daemonInstanceId: String = UUID().uuidString
    ) {
        self.ringCapacity = max(1, ringCapacity)
        self.subscriberQueueCapacity = max(1, subscriberQueueCapacity)
        self.daemonInstanceId = daemonInstanceId
    }

    public var currentSeq: UInt64 {
        sequence
    }

    public var oldestBufferedSeq: UInt64? {
        ringBuffer.first?.seq
    }

    public var subscriberCount: Int {
        subscribers.count
    }

    public func allocateSequence() -> UInt64 {
        sequence += 1
        return sequence
    }

    @discardableResult
    public func publish(
        topic: String,
        sessionId: String? = nil,
        workspaceId: String? = nil,
        payload: DaemonJSONValue
    ) -> DaemonEventFrame {
        sequence += 1
        let frame = DaemonEventFrame(
            seq: sequence,
            topic: topic,
            sessionId: sessionId,
            workspaceId: workspaceId,
            timestampISO8601: DaemonTimestamp.nowISO8601(),
            payload: payload
        )

        ringBuffer.append(frame)
        if ringBuffer.count > ringCapacity {
            ringBuffer.removeFirst(ringBuffer.count - ringCapacity)
        }

        let wireFrame = DaemonWireFrame.event(frame)
        var staleIDs: [UUID] = []
        for (id, entry) in subscribers {
            guard Self.shouldDeliver(topic: topic, filter: entry.topics) else { continue }
            if !entry.queue.enqueue(wireFrame, currentSeq: sequence) {
                staleIDs.append(id)
            }
        }
        for id in staleIDs {
            removeSubscriberLocked(id)
        }
        return frame
    }

    public func broadcastInteractionRequest(_ request: DaemonInteractionRequestFrame) {
        let wireFrame = DaemonWireFrame.interactionRequest(request)
        var staleIDs: [UUID] = []
        for (id, entry) in subscribers {
            if !entry.queue.enqueue(wireFrame, currentSeq: max(sequence, request.seq)) {
                staleIDs.append(id)
            }
        }
        for id in staleIDs {
            removeSubscriberLocked(id)
        }
    }

    public func subscribe(
        subscriberID: UUID,
        lastSeenSeq: UInt64? = nil,
        expectedDaemonInstanceId: String? = nil,
        topics: [String]? = nil,
        startImmediately: Bool = true,
        sendFrame: @escaping @Sendable (DaemonWireFrame) async throws -> Void,
        onDisconnect: (@Sendable (UUID) async -> Void)? = nil
    ) -> DaemonEventsSubscribeResponse {
        // Replace any existing subscription for this connection ID cleanly.
        if subscribers[subscriberID] != nil {
            removeSubscriberLocked(subscriberID)
        }

        let topicFilter: Set<String>? = if let topics, !topics.isEmpty {
            Set(topics)
        } else {
            nil
        }

        let queue = DaemonSubscriberQueue(capacity: subscriberQueueCapacity)
        var replayedCount = 0
        var snapshotRequired = false
        var snapshotReason: String?

        if let expectedDaemonInstanceId, !expectedDaemonInstanceId.isEmpty, expectedDaemonInstanceId != daemonInstanceId {
            snapshotRequired = true
            snapshotReason = "daemon_restarted"
            let snapshotEvent = makeResyncSnapshotEvent(reason: "daemon_restarted", lastSeenSeq: lastSeenSeq)
            _ = queue.enqueue(.event(snapshotEvent), currentSeq: sequence)
        } else if let lastSeenSeq {
            if lastSeenSeq > sequence {
                snapshotRequired = true
                snapshotReason = "daemon_restarted"
                let snapshotEvent = makeResyncSnapshotEvent(reason: "daemon_restarted", lastSeenSeq: lastSeenSeq)
                _ = queue.enqueue(.event(snapshotEvent), currentSeq: sequence)
            } else if lastSeenSeq == sequence {
                // Already up to date; attach directly for live events.
            } else if let oldest = ringBuffer.first?.seq, lastSeenSeq + 1 >= oldest {
                for frame in ringBuffer where frame.seq > lastSeenSeq {
                    if Self.shouldDeliver(topic: frame.topic, filter: topicFilter) {
                        _ = queue.enqueue(.event(frame), currentSeq: sequence)
                        replayedCount += 1
                    }
                }
            } else {
                snapshotRequired = true
                snapshotReason = "buffer_evicted"
                let snapshotEvent = makeResyncSnapshotEvent(reason: "buffer_evicted", lastSeenSeq: lastSeenSeq)
                _ = queue.enqueue(.event(snapshotEvent), currentSeq: sequence)
            }
        }

        let entry = SubscriberEntry(
            id: subscriberID,
            topics: topicFilter,
            queue: queue,
            sendFrame: sendFrame,
            onDisconnect: onDisconnect,
            drainTask: nil
        )
        subscribers[subscriberID] = entry

        if startImmediately {
            beginDrain(subscriberID: subscriberID)
        }

        return DaemonEventsSubscribeResponse(
            subscribed: true,
            currentSeq: sequence,
            oldestBufferedSeq: ringBuffer.first?.seq,
            replayedCount: replayedCount,
            snapshotRequired: snapshotRequired,
            snapshotReason: snapshotReason,
            daemonInstanceId: daemonInstanceId
        )
    }

    public func beginDrain(subscriberID: UUID) {
        guard var entry = subscribers[subscriberID], entry.drainTask == nil else { return }
        let queue = entry.queue
        let sendFrame = entry.sendFrame
        let onDisconnect = entry.onDisconnect
        entry.drainTask = Task { [weak self] in
            while let frame = await queue.dequeue() {
                if Task.isCancelled { break }
                do {
                    try await sendFrame(frame)
                } catch {
                    queue.close()
                    await self?.handleWriteFailure(subscriberID: subscriberID)
                    if let onDisconnect {
                        await onDisconnect(subscriberID)
                    }
                    return
                }
            }
        }
        subscribers[subscriberID] = entry
    }

    public func unsubscribe(subscriberID: UUID) {
        removeSubscriberLocked(subscriberID)
    }

    public func unsubscribeAll() {
        let allIDs = Array(subscribers.keys)
        for id in allIDs {
            removeSubscriberLocked(id)
        }
    }

    private func handleWriteFailure(subscriberID: UUID) {
        removeSubscriberLocked(subscriberID)
    }

    private func removeSubscriberLocked(_ subscriberID: UUID) {
        guard let removed = subscribers.removeValue(forKey: subscriberID) else { return }
        removed.queue.close()
        removed.drainTask?.cancel()
    }

    private func makeResyncSnapshotEvent(reason: String, lastSeenSeq: UInt64?) -> DaemonEventFrame {
        var payload: [String: DaemonJSONValue] = [
            "reason": .string(reason),
            "currentSeq": .int(Int(sequence)),
            "daemonInstanceId": .string(daemonInstanceId)
        ]
        if let lastSeenSeq {
            payload["lastSeenSeq"] = .int(Int(lastSeenSeq))
        }
        if let oldest = ringBuffer.first?.seq {
            payload["oldestBufferedSeq"] = .int(Int(oldest))
        }
        return DaemonEventFrame(
            seq: sequence,
            topic: "snapshot_required",
            sessionId: nil,
            workspaceId: nil,
            timestampISO8601: DaemonTimestamp.nowISO8601(),
            payload: .object(payload)
        )
    }

    private static func shouldDeliver(topic: String, filter: Set<String>?) -> Bool {
        guard let filter else { return true }
        if topic == "snapshot_required" || topic == "interaction.resolved" {
            return true
        }
        return filter.contains(topic)
    }
}
