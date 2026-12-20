#if canImport(Combine)
    import Combine
#else
    import RepoPromptPlatform
#endif
import Foundation
@testable import RepoPromptProviderQuota
@testable import RepoPromptSettingsCore
import XCTest

// Sticky usage indicator and stale-triggered refresh, end to end through the MainActor store.
//
// Contract: once the pill has a value it stays visible; aging, refreshing, failed reads and
// account changes change its *state*, never its presence. Only display-off / source-off hide it.
#if canImport(Darwin)
    @MainActor
#endif
final class ProviderQuotaIndicatorLifecycleTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - Sticky display

    func testIndicatorStaysVisibleAndStaleMarkedPastTheStaleHorizon() async {
        let clock = MutableClock(start)
        let source = ScriptedSource()
        let store = await makeStore(source: source, clock: clock)
        await store.activate()
        await source.emit(.loaded(fiveHourSnapshot(used: 42, observedAt: start, resetsAt: start.addingTimeInterval(4 * 3600))))
        let shown = await waitUntil { store.indicatorState != nil }
        XCTAssertTrue(shown)

        // A 5-hour window's horizon is 75 minutes; two hours later the reading is aged.
        await clock.advance(by: 2 * 3600)
        await store.revalidateFreshness()

        let state = await store.indicatorState
        XCTAssertNotNil(state, "an aged reading must stay visible rather than vanish")
        XCTAssertEqual(state?.usedPercent, 42)
        XCTAssertEqual(state?.freshness, .stale)
        XCTAssertEqual(state?.observedAt?.timeIntervalSince1970 ?? 0, start.timeIntervalSince1970, accuracy: 60)
        await store.deactivate()
    }

    func testResetPassedReadingStaysVisibleWithResetPassedState() async {
        let clock = MutableClock(start)
        let source = ScriptedSource()
        let store = await makeStore(source: source, clock: clock)
        await store.activate()
        await source.emit(.loaded(fiveHourSnapshot(used: 80, observedAt: start, resetsAt: start.addingTimeInterval(3600))))
        let shown = await waitUntil { store.indicatorState != nil }
        XCTAssertTrue(shown)

        await clock.advance(by: 90 * 60)
        await store.revalidateFreshness()

        let hoistedIndicator1 = await store.indicatorState
        XCTAssertNotNil(hoistedIndicator1, "a passed reset keeps the last value visible")
        let hoistedIndicator2 = await store.indicatorState
        XCTAssertEqual(hoistedIndicator2?.usedPercent, 80)
        let hoistedIndicator3 = await store.indicatorState
        XCTAssertEqual(hoistedIndicator3?.freshness, .resetPassed)
        await store.deactivate()
    }

    func testFailedReadKeepsLastValueWithFailedState() async {
        let clock = MutableClock(start)
        let source = ScriptedSource()
        let store = await makeStore(source: source, clock: clock)
        await store.activate()
        let snapshot = await fiveHourSnapshot(used: 42, observedAt: start, resetsAt: start.addingTimeInterval(4 * 3600))
        await source.emit(.loaded(snapshot))
        let shown = await waitUntil { store.indicatorState != nil }
        XCTAssertTrue(shown)

        await source.emit(.failed(reason: "Usage limits are not available right now.", previous: snapshot))
        let failed = await waitUntil { store.indicatorState?.refreshFailed == true }

        XCTAssertTrue(failed)
        let hoistedIndicator4 = await store.indicatorState
        XCTAssertEqual(hoistedIndicator4?.usedPercent, 42, "a failed refresh keeps the previous figure")
        await store.deactivate()
    }

    func testAccountChangeShowsNeutralUnavailableInsteadOfRemovingThePill() async {
        let clock = MutableClock(start)
        let source = ScriptedSource()
        let store = await makeStore(source: source, clock: clock)
        await store.activate()
        await source.emit(.loaded(fiveHourSnapshot(used: 42, observedAt: start, resetsAt: nil)))
        let shown = await waitUntil { store.indicatorState != nil }
        XCTAssertTrue(shown)

        // Account switch / sign-out: the service discards the snapshot and republishes idle.
        await source.emit(.idle)
        let neutral = await waitUntil { store.indicatorState?.freshness == .unavailable }

        XCTAssertTrue(neutral)
        let hoistedIndicator5 = await store.indicatorState
        XCTAssertNotNil(hoistedIndicator5, "the pill stays in place")
        let hoistedIndicator6 = await store.indicatorState
        XCTAssertNil(hoistedIndicator6?.usedPercent, "the prior account's figure is not shown")

        // A failed read without a previous snapshot (sign-in required) is also neutral.
        await source.emit(.failed(reason: "Sign in", previous: nil))
        await settle()
        let hoistedIndicator7 = await store.indicatorState
        XCTAssertEqual(hoistedIndicator7?.freshness, .unavailable)
        let hoistedIndicator8 = await store.indicatorState
        XCTAssertNil(hoistedIndicator8?.usedPercent)
        await store.deactivate()
    }

    func testNothingRendersBeforeTheFirstValue() async {
        let clock = MutableClock(start)
        let source = ScriptedSource()
        let store = await makeStore(source: source, clock: clock)
        await store.activate()
        await source.emit(.loading)
        await source.emit(.idle)
        try? await Task.sleep(nanoseconds: 50_000_000)
        let hoistedIndicator9 = await store.indicatorState
        XCTAssertNil(hoistedIndicator9, "with no value ever observed there is nothing to keep")
        await store.deactivate()
    }

    func testTurningTheDisplayOffHidesTheIndicator() async {
        let clock = MutableClock(start)
        let source = ScriptedSource()
        let store = await makeStore(source: source, clock: clock)
        await store.activate()
        await source.emit(.loaded(fiveHourSnapshot(used: 42, observedAt: start, resetsAt: nil)))
        let shown = await waitUntil { store.indicatorState != nil }
        XCTAssertTrue(shown)

        await store.setPresentationEnabled(false)
        let hoistedIndicator10 = await store.indicatorState
        XCTAssertNil(hoistedIndicator10, "display off is a hide reason")

        await store.setPresentationEnabled(true)
        await source.emit(.loaded(fiveHourSnapshot(used: 43, observedAt: start, resetsAt: nil)))
        let reshown = await waitUntil { store.indicatorState?.usedPercent == 43 }
        XCTAssertTrue(reshown, "display back on shows the current value")
        await store.setEnabled(false)
        let hoistedIndicator11 = await store.indicatorState
        XCTAssertNil(hoistedIndicator11, "source off is a hide reason")
        await store.deactivate()
    }

    // MARK: - Stale-triggered automatic refresh

    func testStalenessTriggersExactlyOneAutomaticReadPerFifteenMinuteGap() async {
        let clock = MutableClock(start)
        let reader = Reader(clock: clock, age: 3 * 3600)
        let (store, service) = await makeLiveStore(reader: reader, clock: clock)
        await store.activate()
        let primed = await waitUntil { await reader.count == 1 }
        XCTAssertTrue(primed, "the startup read happens once")
        let shown = await waitUntil { store.indicatorState != nil }
        XCTAssertTrue(shown)

        // Stale immediately, but the last attempt was just now.
        await store.revalidateFreshness()
        await settleAutomaticRefresh(store)
        var count = await reader.count
        XCTAssertEqual(count, 1, "a tick within the automatic gap issues no read")

        await clock.advance(by: 16 * 60)
        await store.revalidateFreshness()
        let refreshed = await waitUntil { await reader.count == 2 }
        XCTAssertTrue(refreshed, "a stale reading past the gap triggers one automatic read")
        await settleAutomaticRefresh(store)

        // Each tick runs to completion, so every one is a real admission attempt.
        for _ in 0 ..< 3 {
            await store.revalidateFreshness()
            await settleAutomaticRefresh(store)
        }
        await clock.advance(by: 10 * 60)
        await store.revalidateFreshness()
        await settleAutomaticRefresh(store)
        count = await reader.count
        XCTAssertEqual(count, 2, "repeated ticks inside fifteen minutes issue nothing")

        await clock.advance(by: 6 * 60)
        await store.revalidateFreshness()
        let again = await waitUntil { await reader.count == 3 }
        XCTAssertTrue(again)
        await settleAutomaticRefresh(store)
        await store.deactivate()
        await service.shutdown()
    }

    func testFailureBackoffAndInFlightReadSuppressAutomaticRefresh() async {
        let clock = MutableClock(start)
        let reader = Reader(clock: clock, age: 3 * 3600)
        let (store, service) = await makeLiveStore(reader: reader, clock: clock, automaticInterval: 30)
        await store.activate()
        let primed = await waitUntil { await reader.count == 1 }
        XCTAssertTrue(primed)
        let shown = await waitUntil { store.indicatorState != nil }
        XCTAssertTrue(shown)

        await reader.setMode(.fail)
        await clock.advance(by: 31)
        await store.revalidateFreshness()
        let failedRead = await waitUntil { await reader.count == 2 }
        XCTAssertTrue(failedRead)
        let failedState = await waitUntil { store.indicatorState?.refreshFailed == true }
        XCTAssertTrue(failedState)
        let hoistedIndicator12 = await store.indicatorState
        XCTAssertEqual(hoistedIndicator12?.usedPercent, 42, "a failed refresh keeps the figure")
        await settleAutomaticRefresh(store)

        // First failure backs off 60s; the 30s gap alone would admit a read.
        await clock.advance(by: 45)
        await store.revalidateFreshness()
        await settleAutomaticRefresh(store)
        var count = await reader.count
        XCTAssertEqual(count, 2, "failure backoff suppresses the automatic read")

        await reader.setMode(.succeed)
        await clock.advance(by: 20)
        await store.revalidateFreshness()
        let recovered = await waitUntil { await reader.count == 3 }
        XCTAssertTrue(recovered, "after backoff the automatic read resumes")
        let cleared = await waitUntil { store.indicatorState?.refreshFailed == false }
        XCTAssertTrue(cleared, "a successful read clears the failed state")
        // The recovery cycle must finish before the next tick, or that tick is coalesced away.
        await settleAutomaticRefresh(store)

        await reader.setMode(.hold)
        await clock.advance(by: 31)
        await store.revalidateFreshness()
        let held = await waitUntil { await reader.count == 4 }
        XCTAssertTrue(held, "the next stale tick admits one read")
        let updating = await waitUntil { store.indicatorState?.isUpdating == true }
        XCTAssertTrue(updating, "an admitted read shows updating in place")
        for _ in 0 ..< 3 {
            await clock.advance(by: 31)
            await store.revalidateFreshness()
            await store.refreshOnForeground()
        }
        await settle()
        count = await reader.count
        XCTAssertEqual(count, 4, "an in-flight read is never duplicated")
        await reader.release()
        let done = await waitUntil { store.indicatorState?.isUpdating == false }
        XCTAssertTrue(done)
        await settleAutomaticRefresh(store)
        await store.deactivate()
        await service.shutdown()
    }

    func testForegroundRoutesThroughTheStaleGate() async {
        let clock = MutableClock(start)
        let reader = Reader(clock: clock, age: 0)
        let (store, service) = await makeLiveStore(reader: reader, clock: clock)
        await store.activate()
        let primed = await waitUntil { await reader.count == 1 }
        XCTAssertTrue(primed)
        let shown = await waitUntil { store.indicatorState != nil }
        XCTAssertTrue(shown)

        await clock.advance(by: 20 * 60)
        await store.refreshOnForeground()
        await settle()
        var count = await reader.count
        XCTAssertEqual(count, 1, "a fresh reading spends no read on foreground")

        await clock.advance(by: 2 * 3600)
        await store.refreshOnForeground()
        let refreshed = await waitUntil { await reader.count == 2 }
        XCTAssertTrue(refreshed, "a stale reading refreshes on foreground instead of being a no-op")
        await settleAutomaticRefresh(store)
        count = await reader.count
        XCTAssertEqual(count, 2)
        await store.deactivate()
        await service.shutdown()
    }

    func testAutomaticRefreshUpdatesInPlaceWithoutHidingThePill() async {
        let clock = MutableClock(start)
        let reader = Reader(clock: clock, age: 0)
        let (store, service) = await makeLiveStore(reader: reader, clock: clock)
        await store.activate()
        let shown = await waitUntil { store.indicatorState != nil }
        XCTAssertTrue(shown)

        var publications: [ProviderQuotaIndicatorState?] = []
        let recorder = await store.$indicatorState.dropFirst().sink { publications.append($0) }
        defer { recorder.cancel() }

        await reader.setPercent(55)
        await clock.advance(by: 2 * 3600)
        await store.revalidateFreshness()
        let refreshed = await waitUntil {
            store.indicatorState?.usedPercent == 55 && store.indicatorState?.isUpdating == false
        }

        XCTAssertTrue(refreshed, "the stale reading is replaced in place")
        let hoistedIndicator13 = await store.indicatorState
        XCTAssertEqual(hoistedIndicator13?.freshness, .fresh, "a successful refresh clears stale")
        XCTAssertFalse(publications.contains { $0 == nil }, "the pill never disappears during a refresh cycle")
        await settleAutomaticRefresh(store)
        await store.deactivate()
        await service.shutdown()
    }

    // MARK: - Manual refresh (Settings button / pill context menu)

    func testManualRefreshBypassesAutomaticThrottleAndCoalesces() async {
        let clock = MutableClock(start)
        let reader = Reader(clock: clock, age: 3 * 3600)
        let (store, service) = await makeLiveStore(reader: reader, clock: clock)
        await store.activate()
        let primed = await waitUntil { await reader.count == 1 }
        XCTAssertTrue(primed)
        let shown = await waitUntil { store.indicatorState != nil }
        XCTAssertTrue(shown)

        await clock.advance(by: 5 * 60)
        await store.revalidateFreshness()
        await settleAutomaticRefresh(store)
        var count = await reader.count
        XCTAssertEqual(count, 1, "the automatic gap still holds")

        await store.refresh()
        let manual = await waitUntil { await reader.count == 2 }
        XCTAssertTrue(manual, "a user refresh is not subject to the automatic gap")
        let manualDone = await waitUntil { !store.isRefreshing }
        XCTAssertTrue(manualDone)

        await reader.setMode(.hold)
        await clock.advance(by: 2 * 60)
        await store.refresh()
        let hoistedIndicator14 = await store.indicatorState
        XCTAssertEqual(hoistedIndicator14?.isUpdating, true, "manual refresh shows updating in place")
        await store.refresh()
        await store.revalidateFreshness()
        let direct = Task { await service.refreshNow() }
        await settle()
        count = await reader.count
        XCTAssertEqual(count, 3, "one read at a time")
        let hoistedIndicator15 = await store.indicatorState
        XCTAssertNotNil(hoistedIndicator15)
        await reader.release()
        await direct.value
        let released = await waitUntil { !store.isRefreshing }
        XCTAssertTrue(released)
        await settleAutomaticRefresh(store)
        count = await reader.count
        XCTAssertEqual(count, 3)
        await store.deactivate()
        await service.shutdown()
    }

    // MARK: - Claude SDK display overlay

    func testSDKOverlayRefreshesTheDisplayOnlyAndSavesACLIRead() async throws {
        let clock = MutableClock(start)
        let reader = Reader(clock: clock, age: 0)
        let (store, service) = await makeLiveStore(reader: reader, clock: clock)
        await store.activate()
        let shown = await waitUntil { store.indicatorState != nil }
        XCTAssertTrue(shown)

        await clock.advance(by: 2 * 3600)
        await try store.applyDisplayOverlay(sdkSnapshot(utilization: 0.61, observedAt: clock.now, profile: "profile"))
        let hoistedIndicator16 = await store.indicatorState
        XCTAssertEqual(hoistedIndicator16?.usedPercent, 61, "a newer same-profile SDK reading updates the pill")
        let hoistedIndicator17 = await store.indicatorState
        XCTAssertEqual(hoistedIndicator17?.freshness, .fresh)

        await store.revalidateFreshness()
        let hoistedProp1 = await store.isAutomaticRefreshPending
        XCTAssertFalse(hoistedProp1, "a display kept current by telemetry requests no refresh")
        await settle()
        let count = await reader.count
        XCTAssertEqual(count, 1, "telemetry kept the display current, so no CLI read is spent")

        let latest = await service.latestSnapshot()
        XCTAssertEqual(latest?.buckets.first?.window(role: "five_hour")?.percent?.rawValue, 42, "the service snapshot is untouched")
        XCTAssertFalse(ProviderUsageBalancePolicy.reading(latest, now: clock.now).known, "balancing still sees a stale, unknown reading")

        await try store.applyDisplayOverlay(sdkSnapshot(utilization: 0.99, observedAt: clock.now.addingTimeInterval(60), profile: "/other/.claude"))
        let hoistedIndicator18 = await store.indicatorState
        XCTAssertNotEqual(hoistedIndicator18?.usedPercent, 99, "another profile's run never reaches the pill")
        let hoistedIndicator19 = await store.indicatorState
        XCTAssertNotNil(hoistedIndicator19)
        await store.deactivate()
        await service.shutdown()
    }

    // MARK: - Helpers

    @MainActor
    private func sdkSnapshot(utilization: Double, observedAt: Date, profile: String) throws -> ProviderQuotaSnapshot {
        let delta = try XCTUnwrap(ClaudeProviderQuotaMapper.delta(
            from: .init(status: .allowed, rateLimitType: "five_hour", utilization: utilization),
            observedAt: observedAt
        ))
        guard case let .merged(value) = ProviderQuotaMerge.apply(delta, to: nil) else { throw NSError(domain: "overlay", code: 1) }
        return ProviderQuotaSnapshot(
            accountKey: .init(lineage: .anthropicFirstParty, opaqueAccountID: nil, credentialProfileID: profile),
            buckets: value.buckets, facets: value.facets, source: value.source, coverage: value.coverage, observedAt: value.observedAt
        )
    }

    @MainActor
    private func fiveHourSnapshot(used: Double, observedAt: Date, resetsAt: Date?, profile: String = "profile") -> ProviderQuotaSnapshot {
        Self.snapshot(used: used, observedAt: observedAt, resetsAt: resetsAt, profile: profile)
    }

    fileprivate nonisolated static func snapshot(used: Double, observedAt: Date, resetsAt: Date?, profile: String = "profile") -> ProviderQuotaSnapshot {
        let bucketID = ProviderQuotaBucketID.synthesizedDefault
        let window = ProviderQuotaWindow(
            key: .init(bucketID: bucketID, nativeRole: "five_hour"),
            percent: ProviderQuotaPercent(rawValue: used, sense: .used, declaredUpperBound: 100),
            windowDuration: 5 * 3600,
            resetsAt: resetsAt,
            observedAt: observedAt
        )
        let bucket = ProviderQuotaBucket(
            bucketID: bucketID,
            displayLabel: nil,
            nativeModelAlias: nil,
            scope: .accountWide,
            reachedType: nil,
            isReached: nil,
            planType: nil,
            credits: nil,
            spendControl: nil,
            windows: [window]
        )
        return ProviderQuotaSnapshot(
            accountKey: .init(lineage: .anthropicFirstParty, opaqueAccountID: nil, credentialProfileID: profile),
            buckets: [bucket],
            facets: .empty,
            source: .claudeCLIUsage,
            coverage: .accountWideAggregateOnly,
            observedAt: observedAt
        )
    }

    @MainActor
    private func makeStore(source: ScriptedSource, clock: MutableClock) -> ProviderQuotaUIStore {
        ProviderQuotaUIStore(service: source, settingsProvider: { true }, now: { clock.now }, freshnessInterval: 0)
    }

    @MainActor
    private func makeLiveStore(
        reader: Reader,
        clock: MutableClock,
        automaticInterval: TimeInterval = 900
    ) async -> (ProviderQuotaUIStore, ProviderAccountQuotaService) {
        let service = ProviderAccountQuotaService(
            automaticInterval: automaticInterval,
            periodicReads: false,
            now: { clock.now },
            read: { _ in try await reader.read() }
        )
        await service.setEnabled(true)
        let store = ProviderQuotaUIStore(service: service, settingsProvider: { true }, now: { clock.now }, freshnessInterval: 0)
        return (store, service)
    }

    @MainActor
    private func settle() async {
        try? await Task.sleep(nanoseconds: 100_000_000)
    }

    /// Waits until the store's automatic refresh request (admitted or rejected) has returned,
    /// so the next tick is a fresh admission attempt rather than coalesced into this one.
    @MainActor
    private func settleAutomaticRefresh(_ store: ProviderQuotaUIStore, file: StaticString = #filePath, line: UInt = #line) async {
        let idle = await waitUntil { !store.isAutomaticRefreshPending }
        XCTAssertTrue(idle, "automatic refresh did not settle", file: file, line: line)
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval = 3, _ condition: @MainActor () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return false
    }

    final class MutableClock: @unchecked Sendable {
        private let lock = NSLock()
        private var current: Date
        init(_ start: Date) {
            current = start
        }

        var now: Date {
            lock.lock()
            defer { lock.unlock() }
            return current
        }

        @MainActor
        func advance(by interval: TimeInterval) {
            lock.lock()
            current = current.addingTimeInterval(interval)
            lock.unlock()
        }
    }

    private actor ScriptedSource: ProviderQuotaObserving {
        private var continuation: AsyncStream<ProviderQuotaStatus>.Continuation?
        private var current: ProviderQuotaStatus = .idle
        private(set) var manualReads = 0

        func subscribe() -> AsyncStream<ProviderQuotaStatus> {
            let (stream, continuation) = AsyncStream<ProviderQuotaStatus>.makeStream()
            self.continuation = continuation
            continuation.yield(current)
            return stream
        }

        func emit(_ status: ProviderQuotaStatus) {
            current = status
            continuation?.yield(status)
        }

        func setEnabled(_: Bool) {}
        func refreshNow() {
            manualReads += 1
        }

        func refreshOnForeground() {}
    }

    actor Reader {
        enum Mode { case succeed, fail, hold }
        private(set) var count = 0
        private var mode: Mode = .succeed
        private var percent: Double = 42
        private var held: [CheckedContinuation<Void, Never>] = []
        private let clock: MutableClock
        private let age: TimeInterval

        init(clock: MutableClock, age: TimeInterval) {
            self.clock = clock
            self.age = age
        }

        func setMode(_ mode: Mode) {
            self.mode = mode
        }

        func setPercent(_ percent: Double) {
            self.percent = percent
        }

        func release() {
            let pending = held
            held = []
            pending.forEach { $0.resume() }
        }

        func read() async throws -> ProviderQuotaSnapshot {
            count += 1
            switch mode {
            case .fail:
                throw ProviderQuotaReadError.transport
            case .hold:
                await withCheckedContinuation { held.append($0) }
            case .succeed:
                break
            }
            let observedAt = clock.now.addingTimeInterval(-age)
            return ProviderQuotaIndicatorLifecycleTests.snapshot(used: percent, observedAt: observedAt, resetsAt: observedAt.addingTimeInterval(4.9 * 3600))
        }
    }
}
