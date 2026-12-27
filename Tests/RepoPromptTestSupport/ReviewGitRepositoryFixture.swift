#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(ucrt)
    import ucrt
#endif
import Foundation

/// Write all bytes to `fd` via C `write` (free-function scope avoids the
/// fixture class's own `write` method shadowing the C symbol).
private func fixtureWriteAll(_ fd: Int32, _ bytes: [UInt8]) -> Bool {
    var offset = 0
    while offset < bytes.count {
        let written = bytes.withUnsafeBufferPointer { buffer -> Int in
            #if os(Windows)
                // ucrt write() takes UInt32 counts, unlike Darwin/Glibc size_t.
                return Int(write(fd, buffer.baseAddress! + offset, UInt32(bytes.count - offset)))
            #else
                return write(fd, buffer.baseAddress! + offset, bytes.count - offset)
            #endif
        }
        guard written > 0 else { return false }
        offset += written
    }
    return true
}

public final class ReviewGitRepositoryFixture: Sendable {
    public let sandbox: URL

    public init(
        name: String = "ReviewGitRepositoryFixture",
        parentDirectory: URL? = nil
    ) throws {
        let parent = (parentDirectory ?? FileManager.default.temporaryDirectory).standardizedFileURL
        sandbox = parent
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
            .standardizedFileURL
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
    }

    deinit {
        cleanup()
    }

    public func cleanup() {
        guard FileManager.default.fileExists(atPath: sandbox.path) else { return }
        try? FileManager.default.removeItem(at: sandbox)
    }

    public func makeRepository(named name: String, files: [String: String]) throws -> URL {
        let root = sandbox.appendingPathComponent(name, isDirectory: true).standardizedFileURL
        try initializeRepository(at: root)
        for (path, contents) in files {
            try write(contents, to: path, at: root)
        }
        _ = try runGit(["add", "-A"], at: root)
        try commit("Initial commit", at: root)
        return root
    }

    public func initializeRepository(at root: URL, separateGitDirectory: URL? = nil) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var arguments = ["init"]
        if let separateGitDirectory {
            arguments.append("--separate-git-dir=\(separateGitDirectory.path)")
        }
        arguments.append(root.path)
        _ = try runGit(arguments, at: sandbox)
        _ = try runGit(["config", "user.name", "RepoPrompt Test"], at: root)
        _ = try runGit(["config", "user.email", "repoprompt@example.test"], at: root)
        _ = try runGit(["config", "commit.gpgSign", "false"], at: root)
        _ = try runGit(["config", "core.autocrlf", "false"], at: root)
        _ = try runGit(["checkout", "-b", "main"], at: root)
    }

    public func write(_ contents: String, to relativePath: String, at root: URL) throws {
        // Join and write by raw path string through C open/write: every
        // Foundation path API (URL components, NSString writes) on Windows
        // corelibs rewrites leading-space components and loses the space.
        let separator = root.path.hasSuffix("/") || root.path.hasSuffix("\\") ? "" : "/"
        let fullPath = root.path + separator + relativePath
        Self.diagProbe("write enter \(fullPath)")
        if let lastSeparator = fullPath.lastIndex(where: { $0 == "/" || $0 == "\\" }) {
            try FileManager.default.createDirectory(
                atPath: String(fullPath[..<lastSeparator]),
                withIntermediateDirectories: true
            )
        }
        Self.diagProbe("write mkdir done \(fullPath)")
        let bytes = Array(contents.utf8)
        #if os(Windows)
            // DIAG-4 temporary discrimination experiment (revert with probes):
            // bracket a 2-arg ucrt open, then create via non-variadic
            // _sopen_s. The plain variadic open() call above died here.
            Self.diagProbe("write pre-open2arg")
            let probeFD = open(fullPath, O_RDONLY)
            Self.diagProbe("write open2arg done fd=\(probeFD)")
            if probeFD >= 0 { close(probeFD) }
            var fd: Int32 = -1
            let sopenResult = _sopen_s(&fd, fullPath, O_WRONLY | O_CREAT | O_TRUNC, _SH_DENYNO, _S_IREAD | _S_IWRITE)
            Self.diagProbe("write sopen done fd=\(fd) r=\(sopenResult)")
        #else
            let fd = open(fullPath, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        #endif
        Self.diagProbe("write open done fd=\(fd) errno=\(errno)")
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [
                NSFilePathErrorKey: fullPath
            ])
        }
        defer { close(fd) }
        let writeOK = fixtureWriteAll(fd, bytes)
        Self.diagProbe("write fixtureWriteAll done ok=\(writeOK) bytes=\(bytes.count)")
        guard writeOK else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [
                NSFilePathErrorKey: fullPath
            ])
        }
    }

    public func stage(_ relativePath: String, at root: URL) throws {
        _ = try runGit(["add", "--", relativePath], at: root)
    }

    public func commit(_ message: String, at root: URL) throws {
        _ = try runGit(["commit", "-m", message], at: root)
    }

    public func headBlobOID(for relativePath: String, at root: URL) throws -> String {
        try runGit(["rev-parse", "--verify", "HEAD:\(relativePath)"], at: root)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    /// Platform git executable for direct `Process` launches (arguments must
    /// not include a leading "git").
    public static func gitExecutableURL() -> URL {
        #if os(Windows)
            return windowsGitExecutableURL()
        #else
            return URL(fileURLWithPath: "/usr/bin/git")
        #endif
    }

    #if os(Windows)
        private static func windowsGitExecutableURL() -> URL {
            let fileManager = FileManager.default
            var candidates: [String] = []
            if let path = ProcessInfo.processInfo.environment["PATH"] {
                candidates += path.split(separator: ";").map { "\($0)\\git.exe" }
            }
            for key in ["ProgramFiles", "ProgramFiles(x86)"] {
                if let base = ProcessInfo.processInfo.environment[key] {
                    candidates.append("\(base)\\Git\\cmd\\git.exe")
                }
            }
            if let localAppData = ProcessInfo.processInfo.environment["LOCALAPPDATA"] {
                candidates.append("\(localAppData)\\Programs\\Git\\cmd\\git.exe")
            }
            for candidate in candidates where fileManager.isExecutableFile(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
            return URL(fileURLWithPath: "git.exe")
        }
    #endif

    /// Temporary diagnostics (RPCE_DIAG_PROBES=1): appends to
    /// $RPCE_DIAG_LOG. Remove with the probe set once the Windows
    /// poll-loop bundle death is root-caused.
    static func diagProbe(_ message: String) {
        guard ProcessInfo.processInfo.environment["RPCE_DIAG_PROBES"] != nil else { return }
        let path = ProcessInfo.processInfo.environment["RPCE_DIAG_LOG"] ?? "rpce-probes.log"
        let line = "[rpce-probe] fixture \(message)\n"
        if let handle = try? FileHandle(forWritingTo: URL(fileURLWithPath: path)) {
            _ = try? handle.seekToEnd()
            _ = try? handle.write(contentsOf: Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: URL(fileURLWithPath: path))
        }
    }

    @discardableResult
    public func runGit(_ arguments: [String], at root: URL) throws -> String {
        Self.diagProbe("runGit enter \(arguments.joined(separator: " ")) at=\(root.path)")
        let process = Process()
        let standardOutput = Pipe()
        let standardError = Pipe()
        #if os(Windows)
            process.executableURL = Self.windowsGitExecutableURL()
            process.arguments = arguments
        #else
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["git"] + arguments
        #endif
        process.currentDirectoryURL = root
        process.standardOutput = standardOutput
        process.standardError = standardError
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["HOME"] = sandbox.path
        environment["LC_ALL"] = "C"
        process.environment = environment
        try process.run()
        Self.diagProbe("runGit launched pid=\(process.processIdentifier)")
        process.waitUntilExit()
        Self.diagProbe("runGit exited status=\(process.terminationStatus)")
        let output = standardOutput.fileHandleForReading.readDataToEndOfFile()
        let error = standardError.fileHandleForReading.readDataToEndOfFile()
        Self.diagProbe("runGit drained out=\(output.count) err=\(error.count)")
        guard process.terminationStatus == 0 else {
            throw NSError(
                domain: "ReviewGitRepositoryFixture.git",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: String(decoding: error, as: UTF8.self)]
            )
        }
        return String(decoding: output, as: UTF8.self)
    }
}
