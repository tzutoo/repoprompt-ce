import Foundation

/// Temporary diag-lane probe: appends each started test to `$RPCE_DIAG_LOG`
/// so a hanging suite still reveals its last-started test after the runner
/// kills the bundle. Inert unless both env vars are set.
enum DiagTestStartProbe {
    static func record(suite: String, test: String) {
        let environment = ProcessInfo.processInfo.environment
        guard environment["RPCE_DIAG_PROBES"] == "1",
              let logPath = environment["RPCE_DIAG_LOG"]
        else { return }
        if !FileManager.default.fileExists(atPath: logPath) {
            FileManager.default.createFile(atPath: logPath, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: URL(fileURLWithPath: logPath)) else { return }
        defer { try? handle.close() }
        handle.seekToEndOfFile()
        handle.write(Data("[diag-test-start] \(suite).\(test)\n".utf8))
    }
}
