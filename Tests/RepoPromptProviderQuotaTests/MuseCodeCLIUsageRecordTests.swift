import Foundation
@testable import RepoPromptProviderQuota
import XCTest

final class MuseCodeCLIUsageRecordTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testMapsWindowAndWeeklyAllowances() throws {
        // Shape captured from `muse usage --json` (values altered).
        let data = Data("""
        {"schemaVersion":1,"allowance":{"tier":"Muse Code High Usage",\
        "window":{"usedPercent":10,"resetsAtMs":1800007200000},\
        "weekly":{"usedPercent":7,"resetsAtMs":1800604800000},\
        "asOfMs":1800000000000,"source":"mint"},"reason":null,"hint":null}
        """.utf8)
        let record = try XCTUnwrap(MuseCodeCLIUsageRecord.extract(data, at: now))
        let snapshot = try XCTUnwrap(record.snapshot())
        XCTAssertEqual(snapshot.source, .providerRead(.museCode))
        XCTAssertEqual(snapshot.accountKey.lineage, .provider(id: .museCode))
        XCTAssertNil(snapshot.accountKey.opaqueAccountID)
        XCTAssertEqual(snapshot.coverage, .reportedBucketsOnly)
        XCTAssertEqual(snapshot.observedAt, now)

        let bucket = try XCTUnwrap(snapshot.buckets.first)
        XCTAssertEqual(snapshot.buckets.count, 1)
        XCTAssertEqual(bucket.displayLabel, "Muse Code High Usage")
        XCTAssertEqual(bucket.scope, .accountWide)
        XCTAssertEqual(bucket.windows.map(\.nativeRole), ["window", "weekly"])

        let window = try XCTUnwrap(bucket.windows.first)
        XCTAssertEqual(window.percent?.rawValue, 10)
        XCTAssertEqual(window.percent?.sense, .used)
        XCTAssertEqual(window.percent?.declaredUpperBound, 100)
        XCTAssertNil(window.windowDuration, "the rolling window length is not reported and must not be guessed")
        XCTAssertEqual(window.resetsAt, Date(timeIntervalSince1970: 1_800_007_200))

        let weekly = try XCTUnwrap(bucket.windows.last)
        XCTAssertEqual(weekly.percent?.rawValue, 7)
        XCTAssertEqual(weekly.windowDuration, 604_800)
        XCTAssertEqual(weekly.resetsAt, Date(timeIntervalSince1970: 1_800_604_800))
    }

    func testSparseAndMalformedPayloadsStayHonest() throws {
        // Signed-out / unavailable allowance: no snapshot, never invented zeros.
        XCTAssertNil(MuseCodeCLIUsageRecord.extract(Data(#"{"schemaVersion":1,"allowance":null,"reason":"not_signed_in","hint":null}"#.utf8), at: now))
        // Unknown future schema must not be misread.
        XCTAssertNil(MuseCodeCLIUsageRecord.extract(Data(#"{"schemaVersion":2,"allowance":{"weekly":{"usedPercent":1}}}"#.utf8), at: now))
        XCTAssertNil(MuseCodeCLIUsageRecord.extract(Data("not json".utf8), at: now))

        // One window present: only that window is reported, with no percentage invented
        // from a malformed field.
        let sparse = Data(#"{"schemaVersion":1,"allowance":{"window":{"usedPercent":"high","resetsAtMs":1800007200000}}}"#.utf8)
        let snapshot = try XCTUnwrap(MuseCodeCLIUsageRecord.extract(sparse, at: now)?.snapshot())
        let windows = snapshot.buckets.flatMap(\.windows)
        XCTAssertEqual(windows.map(\.nativeRole), ["window"])
        XCTAssertNil(windows.first?.percent)
        XCTAssertEqual(windows.first?.resetsAt, Date(timeIntervalSince1970: 1_800_007_200))
        XCTAssertEqual(snapshot.observedAt, now, "without asOfMs the local read time is the observation time")
    }

    func testEncodedRecordCarriesNoRawPayload() throws {
        let data = Data(#"{"schemaVersion":1,"allowance":{"tier":"Muse Code High Usage","window":{"usedPercent":10,"resetsAtMs":1800007200000},"asOfMs":1800000000000,"source":"mint"}}"#.utf8)
        let record = try XCTUnwrap(MuseCodeCLIUsageRecord.extract(data, at: now))
        let serialized = try String(decoding: JSONEncoder().encode(record), as: UTF8.self)
        XCTAssertFalse(serialized.contains("mint"))
        XCTAssertFalse(serialized.contains("schemaVersion"))
    }
}
