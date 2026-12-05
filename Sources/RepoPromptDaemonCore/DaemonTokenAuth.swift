import Foundation
import RepoPromptPlatform

public enum DaemonTokenAuthError: Error, Equatable, Sendable {
    case emptyToken
    case tokenTooLong(Int)
    case stdinReadFailed
    case fileWriteFailed(String)
}

/// Manages the per-launch 256-bit bearer token used to authenticate local desktop
/// and CLI control connections to `RepoPromptDaemonHost`.
///
/// Security contract:
/// - Tokens are NEVER accepted via command-line arguments (which leak via `/proc/<pid>/cmdline`
///   and WMI process listings).
/// - Parent launchers (`Apps/RepoPromptDesktop`, CLI scripts) pass a launch token over an
///   inherited stdin pipe (`--ipc-token-stdin`), or the daemon generates a fresh 256-bit token
///   and persists it to an owner-only file (`daemon-session.token`, `0600` on POSIX).
/// - All token verifications use constant-time comparison (`PlatformCrypto.constantTimeEquals`).
public struct DaemonLaunchToken: Sendable, Equatable {
    public static let minimumUTF8Bytes = 16
    public static let maximumUTF8Bytes = 256

    public let rawValue: String

    public init(rawValue: String) throws {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DaemonTokenAuthError.emptyToken
        }
        guard trimmed.utf8.count <= Self.maximumUTF8Bytes else {
            throw DaemonTokenAuthError.tokenTooLong(trimmed.utf8.count)
        }
        self.rawValue = trimmed
    }

    public static func generate() throws -> DaemonLaunchToken {
        let hex = try PlatformCrypto.randomHexToken(byteCount: 32)
        return try DaemonLaunchToken(rawValue: hex)
    }

    public static func readFromStandardInput(
        fileHandle: FileHandle = .standardInput
    ) throws -> DaemonLaunchToken {
        guard let data = try? fileHandle.readToEnd(),
              let text = String(data: data, encoding: .utf8)
        else {
            throw DaemonTokenAuthError.stdinReadFailed
        }
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return try DaemonLaunchToken(rawValue: firstLine)
    }

    public func matches(_ candidate: String?) -> Bool {
        guard let candidate, !candidate.isEmpty else { return false }
        return PlatformCrypto.constantTimeEquals(rawValue, candidate)
    }
}

public final class DaemonTokenFileStore: @unchecked Sendable {
    public let tokenFileURL: URL
    public let token: DaemonLaunchToken

    public init(tokenFileURL: URL, token: DaemonLaunchToken) {
        self.tokenFileURL = tokenFileURL
        self.token = token
    }

    public static func defaultTokenFileURL(
        isDebug: Bool,
        profile: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        let dirs = PlatformProfileDirectories.resolve(isDebug: isDebug, environment: environment)
        let sanitized = profile?.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = (sanitized?.isEmpty == false) ? "-\(sanitized!)" : ""
        return dirs.stateRoot.appendingPathComponent("daemon-session\(suffix).token", isDirectory: false)
    }

    public func write() throws {
        let parent = tokenFileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: parent,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let tempURL = parent.appendingPathComponent(".\(tokenFileURL.lastPathComponent).\(UUID().uuidString).tmp")
        let payload = Data((token.rawValue + "\n").utf8)
        do {
            try payload.write(to: tempURL, options: .atomic)
            #if !os(Windows)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)
            #endif
            try PlatformFileIO.atomicRename(from: tempURL, to: tokenFileURL)
            #if !os(Windows)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenFileURL.path)
            #endif
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw DaemonTokenAuthError.fileWriteFailed(error.localizedDescription)
        }
    }

    public static func read(from url: URL) throws -> DaemonLaunchToken {
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else {
            throw DaemonTokenAuthError.emptyToken
        }
        return try DaemonLaunchToken(rawValue: text)
    }

    public func remove() {
        try? FileManager.default.removeItem(at: tokenFileURL)
    }
}
