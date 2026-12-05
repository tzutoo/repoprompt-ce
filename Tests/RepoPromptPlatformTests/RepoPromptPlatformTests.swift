import Foundation
import RepoPromptC
import RepoPromptPlatform
import XCTest

final class RepoPromptPlatformTests: XCTestCase {
    func testSHA256AndHMACMatchStandardVectors() throws {
        // Empty string SHA-256
        XCTAssertEqual(
            PlatformCrypto.sha256Hex(Data()),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        // RFC 4231 Test Case 2: key = "Jefe", data = "what do ya want for nothing?"
        let mac = PlatformCrypto.hmacSHA256(
            key: Data("Jefe".utf8),
            message: Data("what do ya want for nothing?".utf8)
        )
        let macHex = mac.map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(macHex, "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")

        let token = try PlatformCrypto.randomHexToken(byteCount: 16)
        XCTAssertEqual(token.count, 32)
        XCTAssertNotEqual(token, try PlatformCrypto.randomHexToken(byteCount: 16))
    }

    func testLockedStateAndMonotonicClock() {
        let locked = PlatformLockedState(initialState: 0)
        locked.withLock { $0 += 42 }
        XCTAssertEqual(locked.withLock { $0 }, 42)
        XCTAssertEqual(locked.withLockIfAvailable { $0 }, 42)

        let t0 = PlatformClock.monotonicSeconds()
        let t1 = PlatformClock.monotonicSeconds()
        XCTAssertGreaterThanOrEqual(t1, t0)
    }

    func testJSONBoolDisambiguationDoesNotConfuseBooleansAndNumbers() throws {
        let raw = Data(#"{"flagTrue":true,"flagFalse":false,"zero":0,"one":1,"pi":3.14}"#.utf8)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])

        XCTAssertEqual(try PlatformJSON.boolValue(XCTUnwrap(object["flagTrue"])), true)
        XCTAssertEqual(try PlatformJSON.boolValue(XCTUnwrap(object["flagFalse"])), false)
        XCTAssertNil(try PlatformJSON.boolValue(XCTUnwrap(object["zero"])))
        XCTAssertNil(try PlatformJSON.boolValue(XCTUnwrap(object["one"])))

        XCTAssertNil(try PlatformJSON.integerValue(XCTUnwrap(object["flagTrue"])))
        XCTAssertNil(try PlatformJSON.integerValue(XCTUnwrap(object["flagFalse"])))
        XCTAssertEqual(try PlatformJSON.integerValue(XCTUnwrap(object["zero"])), 0)
        XCTAssertEqual(try PlatformJSON.integerValue(XCTUnwrap(object["one"])), 1)
        XCTAssertNil(try PlatformJSON.doubleValue(XCTUnwrap(object["flagTrue"])))
        XCTAssertEqual(try XCTUnwrap(try PlatformJSON.doubleValue(XCTUnwrap(object["pi"]))), 3.14, accuracy: 1e-9)
    }

    func testNaturalCompareOrdersNumericSegmentsDeterministically() {
        let unsorted = ["file10.swift", "file2.swift", "file1.swift", "File02.swift", "file20.swift"]
        let sorted = unsorted.sorted { PlatformString.naturalCompare($0, $1) == .orderedAscending }
        XCTAssertEqual(sorted, ["file1.swift", "file2.swift", "File02.swift", "file10.swift", "file20.swift"])
    }

    func testFileIOAtomicRenameLockDowngradeAndSpace() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rpce-platform-tests-\(UUID().uuidString)", isDirectory: true)
        try PlatformFileIO.createPrivateDirectory(at: tempDir)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let src = tempDir.appendingPathComponent("source.tmp")
        let dst = tempDir.appendingPathComponent("target.json")
        try Data("v1".utf8).write(to: dst)
        try Data("v2".utf8).write(to: src)
        try PlatformFileIO.atomicRename(from: src, to: dst)
        XCTAssertEqual(try Data(contentsOf: dst), Data("v2".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: PlatformPath.fileSystemPath(from: src)))

        let avail = try PlatformFileIO.availableBytes(at: tempDir)
        XCTAssertGreaterThan(avail, 0)

        // Advisory lock + downgrade round-trip on POSIX fd
        #if !os(Windows)
            let lockURL = tempDir.appendingPathComponent("state.lock")
            let fd = PlatformPath.fileSystemPath(from: lockURL).withCString { open($0, O_CREAT | O_RDWR, 0o600) }
            XCTAssertGreaterThanOrEqual(fd, 0)
            defer { close(fd) }
            let handle = rpce_file_handle_t(raw: Int(fd))
            try PlatformFileIO.lock(handle: handle, exclusive: true, nonBlocking: true)
            try PlatformFileIO.downgradeLockToShared(handle: handle, nonBlocking: true)
            try PlatformFileIO.unlock(handle: handle)
        #endif
    }

    func testPlatformUTTypeClassification() {
        XCTAssertEqual(PlatformUTType.fromFileExtension("PNG"), .png)
        XCTAssertEqual(PlatformUTType.fromFileExtension("jpeg"), .jpeg)
        XCTAssertEqual(PlatformUTType.fromMagicBytes(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])), .png)
        XCTAssertEqual(PlatformUTType.fromMagicBytes(Data([0xFF, 0xD8, 0xFF, 0xE0])), .jpeg)
        XCTAssertEqual(PlatformUTType.fromMagicBytes(Data("%PDF-1.7".utf8)), .pdf)
        XCTAssertTrue(PlatformUTType.webp.isImage)
        XCTAssertFalse(PlatformUTType.pdf.isImage)
    }

    func testEventBroadcasterDeliversToMultipleSubscribers() async {
        let broadcaster = PlatformEventBroadcaster<Int>()
        let streamA = broadcaster.stream()
        let streamB = broadcaster.stream()

        broadcaster.send(10)
        broadcaster.send(20)
        broadcaster.finish()

        var gotA: [Int] = []
        for await value in streamA {
            gotA.append(value)
        }
        var gotB: [Int] = []
        for await value in streamB {
            gotB.append(value)
        }

        XCTAssertEqual(gotA, [10, 20])
        XCTAssertEqual(gotB, [10, 20])
    }

    func testHostMetricsAndDebugFlags() {
        let memory = PlatformHostMetrics.memorySnapshot()
        XCTAssertNotNil(memory)
        XCTAssertGreaterThan(memory?.totalBytes ?? 0, 0)
        XCTAssertGreaterThan(PlatformHostMetrics.openHandleCount() ?? 0, 0)
        XCTAssertEqual(PlatformHostMetrics.configureStdioBinaryMode(), 0)
        XCTAssertTrue(PlatformDebugFlags.bool(environmentKey: "RPCE_TEST_FLAG", environment: ["RPCE_TEST_FLAG": "true"]))
        XCTAssertFalse(PlatformDebugFlags.bool(environmentKey: "RPCE_TEST_FLAG", environment: ["RPCE_TEST_FLAG": "0"]))
    }

    func testUnicodeBidiTableWithoutICU() {
        XCTAssertEqual(rpce_bidi_first_strong_class(UInt32(UnicodeScalar("A").value)), .leftToRight)
        XCTAssertEqual(rpce_bidi_first_strong_class(UInt32(UnicodeScalar("z").value)), .leftToRight)
        XCTAssertEqual(rpce_bidi_first_strong_class(0x05D0), .rightToLeft) // Hebrew Alef
        XCTAssertEqual(rpce_bidi_first_strong_class(0x0627), .rightToLeft) // Arabic Alef
        XCTAssertEqual(rpce_bidi_first_strong_class(0x2066), .isolateInitiator) // LRI
        XCTAssertEqual(rpce_bidi_first_strong_class(0x2067), .isolateInitiator) // RLI
        XCTAssertEqual(rpce_bidi_first_strong_class(0x2068), .isolateInitiator) // FSI
        XCTAssertEqual(rpce_bidi_first_strong_class(0x2069), .popDirectionalIsolate) // PDI
        XCTAssertEqual(rpce_bidi_first_strong_class(0x000A), .paragraphSeparator) // LF
        XCTAssertEqual(rpce_bidi_first_strong_class(0x2029), .paragraphSeparator) // Paragraph Separator
        XCTAssertEqual(rpce_bidi_first_strong_class(UInt32(UnicodeScalar(" ").value)), .other)
        XCTAssertEqual(rpce_bidi_first_strong_class(0x110000), .other) // Out of range
    }
}
