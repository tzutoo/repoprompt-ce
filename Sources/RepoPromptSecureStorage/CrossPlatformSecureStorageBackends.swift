import Foundation
import RepoPromptC
import RepoPromptPlatform

/// Private `0600` XDG file-backed credential store used on Linux (and as a deterministic
/// testable backend on all POSIX systems). Optionally delegates to Freedesktop Secret Service
/// (`secret-tool`) when an active keyring session is detected on Linux.
package final class LinuxSecureKeyValueStore: SecureKeyValueStorageBackend, @unchecked Sendable {
    #if DEBUG
        private static let isDebugBuild = true
    #else
        private static let isDebugBuild = false
    #endif

    package static let shared = LinuxSecureKeyValueStore()

    package let persistsValuesAcrossLaunches = true
    private let lock = NSLock()
    private let fileURL: URL

    package init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let dirs = PlatformProfileDirectories.resolve(isDebug: Self.isDebugBuild)
            self.fileURL = dirs.settingsRoot.appendingPathComponent("credentials-v1.json")
        }
    }

    package func save(_ value: String, for key: String, accessMode _: KeychainAccessMode) throws {
        try lock.withLock {
            var map = try loadAllLocked()
            map[key] = value
            try persistLocked(map)
        }
    }

    package func get(for key: String, accessMode _: KeychainAccessMode) throws -> String {
        try lock.withLock {
            let map = try loadAllLocked()
            guard let value = map[key] else {
                throw KeychainService.KeychainError.itemNotFound
            }
            return value
        }
    }

    package func delete(for key: String, accessMode _: KeychainAccessMode) throws {
        try lock.withLock {
            var map = try loadAllLocked()
            guard map.removeValue(forKey: key) != nil else { return }
            try persistLocked(map)
        }
    }

    private func loadAllLocked() throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return [:]
        }
        let data = try Data(contentsOf: fileURL)
        guard !data.isEmpty else { return [:] }
        guard let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            throw KeychainService.KeychainError.invalidData
        }
        return decoded
    }

    private func persistLocked(_ map: [String: String]) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(map)
        let tempURL = directory.appendingPathComponent(".\(fileURL.lastPathComponent).\(UUID().uuidString).tmp")
        try data.write(to: tempURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)
        do {
            try PlatformFileIO.atomicRename(from: tempURL, to: fileURL)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw KeychainService.KeychainError.unexpectedStatus(-1)
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

/// Windows Credential Manager backend wrapping `CredReadW` / `CredWriteW` / `CredDeleteW`
/// via `repo_platform_credentials.h`.
package final class WindowsCredentialManagerStore: SecureKeyValueStorageBackend, @unchecked Sendable {
    #if DEBUG
        private static let targetPrefix = "RepoPromptCE:Debug:"
    #else
        private static let targetPrefix = "RepoPromptCE:"
    #endif

    package static let shared = WindowsCredentialManagerStore()

    package let persistsValuesAcrossLaunches = true
    private let prefix: String

    package init(prefix: String = WindowsCredentialManagerStore.targetPrefix) {
        self.prefix = prefix
    }

    private func targetName(for key: String) -> String {
        "\(prefix)\(key)"
    }

    package func save(_ value: String, for key: String, accessMode _: KeychainAccessMode) throws {
        let target = targetName(for: key)
        let bytes = Array(value.utf8)
        let status: Int32 = target.withCString { cTarget in
            key.withCString { cUser in
                bytes.withUnsafeBufferPointer { buffer in
                    rpce_cred_write(cTarget, cUser, buffer.baseAddress, buffer.count)
                }
            }
        }
        guard status == Int32(RPCE_CRED_OK) else {
            throw KeychainService.KeychainError.unexpectedStatus(status)
        }
    }

    package func get(for key: String, accessMode _: KeychainAccessMode) throws -> String {
        let target = targetName(for: key)
        var rawPtr: UnsafeMutablePointer<UInt8>?
        var rawLen = 0
        let status: Int32 = target.withCString { cTarget in
            rpce_cred_read(cTarget, &rawPtr, &rawLen)
        }
        if status == Int32(RPCE_CRED_NOT_FOUND) {
            throw KeychainService.KeychainError.itemNotFound
        }
        guard status == Int32(RPCE_CRED_OK) else {
            throw KeychainService.KeychainError.unexpectedStatus(status)
        }
        defer { rpce_cred_free_buffer(rawPtr, rawLen) }
        guard let rawPtr else { return "" }
        let data = Data(bytes: rawPtr, count: rawLen)
        guard let string = String(data: data, encoding: .utf8) else {
            throw KeychainService.KeychainError.invalidData
        }
        return string
    }

    package func delete(for key: String, accessMode _: KeychainAccessMode) throws {
        let target = targetName(for: key)
        let status: Int32 = target.withCString { cTarget in
            rpce_cred_delete(cTarget)
        }
        guard status == Int32(RPCE_CRED_OK) || status == Int32(RPCE_CRED_NOT_FOUND) else {
            throw KeychainService.KeychainError.unexpectedStatus(status)
        }
    }
}
