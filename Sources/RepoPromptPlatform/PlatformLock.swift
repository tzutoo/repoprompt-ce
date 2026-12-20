#if canImport(os)
    import os
#else
    import Foundation
    import Synchronization
#endif

/// Cross-platform mutex-protected state box.
/// Uses `OSAllocatedUnfairLock` on Apple platforms (macOS 14+). Off-Apple it
/// uses a plain `NSLock`: `Synchronization.Mutex.withLock` demands a
/// `sending`-parameter closure on Linux/Windows toolchains, which cannot
/// accept this type's `@Sendable` body signature without data-race warnings.
/// `@unchecked` because the non-Apple storage is a lock-guarded mutable
/// property, which the compiler cannot verify as Sendable-safe.
public final class PlatformLockedState<State: Sendable>: @unchecked Sendable {
    #if canImport(os)
        private let storage: OSAllocatedUnfairLock<State>
    #else
        private let lock = NSLock()
        private var state: State
    #endif

    public init(initialState: State) {
        #if canImport(os)
            storage = OSAllocatedUnfairLock(initialState: initialState)
        #else
            state = initialState
        #endif
    }

    @discardableResult
    public func withLock<R: Sendable>(_ body: @Sendable (inout State) throws -> R) rethrows -> R {
        #if canImport(os)
            try storage.withLock(body)
        #else
            lock.lock()
            defer { lock.unlock() }
            return try body(&state)
        #endif
    }

    public func withLockIfAvailable<R: Sendable>(_ body: @Sendable (inout State) throws -> R) rethrows -> R? {
        #if canImport(os)
            try storage.withLockIfAvailable(body)
        #else
            guard lock.try() else { return nil }
            defer { lock.unlock() }
            return try body(&state)
        #endif
    }
}

#if !canImport(os)
    import Foundation

    /// Stand-in for `os.OSAllocatedUnfairLock` on platforms without the `os`
    /// module, so call sites written against the Apple generics compile
    /// unchanged once they import `RepoPromptPlatform`. The lock is held for
    /// the whole closure (same contract as the Apple type); the class is
    /// `@unchecked Sendable` because the compiler cannot verify the guarded
    /// mutable state.
    public final class OSAllocatedUnfairLock<State>: @unchecked Sendable {
        private let lock = NSLock()
        private var state: State

        public init(initialState: State) {
            state = initialState
        }

        public init(uncheckedState initialState: State) {
            state = initialState
        }

        @discardableResult
        public func withLock<R>(_ body: (inout State) throws -> R) rethrows -> R {
            lock.lock()
            defer { lock.unlock() }
            return try body(&state)
        }

        public func withLockIfAvailable<R>(_ body: (inout State) throws -> R) rethrows -> R? {
            guard lock.try() else { return nil }
            defer { lock.unlock() }
            return try body(&state)
        }

        @discardableResult
        public func withLockUnchecked<R>(_ body: (inout State) throws -> R) rethrows -> R {
            try withLock(body)
        }
    }
#endif

/// Cross-platform mutex box for non-`Sendable` state that never escapes the lock region.
/// Mirrors `OSAllocatedUnfairLock(uncheckedState:)` + `withLockUnchecked`.
public final class PlatformUncheckedLockedState<State>: @unchecked Sendable {
    #if canImport(os)
        private let storage: OSAllocatedUnfairLock<State>
    #else
        private let lock = NSLock()
        private var state: State
    #endif

    public init(uncheckedState initialState: State) {
        #if canImport(os)
            storage = OSAllocatedUnfairLock(uncheckedState: initialState)
        #else
            state = initialState
        #endif
    }

    @discardableResult
    public func withLockUnchecked<R>(_ body: (inout State) throws -> R) rethrows -> R {
        #if canImport(os)
            return try storage.withLockUnchecked(body)
        #else
            lock.lock()
            defer { lock.unlock() }
            return try body(&state)
        #endif
    }
}
