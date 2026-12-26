import Foundation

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
        // Join and write by raw path string: URL/NSString path APIs on
        // Windows corelibs rewrite leading-space components (parent
        // computation and atomic-write temp paths included), losing the
        // space. String surgery plus a non-atomic write preserves names
        // exactly on every platform.
        let separator = root.path.hasSuffix("/") || root.path.hasSuffix("\\") ? "" : "/"
        let fullPath = root.path + separator + relativePath
        if let lastSeparator = fullPath.lastIndex(where: { $0 == "/" || $0 == "\\" }) {
            try FileManager.default.createDirectory(
                atPath: String(fullPath[..<lastSeparator]),
                withIntermediateDirectories: true
            )
        }
        try contents.write(toFile: fullPath, atomically: false, encoding: .utf8)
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

    @discardableResult
    public func runGit(_ arguments: [String], at root: URL) throws -> String {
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
        process.waitUntilExit()
        let output = standardOutput.fileHandleForReading.readDataToEndOfFile()
        let error = standardError.fileHandleForReading.readDataToEndOfFile()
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
