#if canImport(os)
    import os
#else
    import Synchronization
#endif

/// Cross-platform mutex-protected state box.
/// Uses `OSAllocatedUnfairLock` on Apple platforms (macOS 14+) and Swift 6 `Synchronization.Mutex`
/// on Linux and Windows without runtime `@available` existential boxing.
public final class PlatformLockedState<State: Sendable>: Sendable {
    #if canImport(os)
        private let storage: OSAllocatedUnfairLock<State>
    #else
        private let storage: Mutex<State>
    #endif

    public init(initialState: State) {
        #if canImport(os)
            storage = OSAllocatedUnfairLock(initialState: initialState)
        #else
            storage = Mutex(initialState)
        #endif
    }

    @discardableResult
    public func withLock<R: Sendable>(_ body: @Sendable (inout State) throws -> R) rethrows -> R {
        #if canImport(os)
            try storage.withLock(body)
        #else
            try storage.withLock(body)
        #endif
    }

    public func withLockIfAvailable<R: Sendable>(_ body: @Sendable (inout State) throws -> R) rethrows -> R? {
        #if canImport(os)
            try storage.withLockIfAvailable(body)
        #else
            try storage.withLockIfAvailable(body)
        #endif
    }
}
