#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif
import Foundation

package struct ExecutableFileIdentity: Equatable {
    package let canonicalPath: String
    package let device: UInt64
    package let inode: UInt64
    package let size: Int64
    package let modificationSeconds: Int64
    package let modificationNanoseconds: Int64
    package let statusChangeSeconds: Int64
    package let statusChangeNanoseconds: Int64

    #if !os(Windows)
        private static func realpathString(_ path: String) -> String? {
            path.withCString { cPath in
                guard let resolved = realpath(cPath, nil) else { return nil }
                defer { free(resolved) }
                return String(cString: resolved)
            }
        }
    #endif

    private static func isAbsolutePath(_ path: String) -> Bool {
        #if os(Windows)
            let characters = Array(path)
            if characters.first == "\\" || characters.first == "/" { return true }
            return characters.count >= 3 && characters[1] == ":" && (characters[2] == "\\" || characters[2] == "/")
        #else
            return path.hasPrefix("/")
        #endif
    }

    package static func capture(atPath rawPath: String) throws -> ExecutableFileIdentity {
        guard isAbsolutePath(rawPath) else {
            throw ExecutableFileIdentityError.pathMustBeAbsolute(rawPath)
        }

        #if os(Windows)
            return try captureWindows(atPath: rawPath)
        #else
        guard let canonicalPath = realpathString(rawPath) else {
            throw ExecutableFileIdentityError.unavailable((rawPath as NSString).standardizingPath)
        }
        var info = stat()
        guard stat(canonicalPath, &info) == 0 else {
            throw ExecutableFileIdentityError.unavailable(canonicalPath)
        }
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw ExecutableFileIdentityError.notRegularFile(canonicalPath)
        }
        guard access(canonicalPath, X_OK) == 0 else {
            throw ExecutableFileIdentityError.notExecutable(canonicalPath)
        }

        #if canImport(Darwin)
            let modSec = Int64(info.st_mtimespec.tv_sec)
            let modNsec = Int64(info.st_mtimespec.tv_nsec)
            let ctimeSec = Int64(info.st_ctimespec.tv_sec)
            let ctimeNsec = Int64(info.st_ctimespec.tv_nsec)
        #else
            let modSec = Int64(info.st_mtim.tv_sec)
            let modNsec = Int64(info.st_mtim.tv_nsec)
            let ctimeSec = Int64(info.st_ctim.tv_sec)
            let ctimeNsec = Int64(info.st_ctim.tv_nsec)
        #endif

        return ExecutableFileIdentity(
            canonicalPath: canonicalPath,
            device: UInt64(bitPattern: Int64(info.st_dev)),
            inode: UInt64(info.st_ino),
            size: Int64(info.st_size),
            modificationSeconds: modSec,
            modificationNanoseconds: modNsec,
            statusChangeSeconds: ctimeSec,
            statusChangeNanoseconds: ctimeNsec
        )
        #endif
    }

    #if os(Windows)
        private static func captureWindows(atPath rawPath: String) throws -> ExecutableFileIdentity {
            let canonicalPath = (rawPath as NSString).resolvingSymlinksInPath
            let attributes: [FileAttributeKey: Any]
            do {
                attributes = try FileManager.default.attributesOfItem(atPath: canonicalPath)
            } catch {
                throw ExecutableFileIdentityError.unavailable(canonicalPath)
            }
            guard (attributes[.type] as? FileAttributeType) == .typeRegular else {
                throw ExecutableFileIdentityError.notRegularFile(canonicalPath)
            }
            let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            let modification = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let modificationSeconds = Int64(modification.rounded(.down))
            let modificationNanoseconds = Int64((modification - Double(modificationSeconds)) * 1_000_000_000)
            // No inode/device on Windows; a stable path hash plus size and
            // timestamps still detect replacement at the same path.
            var pathHash: UInt64 = 0xCBF2_9CE4_8422_2325
            for byte in canonicalPath.utf8 {
                pathHash ^= UInt64(byte)
                pathHash &*= 0x0100_0000_01B3
            }
            return ExecutableFileIdentity(
                canonicalPath: canonicalPath,
                device: 0,
                inode: pathHash,
                size: size,
                modificationSeconds: modificationSeconds,
                modificationNanoseconds: modificationNanoseconds,
                statusChangeSeconds: modificationSeconds,
                statusChangeNanoseconds: modificationNanoseconds
            )
        }
    #endif

    package static func captureForTrustedPathLaunch(atPath path: String) throws -> ExecutableFileIdentity {
        let identity = try capture(atPath: path)
        try validateTrustedOwnershipAndPermissions(atCanonicalPath: identity.canonicalPath)
        return identity
    }

    package func validate(atPath path: String) throws {
        let current = try Self.capture(atPath: path)
        guard current == self else {
            throw ExecutableFileIdentityError.identityChanged(
                expectedPath: canonicalPath,
                actualPath: current.canonicalPath
            )
        }
    }

    /// Revalidates identity and rejects launch paths that an untrusted local user can replace.
    /// Root and the current user are trusted globally. Admin-group writes are permitted for ACL-free
    /// `/Applications` when the executable is inside an app bundle, and for eligible canonical
    /// Homebrew Cellar and Caskroom ancestors.
    package func validateForTrustedPathLaunch(atPath path: String) throws {
        try validate(atPath: path)
        try Self.validateTrustedOwnershipAndPermissions(atCanonicalPath: canonicalPath)
    }

    package static func permitsAdminGroupWritableDirectory(
        canonicalPath: String,
        directoryPath: String,
        mode: mode_t,
        ownerUID: uid_t,
        groupGID: gid_t,
        effectiveUID: uid_t
    ) -> Bool {
        #if os(Windows)
            return false
        #else
        guard mode & mode_t(S_IWGRP) != 0,
              mode & mode_t(S_IWOTH) == 0,
              ownerUID == 0 || ownerUID == effectiveUID,
              groupGID == 80,
              canonicalPath.hasPrefix(directoryPath + "/")
        else {
            return false
        }

        if directoryPath == "/Applications" {
            let components = canonicalPath.split(separator: "/")
            return ownerUID == 0 && components.dropFirst().dropLast().contains {
                $0.count > 4 && $0.hasSuffix(".app")
            }
        }

        return ["/opt/homebrew", "/usr/local"].contains { prefix in
            ["Cellar", "Caskroom"].contains { component in
                let installRoot = "\(prefix)/\(component)"
                return canonicalPath.hasPrefix(installRoot + "/")
                    && (
                        directoryPath == prefix
                            || directoryPath == installRoot
                            || directoryPath.hasPrefix(installRoot + "/")
                    )
            }
        }
        #endif
    }

    package static func directoryHasNoExtendedACL(atPath directoryPath: String) -> Bool {
        #if canImport(Darwin)
            let descriptor = open(directoryPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
            guard descriptor >= 0 else { return false }
            defer { close(descriptor) }

            errno = 0
            guard let acl = acl_get_fd_np(descriptor, ACL_TYPE_EXTENDED) else {
                let aclErrno = errno
                return aclErrno == ENOENT
            }
            defer { acl_free(UnsafeMutableRawPointer(acl)) }

            guard acl_valid(acl) == 0 else { return false }

            var entry: acl_entry_t?
            errno = 0
            let entryResult = acl_get_entry(acl, Int32(ACL_FIRST_ENTRY.rawValue), &entry)
            let entryErrno = errno
            return entryResult == -1 && entryErrno == EINVAL
        #else
            #if os(Windows)
                return false
            #else
                // No extended-ACL API off-Darwin. Stay fail-closed for anything
                // that is not a real directory; POSIX ACL xattrs are not consulted.
                var info = stat()
                guard lstat(directoryPath, &info) == 0 else { return false }
                return info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR)
            #endif
        #endif
    }

    private static func validateTrustedOwnershipAndPermissions(atCanonicalPath canonicalPath: String) throws {
        #if os(Windows)
            // No POSIX ownership/permission trust model exists on Windows;
            // trusted-path launching stays unavailable (fail closed).
            throw ExecutableFileIdentityError.unavailable(canonicalPath)
        #else
        let effectiveUID = geteuid()
        let trustedUIDs: Set<uid_t> = [0, effectiveUID]
        var executableInfo = stat()
        guard stat(canonicalPath, &executableInfo) == 0 else {
            throw ExecutableFileIdentityError.unavailable(canonicalPath)
        }
        guard trustedUIDs.contains(executableInfo.st_uid) else {
            throw ExecutableFileIdentityError.untrustedOwner(canonicalPath, executableInfo.st_uid)
        }
        guard executableInfo.st_mode & mode_t(S_IWGRP | S_IWOTH) == 0 else {
            throw ExecutableFileIdentityError.untrustedWritableFile(canonicalPath, executableInfo.st_mode)
        }

        var directoryPath = (canonicalPath as NSString).deletingLastPathComponent
        while true {
            var directoryInfo = stat()
            guard stat(directoryPath, &directoryInfo) == 0,
                  directoryInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR)
            else {
                throw ExecutableFileIdentityError.unavailable(directoryPath)
            }
            guard trustedUIDs.contains(directoryInfo.st_uid) else {
                throw ExecutableFileIdentityError.untrustedOwner(directoryPath, directoryInfo.st_uid)
            }

            let isGroupOrWorldWritable = directoryInfo.st_mode & mode_t(S_IWGRP | S_IWOTH) != 0
            let isRootOwnedStickyDirectory = directoryInfo.st_uid == 0
                && directoryInfo.st_mode & mode_t(S_ISVTX) != 0
            let isPermittedAdminGroupDirectory =
                permitsAdminGroupWritableDirectory(
                    canonicalPath: canonicalPath,
                    directoryPath: directoryPath,
                    mode: directoryInfo.st_mode,
                    ownerUID: directoryInfo.st_uid,
                    groupGID: directoryInfo.st_gid,
                    effectiveUID: effectiveUID
                )
                && directoryHasNoExtendedACL(atPath: directoryPath)
            guard !isGroupOrWorldWritable || isRootOwnedStickyDirectory || isPermittedAdminGroupDirectory else {
                throw ExecutableFileIdentityError.untrustedWritableDirectory(directoryPath, directoryInfo.st_mode)
            }

            let parent = (directoryPath as NSString).deletingLastPathComponent
            if parent == directoryPath || parent.isEmpty { break }
            directoryPath = parent
        }
        #endif
    }
}

package enum ExecutableFileIdentityError: Error, Equatable, LocalizedError {
    case pathMustBeAbsolute(String)
    case unavailable(String)
    case notRegularFile(String)
    case notExecutable(String)
    case identityChanged(expectedPath: String, actualPath: String)
    case untrustedOwner(String, uid_t)
    case untrustedWritableFile(String, mode_t)
    case untrustedWritableDirectory(String, mode_t)

    package var errorDescription: String? {
        switch self {
        case let .pathMustBeAbsolute(path):
            "Executable path must be absolute: \(path)"
        case let .unavailable(path):
            "Executable is unavailable: \(path)"
        case let .notRegularFile(path):
            "Executable path is not a regular file: \(path)"
        case let .notExecutable(path):
            "Executable path is not executable: \(path)"
        case let .identityChanged(expectedPath, actualPath):
            "Executable identity changed before launch. Expected \(expectedPath), found \(actualPath)."
        case let .untrustedOwner(path, uid):
            "Executable launch path has an untrusted owner (uid \(uid)): \(path)"
        case let .untrustedWritableFile(path, mode):
            "Executable is group- or world-writable (mode \(String(mode & 0o7777, radix: 8))): \(path)"
        case let .untrustedWritableDirectory(path, mode):
            "Executable directory is replaceable by another user (mode \(String(mode & 0o7777, radix: 8))): \(path)"
        }
    }
}
