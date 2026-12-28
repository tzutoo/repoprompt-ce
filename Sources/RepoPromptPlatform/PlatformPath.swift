import Foundation
import SystemPackage

public enum PlatformOS: String, Sendable, Equatable {
    case macOS
    case linux
    case windows

    public static var current: PlatformOS {
        #if os(macOS)
            .macOS
        #elseif os(Linux)
            .linux
        #elseif os(Windows)
            .windows
        #else
            .linux
        #endif
    }
}

public enum PlatformIPCEndpoint: Hashable, Sendable {
    case unixSocket(URL)
    case windowsNamedPipe(String)

    public var displayString: String {
        switch self {
        case let .unixSocket(url):
            PlatformPath.fileSystemPath(from: url)
        case let .windowsNamedPipe(name):
            name
        }
    }
}

public enum PlatformPath {
    /// Returns the OS-native filesystem path for a file URL, avoiding Windows's
    /// `URL.path` leading-slash quirk (`"/C:/..."`).
    @inline(__always)
    public static func fileSystemPath(from url: URL) -> String {
        url.withUnsafeFileSystemRepresentation { pointer in
            guard let pointer else { return url.path }
            return String(cString: pointer)
        }
    }

    public static func isAbsoluteNativePath(_ path: String) -> Bool {
        if FilePath(path).isAbsolute { return true }
        #if os(Windows)
            // Foundation's `URL.path` on Windows carries a leading slash
            // before the drive (`"/C:/..."`), which FilePath reports as
            // rooted-but-not-absolute. Accept that quirk form so callers fed
            // from `URL.path` classify it as absolute, as intended.
            let scalars = Array(path.unicodeScalars.prefix(3))
            guard scalars.count == 3, scalars[0] == "/", scalars[2] == ":" else { return false }
            let drive = scalars[1].value
            return (65 ... 90) ~= drive || (97 ... 122) ~= drive
        #else
            return false
        #endif
    }

    public static func isFilesystemRoot(_ url: URL) -> Bool {
        let fp = FilePath(fileSystemPath(from: url))
        return fp.isAbsolute && fp.removingLastComponent() == fp
    }

    /// Normalizes a Windows drive prefix (`c:\repo` -> `C:\repo`) while preserving POSIX paths verbatim.
    public static func normalizeDriveLetter(_ path: String) -> String {
        #if os(Windows)
            guard path.count >= 2 else { return path }
            let bytes = Array(path.utf8)
            if bytes[1] == 0x3A, bytes[0] >= 0x61, bytes[0] <= 0x7A {
                var updated = bytes
                updated[0] -= 32
                return String(decoding: updated, as: UTF8.self)
            }
            return path
        #else
            return path
        #endif
    }
}

public enum PlatformEnvironment {
    public static var pathSeparator: Character {
        #if os(Windows)
            ";"
        #else
            ":"
        #endif
    }

    public static func executableExtensions(environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        #if os(Windows)
            let raw = environment["PATHEXT"] ?? ".COM;.EXE;.BAT;.CMD"
            let parsed = raw
                .split(separator: ";", omittingEmptySubsequences: true)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
            return parsed.isEmpty ? [".exe", ".cmd", ".bat", ".com"] : parsed
        #else
            return [""]
        #endif
    }

    public static func splitPathVariable(_ value: String) -> [String] {
        value
            .split(separator: pathSeparator, omittingEmptySubsequences: true)
            .map(String.init)
    }

    public static func homeDirectoryURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        #if os(Windows)
            if let profile = environment["USERPROFILE"], !profile.isEmpty {
                return URL(fileURLWithPath: profile, isDirectory: true)
            }
            if let drive = environment["HOMEDRIVE"], let path = environment["HOMEPATH"], !drive.isEmpty, !path.isEmpty {
                return URL(fileURLWithPath: drive + path, isDirectory: true)
            }
        #endif
        if let home = environment["HOME"], !home.isEmpty {
            return URL(fileURLWithPath: home, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }
}

/// OS-native application profile directories matching macOS Application Support,
/// Linux XDG Base Directory Specification, and Windows `%LOCALAPPDATA%`.
public struct PlatformProfileDirectories: Sendable, Equatable {
    public let dataRoot: URL
    public let settingsRoot: URL
    public let cacheRoot: URL
    public let stateRoot: URL
    public let temporaryRoot: URL

    public static func resolve(
        isDebug: Bool,
        homeDirectory: URL? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> PlatformProfileDirectories {
        let environmentHome = PlatformEnvironment.homeDirectoryURL(environment: environment)
        let home = homeDirectory ?? environmentHome
        // An explicitly injected home that differs from the environment's
        // home is a fixture override: deriving profile roots from the real
        // environment (LOCALAPPDATA/XDG_*) would silently escape the
        // fixture and operate on the real profile.
        let homeIsExplicitOverride = homeDirectory.map {
            $0.standardizedFileURL.path != environmentHome.standardizedFileURL.path
        } ?? false
        #if os(macOS)
            let folderName = isDebug ? "RepoPrompt CE Debug" : "RepoPrompt CE"
            let appSupport = home
                .appendingPathComponent("Library/Application Support", isDirectory: true)
                .appendingPathComponent(folderName, isDirectory: true)
            let tempRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("RepoPrompt CE", isDirectory: true)
            return PlatformProfileDirectories(
                dataRoot: appSupport,
                settingsRoot: appSupport.appendingPathComponent("Settings", isDirectory: true),
                cacheRoot: appSupport.appendingPathComponent("CodeMapCache", isDirectory: true),
                stateRoot: appSupport,
                temporaryRoot: tempRoot
            )
        #elseif os(Linux)
            let slug = isDebug ? "repoprompt-ce-debug" : "repoprompt-ce"
            let environmentDir: (String) -> URL? = { homeIsExplicitOverride ? nil : nonEmptyDir(environment[$0]) }
            let xdgData = environmentDir("XDG_DATA_HOME") ?? home.appendingPathComponent(".local/share", isDirectory: true)
            let xdgConfig = environmentDir("XDG_CONFIG_HOME") ?? home.appendingPathComponent(".config", isDirectory: true)
            let xdgCache = environmentDir("XDG_CACHE_HOME") ?? home.appendingPathComponent(".cache", isDirectory: true)
            let xdgState = environmentDir("XDG_STATE_HOME") ?? home.appendingPathComponent(".local/state", isDirectory: true)
            let runtimeBase = environmentDir("XDG_RUNTIME_DIR") ?? URL(fileURLWithPath: "/tmp", isDirectory: true)
            return PlatformProfileDirectories(
                dataRoot: xdgData.appendingPathComponent(slug, isDirectory: true),
                settingsRoot: xdgConfig.appendingPathComponent(slug, isDirectory: true),
                cacheRoot: xdgCache.appendingPathComponent(slug, isDirectory: true),
                stateRoot: xdgState.appendingPathComponent(slug, isDirectory: true),
                temporaryRoot: runtimeBase.appendingPathComponent(slug + "-tmp", isDirectory: true)
            )
        #elseif os(Windows)
            let folderName = isDebug ? "RepoPrompt CE Debug" : "RepoPrompt CE"
            let localAppData = (homeIsExplicitOverride ? nil : nonEmptyDir(environment["LOCALAPPDATA"]))
                ?? home.appendingPathComponent("AppData/Local", isDirectory: true)
            let root = localAppData.appendingPathComponent(folderName, isDirectory: true)
            let tempBase = nonEmptyDir(environment["TEMP"]) ?? nonEmptyDir(environment["TMP"]) ?? FileManager.default.temporaryDirectory
            return PlatformProfileDirectories(
                dataRoot: root,
                settingsRoot: root.appendingPathComponent("Settings", isDirectory: true),
                cacheRoot: root.appendingPathComponent("Cache", isDirectory: true),
                stateRoot: root,
                temporaryRoot: tempBase.appendingPathComponent("RepoPrompt CE", isDirectory: true)
            )
        #else
            let slug = isDebug ? "repoprompt-ce-debug" : "repoprompt-ce"
            let root = home.appendingPathComponent(".local/share", isDirectory: true).appendingPathComponent(slug, isDirectory: true)
            return PlatformProfileDirectories(
                dataRoot: root,
                settingsRoot: root.appendingPathComponent("Settings", isDirectory: true),
                cacheRoot: root.appendingPathComponent("Cache", isDirectory: true),
                stateRoot: root,
                temporaryRoot: FileManager.default.temporaryDirectory.appendingPathComponent(slug, isDirectory: true)
            )
        #endif
    }

    private static func nonEmptyDir(_ raw: String?) -> URL? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: trimmed, isDirectory: true)
    }
}

public enum PlatformString {
    /// Deterministic natural comparison (case-insensitive ASCII + embedded integer segments)
    /// replacing Apple-specific `localizedStandardCompare` with identical ordering across OSes.
    public static func naturalCompare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        var i = 0
        var j = 0

        while i < a.count, j < b.count {
            let ca = a[i]
            let cb = b[j]
            let aDigit = ca >= 0x30 && ca <= 0x39
            let bDigit = cb >= 0x30 && cb <= 0x39

            if aDigit, bDigit {
                var ia = i
                var ib = j
                while ia < a.count, a[ia] == 0x30 {
                    ia += 1
                }
                while ib < b.count, b[ib] == 0x30 {
                    ib += 1
                }
                var ea = ia
                var eb = ib
                while ea < a.count, a[ea] >= 0x30, a[ea] <= 0x39 {
                    ea += 1
                }
                while eb < b.count, b[eb] >= 0x30, b[eb] <= 0x39 {
                    eb += 1
                }

                let lenA = ea - ia
                let lenB = eb - ib
                if lenA != lenB {
                    return lenA < lenB ? .orderedAscending : .orderedDescending
                }
                for offset in 0 ..< lenA where a[ia + offset] != b[ib + offset] {
                    return a[ia + offset] < b[ib + offset] ? .orderedAscending : .orderedDescending
                }
                // Tie-break equal numeric values by raw digit length (fewer leading zeros first).
                let rawLenA = ea - i
                let rawLenB = eb - j
                if rawLenA != rawLenB {
                    return rawLenA < rawLenB ? .orderedAscending : .orderedDescending
                }
                i = ea
                j = eb
            } else {
                let la = (ca >= 0x41 && ca <= 0x5A) ? (ca + 32) : ca
                let lb = (cb >= 0x41 && cb <= 0x5A) ? (cb + 32) : cb
                if la != lb {
                    return la < lb ? .orderedAscending : .orderedDescending
                }
                i += 1
                j += 1
            }
        }

        if i < a.count { return .orderedDescending }
        if j < b.count { return .orderedAscending }
        if lhs == rhs { return .orderedSame }
        return lhs < rhs ? .orderedAscending : .orderedDescending
    }
}
