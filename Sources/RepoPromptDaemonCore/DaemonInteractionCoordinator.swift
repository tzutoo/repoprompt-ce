import Foundation

public enum DaemonInteractionResolution: Sendable, Equatable {
    case responded(decision: DaemonJSONValue, responderConnectionID: UUID)
    case timedOut
    case cancelled(reason: String)
    case noAuthenticatedSubscribers

    public var isResponded: Bool {
        if case .responded = self { return true }
        return false
    }
}

/// Fail-closed interactive approval / prompt broker for duplex v2 daemon connections.
///
/// Supports Pi `extension_ui_request` (`.confirm`), Antigravity/ACP `.oneTime` approvals,
/// `ask_user`, `apply_edits_review`, worktree merge review, Codex hook review, and MCP
/// elicitation. Always fails closed on timeout, session stop, task cancellation, or when
/// no authenticated subscribed clients remain.
public actor DaemonInteractionCoordinator {
    private struct PendingInteraction {
        let interactionId: String
        let sessionId: String?
        var continuation: CheckedContinuation<DaemonInteractionResolution, Never>?
        var earlyResolution: DaemonInteractionResolution?
        var timeoutTask: Task<Void, Never>?
    }

    private var pending: [String: PendingInteraction] = [:]

    public init() {}

    public var pendingCount: Int {
        pending.count
    }

    public func requestInteraction(
        interactionId: String = UUID().uuidString,
        kind: String,
        sessionId: String? = nil,
        timeoutSeconds: Double = 60,
        payload: DaemonJSONValue,
        eventHub: DaemonEventHub
    ) async -> DaemonInteractionResolution {
        guard await eventHub.subscriberCount > 0 else {
            return .noAuthenticatedSubscribers
        }

        let seq = await eventHub.allocateSequence()
        let requestFrame = DaemonInteractionRequestFrame(
            interactionId: interactionId,
            seq: seq,
            kind: kind,
            sessionId: sessionId,
            timeoutSeconds: timeoutSeconds > 0 ? timeoutSeconds : nil,
            payload: payload
        )

        pending[interactionId] = PendingInteraction(
            interactionId: interactionId,
            sessionId: sessionId,
            continuation: nil,
            earlyResolution: nil,
            timeoutTask: nil
        )

        await eventHub.broadcastInteractionRequest(requestFrame)

        // Check if an early resolution occurred while broadcasting or if all subscribers dropped.
        if let existing = pending[interactionId], let early = existing.earlyResolution {
            pending.removeValue(forKey: interactionId)
            return early
        }
        if await eventHub.subscriberCount == 0 {
            _ = completePending(
                interactionId: interactionId,
                resolution: .cancelled(reason: "all_clients_disconnected"),
                status: "cancelled",
                decision: nil,
                eventHub: eventHub
            )
            return .cancelled(reason: "all_clients_disconnected")
        }

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                installContinuation(
                    interactionId: interactionId,
                    timeoutSeconds: timeoutSeconds,
                    continuation: continuation,
                    eventHub: eventHub
                )
            }
        } onCancel: {
            Task {
                await self.cancelInteraction(
                    interactionId: interactionId,
                    reason: "task_cancelled",
                    eventHub: eventHub
                )
            }
        }
    }

    public func resolve(
        interactionId: String,
        decision: DaemonJSONValue,
        responderConnectionID: UUID,
        eventHub: DaemonEventHub
    ) async -> DaemonInteractionResponseAck {
        let accepted = completePending(
            interactionId: interactionId,
            resolution: .responded(decision: decision, responderConnectionID: responderConnectionID),
            status: "resolved",
            decision: decision,
            eventHub: eventHub
        )
        if accepted {
            return DaemonInteractionResponseAck(interactionId: interactionId, accepted: true, reason: nil)
        }
        return DaemonInteractionResponseAck(
            interactionId: interactionId,
            accepted: false,
            reason: "interaction_not_pending"
        )
    }

    public func cancelInteraction(
        interactionId: String,
        reason: String,
        eventHub: DaemonEventHub
    ) async {
        _ = completePending(
            interactionId: interactionId,
            resolution: .cancelled(reason: reason),
            status: "cancelled",
            decision: nil,
            eventHub: eventHub
        )
    }

    public func cancelInteractions(
        forSessionID sessionId: String,
        reason: String = "session_stopped",
        eventHub: DaemonEventHub
    ) async {
        let matchingIDs = pending.values
            .filter { $0.sessionId == sessionId }
            .map(\.interactionId)
        for id in matchingIDs {
            _ = completePending(
                interactionId: id,
                resolution: .cancelled(reason: reason),
                status: "cancelled",
                decision: nil,
                eventHub: eventHub
            )
        }
    }

    public func handleSubscriberCountChanged(
        activeSubscribers: Int,
        eventHub: DaemonEventHub
    ) async {
        guard activeSubscribers == 0 else { return }
        await cancelAll(reason: "all_clients_disconnected", eventHub: eventHub)
    }

    public func cancelAll(
        reason: String = "daemon_shutdown",
        eventHub: DaemonEventHub
    ) async {
        let allIDs = Array(pending.keys)
        for id in allIDs {
            _ = completePending(
                interactionId: id,
                resolution: .cancelled(reason: reason),
                status: "cancelled",
                decision: nil,
                eventHub: eventHub
            )
        }
    }

    private func installContinuation(
        interactionId: String,
        timeoutSeconds: Double,
        continuation: CheckedContinuation<DaemonInteractionResolution, Never>,
        eventHub: DaemonEventHub
    ) {
        guard var entry = pending[interactionId] else {
            continuation.resume(returning: .cancelled(reason: "interaction_not_pending"))
            return
        }
        if let early = entry.earlyResolution {
            pending.removeValue(forKey: interactionId)
            continuation.resume(returning: early)
            return
        }
        entry.continuation = continuation
        if timeoutSeconds > 0 {
            entry.timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                guard !Task.isCancelled else { return }
                await self?.expireInteraction(interactionId: interactionId, eventHub: eventHub)
            }
        }
        pending[interactionId] = entry
    }

    private func expireInteraction(interactionId: String, eventHub: DaemonEventHub) {
        _ = completePending(
            interactionId: interactionId,
            resolution: .timedOut,
            status: "timed_out",
            decision: nil,
            eventHub: eventHub
        )
    }

    @discardableResult
    private func completePending(
        interactionId: String,
        resolution: DaemonInteractionResolution,
        status: String,
        decision: DaemonJSONValue?,
        eventHub: DaemonEventHub
    ) -> Bool {
        guard var entry = pending[interactionId] else { return false }
        if entry.earlyResolution != nil {
            return false
        }
        entry.timeoutTask?.cancel()
        entry.timeoutTask = nil

        let sessionId = entry.sessionId
        if let continuation = entry.continuation {
            pending.removeValue(forKey: interactionId)
            continuation.resume(returning: resolution)
        } else {
            entry.earlyResolution = resolution
            pending[interactionId] = entry
        }

        var payload: [String: DaemonJSONValue] = [
            "interactionId": .string(interactionId),
            "status": .string(status)
        ]
        if let decision {
            payload["decision"] = decision
        }
        if case let .cancelled(reason) = resolution {
            payload["reason"] = .string(reason)
        }
        let finalPayload = DaemonJSONValue.object(payload)
        Task {
            await eventHub.publish(
                topic: "interaction.resolved",
                sessionId: sessionId,
                payload: finalPayload
            )
        }
        return true
    }
}
