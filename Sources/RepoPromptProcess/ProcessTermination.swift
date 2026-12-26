#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(ucrt)
    import ucrt
#endif
import Dispatch
import Foundation
import RepoPromptPlatform
#if canImport(os)
    import os
#endif
import RepoPromptC

#if os(Windows)
    /// MSVC's CRT has no SIGKILL. The value only flows through the
    /// termination escalation state machine, where Windows maps every
    /// signal to TerminateProcess.
    let SIGKILL: Int32 = 9
#endif

/// Detailed child termination outcome preserving the exited-vs-signaled
/// distinction that the normalized `Int32` APIs collapse into `128 + signal`.
package enum ProcessExitStatus: Equatable {
    case exited(code: Int32)
    case uncaughtSignal(signal: Int32)

    /// Matches the historical normalization used by `waitForTermination` and
    /// `terminateAndReap`: exit code as-is, uncaught signals as `128 + signal`.
    package var normalizedExitCode: Int32 {
        switch self {
        case let .exited(code):
            code
        case let .uncaughtSignal(signal):
            128 &+ signal
        }
    }

    /// `Process.terminationStatus` parity: the exit code for normal exits and
    /// the raw signal number for uncaught signals.
    package var terminationStatus: Int32 {
        switch self {
        case let .exited(code):
            code
        case let .uncaughtSignal(signal):
            signal
        }
    }

    /// `Process.terminationReason` parity.
    package var terminationReason: Process.TerminationReason {
        switch self {
        case .exited:
            .exit
        case .uncaughtSignal:
            .uncaughtSignal
        }
    }
}

package enum ProcessTerminationError: Error, Equatable, LocalizedError {
    case childOwnershipLost(pid: pid_t)
    case waitFailed(String)

    package var errorDescription: String? {
        switch self {
        case let .childOwnershipLost(pid):
            "waitpid reported ECHILD for sole-reaper child \(pid)"
        case let .waitFailed(message):
            "waitpid failed: \(message)"
        }
    }
}

/// Process-wide ownership registry for direct-child exit observation. A process
/// source scales with the number of live children without occupying one worker
/// thread per child, while the serial queue preserves exactly one destructive
/// `waitpid` owner for each PID.
private final class ChildStatusReaperRegistry: @unchecked Sendable {
    static let shared = ChildStatusReaperRegistry()

    private enum ReapMode {
        case nonblockingProbe
        case exitNotification
    }

    private final class Entry {
        let token: UUID
        #if canImport(Darwin)
            let source: any DispatchSourceProcess
        #endif
        let fallbackProbeTimer: any DispatchSourceTimer
        let beforeReap: @Sendable () -> Void
        let completion: @Sendable (Result<ProcessExitStatus, ProcessTerminationError>) -> Void

        #if canImport(Darwin)
            init(
                token: UUID,
                source: any DispatchSourceProcess,
                fallbackProbeTimer: any DispatchSourceTimer,
                beforeReap: @escaping @Sendable () -> Void,
                completion: @escaping @Sendable (Result<ProcessExitStatus, ProcessTerminationError>) -> Void
            ) {
                self.token = token
                self.source = source
                self.fallbackProbeTimer = fallbackProbeTimer
                self.beforeReap = beforeReap
                self.completion = completion
            }
        #else
            init(
                token: UUID,
                fallbackProbeTimer: any DispatchSourceTimer,
                beforeReap: @escaping @Sendable () -> Void,
                completion: @escaping @Sendable (Result<ProcessExitStatus, ProcessTerminationError>) -> Void
            ) {
                self.token = token
                self.fallbackProbeTimer = fallbackProbeTimer
                self.beforeReap = beforeReap
                self.completion = completion
            }
        #endif
    }

    // kevent exit delivery is not contractual under load: a process source
    // can rarely miss NOTE_EXIT even though it registered while the child was
    // alive, which would strand the observer and the child's zombie forever.
    // Each registration therefore keeps a low-frequency non-destructive probe
    // that self-heals a missed notification through the same token-guarded
    // sole-reap path.
    #if canImport(Darwin)
        private static let fallbackProbeInterval: TimeInterval = 0.5
    #else
        private static let fallbackProbeInterval: TimeInterval = 0.025
    #endif

    private let queue = DispatchQueue(
        label: "com.repoprompt.process-termination.child-status-registry",
        qos: .userInitiated
    )
    private var entries: [pid_t: Entry] = [:]

    func observe(
        pid: pid_t,
        beforeReap: @escaping @Sendable () -> Void,
        completion: @escaping @Sendable (Result<ProcessExitStatus, ProcessTerminationError>) -> Void
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            guard entries[pid] == nil else {
                completion(.failure(.childOwnershipLost(pid: pid)))
                return
            }

            let token = UUID()
            let fallbackProbeTimer = DispatchSource.makeTimerSource(queue: queue)
            #if canImport(Darwin)
                let source = DispatchSource.makeProcessSource(
                    identifier: pid,
                    eventMask: .exit,
                    queue: queue
                )
                let entry = Entry(
                    token: token,
                    source: source,
                    fallbackProbeTimer: fallbackProbeTimer,
                    beforeReap: beforeReap,
                    completion: completion
                )
                entries[pid] = entry

                source.setRegistrationHandler { [weak self] in
                    self?.probeWithoutBlocking(pid: pid, token: token)
                }
                source.setEventHandler { [weak self] in
                    self?.reapAfterExitNotification(pid: pid, token: token)
                }
                source.activate()
            #else
                let entry = Entry(
                    token: token,
                    fallbackProbeTimer: fallbackProbeTimer,
                    beforeReap: beforeReap,
                    completion: completion
                )
                entries[pid] = entry
            #endif

            fallbackProbeTimer.schedule(
                deadline: .now() + Self.fallbackProbeInterval,
                repeating: Self.fallbackProbeInterval,
                leeway: .milliseconds(10)
            )
            fallbackProbeTimer.setEventHandler { [weak self] in
                self?.probeWithoutBlocking(pid: pid, token: token)
            }
            fallbackProbeTimer.activate()

            // Activation and registration are distinct libdispatch steps. This
            // probe plus the registration-handler probe cover exits on either
            // side of that boundary without consuming a live child's status.
            probeWithoutBlocking(pid: pid, token: token)
        }
    }

    private func probeWithoutBlocking(pid: pid_t, token: UUID) {
        reap(pid: pid, token: token, mode: .nonblockingProbe)
    }

    private func reapAfterExitNotification(pid: pid_t, token: UUID) {
        reap(pid: pid, token: token, mode: .exitNotification)
    }

    private func reap(pid: pid_t, token: UUID, mode: ReapMode) {
        guard let entry = entries[pid], entry.token == token else { return }

        var probeErrno: Int32 = 0
        let probeResult = rpce_waitid_probe_exited(Int64(pid), &probeErrno)
        if probeResult == 0 {
            return
        }
        if probeResult < 0 {
            if probeErrno == ECHILD {
                complete(pid: pid, token: token, result: .failure(.childOwnershipLost(pid: pid)))
                return
            }
            complete(
                pid: pid,
                token: token,
                result: .failure(.waitFailed(String(cString: strerror(probeErrno))))
            )
            return
        }

        entry.beforeReap()
        let outcome = switch mode {
        case .nonblockingProbe:
            ProcessTermination.platformWaitNoHang(pid: pid)
        case .exitNotification:
            ProcessTermination.platformWaitBlocking(pid: pid)
        }
        switch outcome {
        case let .exited(status):
            complete(
                pid: pid,
                token: token,
                result: .success(ProcessTermination.decodeWaitStatus(status))
            )
        case .stillRunning:
            switch mode {
            case .nonblockingProbe:
                return
            case .exitNotification:
                complete(
                    pid: pid,
                    token: token,
                    result: .failure(.waitFailed("waitpid returned no status after process exit notification"))
                )
            }
        case let .failed(err):
            if err == ECHILD {
                complete(pid: pid, token: token, result: .failure(.childOwnershipLost(pid: pid)))
            } else {
                let message = String(cString: strerror(err))
                complete(pid: pid, token: token, result: .failure(.waitFailed(message)))
            }
        }
    }

    private func complete(
        pid: pid_t,
        token: UUID,
        result: Result<ProcessExitStatus, ProcessTerminationError>
    ) {
        guard let entry = entries[pid], entry.token == token else { return }

        // Lifecycle owners close their PID-signaling window synchronously at
        // the destructive reap boundary, before this PID can be registered again.
        entry.completion(result)
        guard entries[pid]?.token == token else { return }
        entries.removeValue(forKey: pid)
        #if canImport(Darwin)
            entry.source.cancel()
        #endif
        entry.fallbackProbeTimer.cancel()
    }
}

package enum ProcessTermination {
    package struct TimeoutCleanupPolicy: Equatable {
        package let sigtermGrace: TimeInterval
        package let sigkillGrace: TimeInterval

        package init(sigtermGrace: TimeInterval, sigkillGrace: TimeInterval) {
            self.sigtermGrace = max(sigtermGrace, 0)
            self.sigkillGrace = max(sigkillGrace, 0)
        }

        package var maximumDuration: TimeInterval {
            sigtermGrace + sigkillGrace
        }
    }

    private struct TerminationTiming {
        let cooperativeWaitTimeout: TimeInterval
        package let sigtermGrace: TimeInterval
        package let sigkillGrace: TimeInterval
    }

    private static let pollInterval: TimeInterval = 0.05
    private static let longPollInterval: TimeInterval = 0.2
    private static let longPollThreshold: TimeInterval = 2.0
    private static let defaultSigtermGracePeriod: TimeInterval = 2.0
    private static let defaultSigkillGracePeriod: TimeInterval = 1.0
    private static let defaultCooperativeWaitTimeout: TimeInterval = 3.0
    private static let appTerminationSigtermGracePeriod: TimeInterval = 0.2
    private static let appTerminationSigkillGracePeriod: TimeInterval = 0.2
    private static let appTerminationCooperativeWaitTimeout: TimeInterval = 0.75
    private static let appTerminationFastPathEnabled = OSAllocatedUnfairLock(initialState: false)
    package static func beginAppTerminationFastPath() {
        appTerminationFastPathEnabled.withLock { $0 = true }
    }

    package static func resetAppTerminationFastPath() {
        appTerminationFastPathEnabled.withLock { $0 = false }
    }

    static func cooperativeCancellationWaitTimeout() -> TimeInterval {
        currentTiming().cooperativeWaitTimeout
    }

    #if DEBUG
        /// Test seam (#481): invoked once per cleanup poll sleep, inside the task that performs
        /// cleanup, so a regression test can bound reaper iterations after cancellation.
        @TaskLocal static var reaperPollObserverForTesting: (@Sendable () -> Void)?
    #endif

    private static let cleanupPollTimerQueue = DispatchQueue.global(qos: .userInitiated)

    /// Suspends for one cleanup poll interval regardless of task cancellation.
    ///
    /// Cleanup escalation (SIGTERM grace, then SIGKILL grace) frequently runs inside a task
    /// that has already been cancelled — `waitForTerminationStatus` enters it *because* of
    /// cancellation. `Task.sleep` returns immediately on a cancelled task, which turned the
    /// bounded wait into a busy loop of `waitpid`/`killpg` probes until the deadline (#481).
    /// A one-shot Dispatch timer does not observe task cancellation, so the configured
    /// cadence holds either way; the continuation is resumed exactly once by that timer.
    private static func sleepBetweenCleanupPolls(nanoseconds: UInt64) async {
        #if DEBUG
            reaperPollObserverForTesting?()
        #endif
        let delay = Int(min(nanoseconds, UInt64(Int.max)))
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            cleanupPollTimerQueue.asyncAfter(deadline: .now() + .nanoseconds(delay)) {
                continuation.resume()
            }
        }
    }

    package static func currentTimeoutCleanupPolicy() -> TimeoutCleanupPolicy {
        let timing = currentTiming()
        return TimeoutCleanupPolicy(
            sigtermGrace: timing.sigtermGrace,
            sigkillGrace: timing.sigkillGrace
        )
    }

    private static func currentTiming() -> TerminationTiming {
        let fastPathEnabled = appTerminationFastPathEnabled.withLock { $0 }

        if fastPathEnabled {
            return TerminationTiming(
                cooperativeWaitTimeout: appTerminationCooperativeWaitTimeout,
                sigtermGrace: appTerminationSigtermGracePeriod,
                sigkillGrace: appTerminationSigkillGracePeriod
            )
        }

        return TerminationTiming(
            cooperativeWaitTimeout: defaultCooperativeWaitTimeout,
            sigtermGrace: defaultSigtermGracePeriod,
            sigkillGrace: defaultSigkillGracePeriod
        )
    }

    enum PlatformWaitOutcome {
        case exited(status: Int32)
        case stillRunning
        case failed(errno: Int32)
    }

    static func platformWaitNoHang(pid: pid_t) -> PlatformWaitOutcome {
        platformWait(pid: pid, blocking: false)
    }

    static func platformWaitBlocking(pid: pid_t) -> PlatformWaitOutcome {
        platformWait(pid: pid, blocking: true)
    }

    private static func platformWait(pid: pid_t, blocking: Bool) -> PlatformWaitOutcome {
        #if os(Windows)
            var exitCode: Int32 = 0
            let result = rpce_windows_process_wait(Int64(pid), blocking ? -1 : 0, &exitCode)
            switch result {
            case 1:
                return .exited(status: exitCode)
            case 0:
                return .stillRunning
            default:
                return .failed(errno: errno)
            }
        #else
            var status: Int32 = 0
            while true {
                let result = waitpid(pid, &status, blocking ? 0 : WNOHANG)
                if result == pid { return .exited(status: status) }
                if result == 0 { return .stillRunning }
                if errno == EINTR { continue }
                return .failed(errno: errno)
            }
        #endif
    }

    #if !os(Windows)
        @inline(__always)
        private static func waitStatusExited(_ status: Int32) -> Bool {
            (status & 0x7F) == 0
        }

        @inline(__always)
        private static func waitStatusExitCode(_ status: Int32) -> Int32 {
            (status >> 8) & 0xFF
        }

        @inline(__always)
        private static func waitStatusSignaled(_ status: Int32) -> Bool {
            let signal = status & 0x7F
            return signal != 0 && signal != 0x7F
        }

        @inline(__always)
        private static func waitStatusSignal(_ status: Int32) -> Int32 {
            status & 0x7F
        }
    #endif

    /// Decodes a raw `waitpid` status into a detailed exit status. Statuses that
    /// are neither a normal exit nor an uncaught signal (for example a stopped
    /// child) fall back to `.exited(code: rawStatus)`, matching the historical
    /// normalized fallback of returning the raw status unchanged. On Windows
    /// the platform wait leaves synthesize the raw exit code as the status.
    static func decodeWaitStatus(_ rawStatus: Int32) -> ProcessExitStatus {
        #if os(Windows)
            return .exited(code: rawStatus)
        #else
            if waitStatusExited(rawStatus) { return .exited(code: waitStatusExitCode(rawStatus)) }
            if waitStatusSignaled(rawStatus) { return .uncaughtSignal(signal: waitStatusSignal(rawStatus)) }
            return .exited(code: rawStatus)
        #endif
    }

    private static func safeProcessGroupID(_ processGroupID: pid_t?) -> pid_t? {
        #if os(Windows)
            // Windows has no process groups in this layer; signaling always
            // targets the root PID directly.
            return nil
        #else
        guard let processGroupID, processGroupID > 0 else { return nil }
        // Never signal our own group; provider cleanup must not be able to take down
        // RepoPrompt or the test runner if metadata is wrong or a PID/PGID was reused.
        // A stale PGID could theoretically be reused by an unrelated process family
        // after the original group exits; cleanup callers keep the TERM→KILL window
        // short and only pass PGIDs returned from ProcessLauncher.spawn.
        guard processGroupID != getpgrp() else { return nil }
        return processGroupID
        #endif
    }

    private static func processGroupExists(_ processGroupID: pid_t?) -> Bool {
        #if os(Windows)
            // No process groups on Windows; safeProcessGroupID is always nil there.
            return false
        #else
            guard let processGroupID = safeProcessGroupID(processGroupID) else { return false }
            if killpg(processGroupID, 0) == 0 { return true }
            return errno == EPERM
        #endif
    }

    @discardableResult
    package static func signalProcessGroupOnly(
        processGroupID: pid_t,
        signal: Int32,
        logger: (String) -> Void = { _ in }
    ) -> Bool {
        #if os(Windows)
            return false
        #else
            guard let processGroupID = safeProcessGroupID(processGroupID) else { return false }
            if killpg(processGroupID, signal) == 0 { return true }
            if errno != ESRCH {
                let message = String(cString: strerror(errno))
                logger("killpg(\(processGroupID), \(signal)) failed: \(message)")
            }
            return false
        #endif
    }

    @discardableResult
    package static func signalProcessGroupOrPID(
        pid: pid_t,
        processGroupID: pid_t?,
        signal: Int32,
        logger: (String) -> Void = { _ in }
    ) -> Bool {
        #if os(Windows)
            // No graceful signal exists; every escalation step terminates.
            if rpce_windows_process_terminate(Int64(pid)) == 0 { return true }
            if errno != ESRCH {
                let message = String(cString: strerror(errno))
                logger("terminate(\(pid)) failed: \(message)")
            }
            return false
        #else
            if let processGroupID = safeProcessGroupID(processGroupID) {
                if killpg(processGroupID, signal) == 0 { return true }
                if errno != ESRCH {
                    let message = String(cString: strerror(errno))
                    logger("killpg(\(processGroupID), \(signal)) failed: \(message); falling back to pid \(pid)")
                }
            }
            if kill(pid, signal) == 0 { return true }
            if errno != ESRCH {
                let message = String(cString: strerror(errno))
                logger("kill(\(pid), \(signal)) failed: \(message)")
            }
            return false
        #endif
    }

    private static func waitForExitUntil(
        pid: pid_t,
        processGroupID: pid_t?,
        status: inout Int32,
        rootExited: inout Bool,
        deadline: TimeInterval,
        pollIntervalNs: UInt64,
        waitForProcessGroupExit: Bool,
        logger: (String) -> Void
    ) async -> Bool {
        while ProcessInfo.processInfo.systemUptime < deadline {
            if !rootExited {
                switch platformWaitNoHang(pid: pid) {
                case let .exited(newStatus):
                    status = newStatus
                    rootExited = true
                case .stillRunning:
                    break
                case let .failed(err):
                    if err == ECHILD {
                        rootExited = true
                    } else {
                        let message = String(cString: strerror(err))
                        logger("waitpid failed while reaping process \(pid): \(message)")
                        return false
                    }
                }
            }
            if rootExited {
                if !waitForProcessGroupExit || !processGroupExists(processGroupID) {
                    return true
                }
            }
            await sleepBetweenCleanupPolls(nanoseconds: pollIntervalNs)
        }
        return false
    }

    private static func terminateAndReap(
        pid: pid_t,
        processGroupID: pid_t?,
        status: inout Int32,
        sigtermGrace: TimeInterval,
        sigkillGrace: TimeInterval,
        logger: (String) -> Void
    ) async -> Int32 {
        await terminateAndReapStatus(
            pid: pid,
            processGroupID: processGroupID,
            status: &status,
            sigtermGrace: sigtermGrace,
            sigkillGrace: sigkillGrace,
            logger: logger
        ).normalizedExitCode
    }

    private static func terminateAndReapStatus(
        pid: pid_t,
        processGroupID: pid_t?,
        status: inout Int32,
        sigtermGrace: TimeInterval,
        sigkillGrace: TimeInterval,
        logger: (String) -> Void
    ) async -> ProcessExitStatus {
        let shortPollNs = UInt64(pollInterval * 1_000_000_000)
        var lastSignal: Int32?
        var rootExited = false

        if signalProcessGroupOrPID(pid: pid, processGroupID: processGroupID, signal: SIGTERM, logger: logger) {
            lastSignal = SIGTERM
        } else {
            logger("Process \(pid) could not be signaled with SIGTERM; waiting for exit/reap")
        }

        let waitForProcessGroupExit = safeProcessGroupID(processGroupID) != nil
        let sigtermDeadline = ProcessInfo.processInfo.systemUptime + max(sigtermGrace, 0)
        if await waitForExitUntil(
            pid: pid,
            processGroupID: processGroupID,
            status: &status,
            rootExited: &rootExited,
            deadline: sigtermDeadline,
            pollIntervalNs: shortPollNs,
            waitForProcessGroupExit: waitForProcessGroupExit,
            logger: logger
        ) {
            return decodeWaitStatus(status)
        }

        logger("Process \(pid) family did not exit after SIGTERM; sending SIGKILL")
        let sentSIGKILL: Bool = if rootExited {
            if let processGroupID = safeProcessGroupID(processGroupID) {
                signalProcessGroupOnly(
                    processGroupID: processGroupID,
                    signal: SIGKILL,
                    logger: logger
                )
            } else {
                false
            }
        } else {
            signalProcessGroupOrPID(
                pid: pid,
                processGroupID: processGroupID,
                signal: SIGKILL,
                logger: logger
            )
        }
        if sentSIGKILL {
            lastSignal = SIGKILL
        } else {
            logger("Process \(pid) could not be signaled with SIGKILL; waiting for exit/reap")
        }

        let sigkillDeadline = ProcessInfo.processInfo.systemUptime + max(sigkillGrace, 0)
        if await waitForExitUntil(
            pid: pid,
            processGroupID: processGroupID,
            status: &status,
            rootExited: &rootExited,
            deadline: sigkillDeadline,
            pollIntervalNs: shortPollNs,
            waitForProcessGroupExit: waitForProcessGroupExit,
            logger: logger
        ) {
            return decodeWaitStatus(status)
        }

        if let signal = lastSignal {
            return .uncaughtSignal(signal: signal)
        }
        return decodeWaitStatus(status)
    }

    /// Registers one cancellation-independent direct-child observation. The
    /// `beforeReap` runs synchronously after a non-destructive terminal probe
    /// and before the sole destructive wait. The completion must return promptly
    /// so unrelated child exits can be processed.
    static func observeChildStatus(
        pid: pid_t,
        beforeReap: @escaping @Sendable () -> Void = {},
        completion: @escaping @Sendable (Result<ProcessExitStatus, ProcessTerminationError>) -> Void
    ) {
        ChildStatusReaperRegistry.shared.observe(
            pid: pid,
            beforeReap: beforeReap,
            completion: completion
        )
    }

    /// Checks child terminal state without consuming the status owned by the
    /// sole reaper. ECHILD also closes PID signaling because the child status
    /// has already been consumed by an observer or ownership was lost.
    package static func childIsTerminalOrAlreadyReaped(_ pid: pid_t) -> Bool {
        var probeErrno: Int32 = 0
        let result = rpce_waitid_probe_exited(Int64(pid), &probeErrno)
        if result == 1 {
            return true
        }
        if result == 0 {
            return false
        }
        return probeErrno == ECHILD
    }

    /// Async convenience wrapper over the callback-based sole-reaper primitive.
    package static func reapChildStatus(
        pid: pid_t,
        beforeReap: @escaping @Sendable () -> Void = {}
    ) async throws -> ProcessExitStatus {
        try await withCheckedThrowingContinuation { continuation in
            observeChildStatus(pid: pid, beforeReap: beforeReap) { result in
                continuation.resume(with: result)
            }
        }
    }

    /// Applies bounded TERM-to-KILL cleanup using process-group signaling only.
    /// The API intentionally accepts no PID and never calls waitpid, so it is
    /// safe both while another owner is reaping the direct child and after reap.
    static func terminateProcessGroup(
        processGroupID: pid_t?,
        sigtermGrace: TimeInterval? = nil,
        sigkillGrace: TimeInterval? = nil,
        logger: (String) -> Void = { _ in }
    ) async {
        guard let processGroupID = safeProcessGroupID(processGroupID),
              processGroupExists(processGroupID)
        else {
            return
        }

        let timing = currentTiming()
        _ = signalProcessGroupOnly(
            processGroupID: processGroupID,
            signal: SIGTERM,
            logger: logger
        )
        let shortPollNs = UInt64(pollInterval * 1_000_000_000)
        let termDeadline = ProcessInfo.processInfo.systemUptime + max(sigtermGrace ?? timing.sigtermGrace, 0)
        while ProcessInfo.processInfo.systemUptime < termDeadline {
            guard processGroupExists(processGroupID) else { return }
            await sleepBetweenCleanupPolls(nanoseconds: shortPollNs)
        }
        guard processGroupExists(processGroupID) else { return }

        _ = signalProcessGroupOnly(
            processGroupID: processGroupID,
            signal: SIGKILL,
            logger: logger
        )
        let killDeadline = ProcessInfo.processInfo.systemUptime + max(sigkillGrace ?? timing.sigkillGrace, 0)
        while ProcessInfo.processInfo.systemUptime < killDeadline {
            guard processGroupExists(processGroupID) else { return }
            await sleepBetweenCleanupPolls(nanoseconds: shortPollNs)
        }
        if processGroupExists(processGroupID) {
            logger("Process group \(processGroupID) remained after bounded SIGKILL cleanup")
        }
    }

    /// Cleans descendants after the direct child has already been reaped.
    /// Retained as the explicit call-site vocabulary for sole-reaper lifecycles.
    package static func terminateProcessGroupAfterRootReap(
        processGroupID: pid_t?,
        sigtermGrace: TimeInterval? = nil,
        sigkillGrace: TimeInterval? = nil,
        logger: (String) -> Void = { _ in }
    ) async {
        await terminateProcessGroup(
            processGroupID: processGroupID,
            sigtermGrace: sigtermGrace,
            sigkillGrace: sigkillGrace,
            logger: logger
        )
    }

    /// Applies TERM-to-KILL policy to a child whose sole destructive reap is
    /// already owned by `ChildProcessExitObserver`. No code in this path calls
    /// `waitpid`; descendant cleanup starts only after observation settles.
    package static func terminateObservedProcessFamily(
        observer: ChildProcessExitObserver,
        processGroupID: pid_t?,
        sigtermGrace: TimeInterval? = nil,
        sigkillGrace: TimeInterval? = nil,
        logger: (String) -> Void = { _ in }
    ) async {
        let timing = currentTiming()
        let termGrace = max(sigtermGrace ?? timing.sigtermGrace, 0)
        let killGrace = max(sigkillGrace ?? timing.sigkillGrace, 0)

        if await observer.wait(timeout: 0) == nil {
            _ = observer.signalRootProcessFamilyIfUnreaped(
                processGroupID: processGroupID,
                signal: SIGTERM,
                logger: logger
            )
        }

        if await observer.wait(timeout: termGrace) == nil {
            logger("Process \(observer.pid) did not exit after SIGTERM; sending SIGKILL")
            _ = observer.signalRootProcessFamilyIfUnreaped(
                processGroupID: processGroupID,
                signal: SIGKILL,
                logger: logger
            )
            if await observer.wait(timeout: killGrace) == nil {
                logger("Process \(observer.pid) has not settled after bounded SIGKILL cleanup; sole-reaper observation remains active")
                if observer.isRootSignalingClosed {
                    await terminateProcessGroupAfterRootReap(
                        processGroupID: processGroupID,
                        sigtermGrace: termGrace,
                        sigkillGrace: killGrace,
                        logger: logger
                    )
                }
                return
            }
        }

        await terminateProcessGroupAfterRootReap(
            processGroupID: processGroupID,
            sigtermGrace: termGrace,
            sigkillGrace: killGrace,
            logger: logger
        )
    }

    package static func waitForTermination(
        pid: pid_t,
        processGroupID: pid_t?,
        timeout: TimeInterval?,
        timeoutCleanupPolicy: TimeoutCleanupPolicy? = nil,
        logger: (String) -> Void = { _ in }
    ) async throws -> (exitCode: Int32, timedOut: Bool) {
        let outcome = try await waitForTerminationStatus(
            pid: pid,
            processGroupID: processGroupID,
            timeout: timeout,
            timeoutCleanupPolicy: timeoutCleanupPolicy,
            logger: logger
        )
        return (outcome.status.normalizedExitCode, outcome.timedOut)
    }

    /// Detailed variant of `waitForTermination` that preserves exited-vs-signaled
    /// semantics. Identical waiting, cancellation, timeout, and escalation
    /// behavior; only the result representation differs. ECHILD without a status
    /// reaped by this owner is reported as ownership loss rather than decoded.
    package static func waitForTerminationStatus(
        pid: pid_t,
        processGroupID: pid_t?,
        timeout: TimeInterval?,
        timeoutCleanupPolicy: TimeoutCleanupPolicy? = nil,
        logger: (String) -> Void = { _ in }
    ) async throws -> (status: ProcessExitStatus, timedOut: Bool) {
        var status: Int32 = 0
        let start = ProcessInfo.processInfo.systemUptime
        let shortPollNs = UInt64(pollInterval * 1_000_000_000)
        let longPollNs = UInt64(longPollInterval * 1_000_000_000)

        @inline(__always)
        func currentPollNs() -> UInt64 {
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            return elapsed < longPollThreshold ? shortPollNs : longPollNs
        }

        if let timeout {
            let deadline = ProcessInfo.processInfo.systemUptime + timeout
            while true {
                if Task.isCancelled {
                    let timing = currentTiming()
                    logger("Process cancelled; terminating")
                    let exitStatus = await terminateAndReapStatus(
                        pid: pid,
                        processGroupID: processGroupID,
                        status: &status,
                        sigtermGrace: timing.sigtermGrace,
                        sigkillGrace: timing.sigkillGrace,
                        logger: logger
                    )
                    return (exitStatus, false)
                }

                switch platformWaitNoHang(pid: pid) {
                case let .exited(newStatus):
                    status = newStatus
                    return (decodeWaitStatus(status), false)
                case .stillRunning:
                    if ProcessInfo.processInfo.systemUptime >= deadline {
                        let cleanupPolicy = timeoutCleanupPolicy ?? currentTimeoutCleanupPolicy()
                        logger("Process timed out after \(timeout) seconds; sending SIGTERM")
                        let exitStatus = await terminateAndReapStatus(
                            pid: pid,
                            processGroupID: processGroupID,
                            status: &status,
                            sigtermGrace: cleanupPolicy.sigtermGrace,
                            sigkillGrace: cleanupPolicy.sigkillGrace,
                            logger: logger
                        )
                        return (exitStatus, true)
                    }
                    try? await Task.sleep(nanoseconds: currentPollNs())
                    continue
                case let .failed(err):
                    if err == ECHILD {
                        throw ProcessTerminationError.childOwnershipLost(pid: pid)
                    }
                    throw ProcessTerminationError.waitFailed(String(cString: strerror(err)))
                }
            }
        }

        while true {
            if Task.isCancelled {
                let timing = currentTiming()
                logger("Process cancelled; terminating")
                let exitStatus = await terminateAndReapStatus(
                    pid: pid,
                    processGroupID: processGroupID,
                    status: &status,
                    sigtermGrace: timing.sigtermGrace,
                    sigkillGrace: timing.sigkillGrace,
                    logger: logger
                )
                return (exitStatus, false)
            }

            switch platformWaitNoHang(pid: pid) {
            case let .exited(newStatus):
                status = newStatus
                return (decodeWaitStatus(status), false)
            case .stillRunning:
                try? await Task.sleep(nanoseconds: currentPollNs())
                continue
            case let .failed(err):
                if err == ECHILD {
                    throw ProcessTerminationError.childOwnershipLost(pid: pid)
                }
                throw ProcessTerminationError.waitFailed(String(cString: strerror(err)))
            }
        }
    }

    package static func terminateAndReap(
        pid: pid_t,
        processGroupID: pid_t?,
        sigtermGrace: TimeInterval? = nil,
        sigkillGrace: TimeInterval? = nil,
        logger: (String) -> Void = { _ in }
    ) async -> Int32 {
        var status: Int32 = 0
        let timing = currentTiming()
        return await terminateAndReap(
            pid: pid,
            processGroupID: processGroupID,
            status: &status,
            sigtermGrace: sigtermGrace ?? timing.sigtermGrace,
            sigkillGrace: sigkillGrace ?? timing.sigkillGrace,
            logger: logger
        )
    }
}
