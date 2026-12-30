import Foundation

/// Cross-platform multi-subscriber event broadcaster replacing `Combine.PassthroughSubject`
/// in headless/non-UI targets.
public final class PlatformEventBroadcaster<Element: Sendable>: Sendable {
    private struct State {
        var nextID: UInt64 = 1
        var continuations: [UInt64: AsyncStream<Element>.Continuation] = [:]
        var isFinished = false
    }

    private let state = PlatformLockedState(initialState: State())

    public init() {}

    public func stream(
        bufferingPolicy: AsyncStream<Element>.Continuation.BufferingPolicy = .unbounded
    ) -> AsyncStream<Element> {
        AsyncStream(bufferingPolicy: bufferingPolicy) { continuation in
            let id: UInt64? = state.withLock { current in
                if current.isFinished {
                    return nil
                }
                let assigned = current.nextID
                current.nextID &+= 1
                current.continuations[assigned] = continuation
                return assigned
            }
            guard let id else {
                continuation.finish()
                return
            }
            continuation.onTermination = { [weak self] _ in
                self?.state.withLock { current in
                    current.continuations.removeValue(forKey: id)
                }
            }
        }
    }

    public func send(_ element: Element) {
        let targets = state.withLock { Array($0.continuations.values) }
        for continuation in targets {
            continuation.yield(element)
        }
    }

    public func finish() {
        let targets: [AsyncStream<Element>.Continuation] = state.withLock { current in
            current.isFinished = true
            let values = Array(current.continuations.values)
            current.continuations.removeAll()
            return values
        }
        for continuation in targets {
            continuation.finish()
        }
    }

    deinit {
        finish()
    }
}
