#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif
import Foundation
import RepoPromptC
import RepoPromptPlatform

package enum CodeMapSecureFileRemovalError: Error, Equatable {
    case insecureEntry
    case ioFailure(operation: String, code: Int32)
}

package struct CodeMapSecureFileRemovalHooks: @unchecked Sendable {
    package let beforePrivateRename: ((Int32, String) throws -> Void)?
    package let afterPrivateRename: ((Int32, String, String) throws -> Void)?
    package let directorySynchronize: ((Int32) -> Int32)?

    package init(
        beforePrivateRename: ((Int32, String) throws -> Void)? = nil,
        afterPrivateRename: ((Int32, String, String) throws -> Void)? = nil,
        directorySynchronize: ((Int32) -> Int32)? = nil
    ) {
        self.beforePrivateRename = beforePrivateRename
        self.afterPrivateRename = afterPrivateRename
        self.directorySynchronize = directorySynchronize
    }
}

/// Removes a verified regular file without resolving its public pathname at unlink time.
/// The source is first moved to an operation-private name in the same directory, the moved
/// inode is compared with the held descriptor, and only that private name is unlinked.
package enum CodeMapSecureFileRemoval {
    private static let secureFileMode = mode_t(0o600)
    private static let maximumPrivateNameAttempts = 8

    package static func privateRemovalPID(_ value: String) -> pid_t? {
        let pieces = value.split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count == 4, pieces[0].isEmpty, pieces[1] == "delete",
              let pid = pid_t(pieces[2]), pid > 0
        else { return nil }
        let token = String(pieces[3])
        guard token == token.lowercased(),
              let uuid = UUID(uuidString: token),
              uuid.uuidString.lowercased() == token
        else { return nil }
        return pid
    }

    @discardableResult
    package static func remove(
        parentDescriptor: Int32,
        expectedDevice: dev_t,
        name: String,
        heldDescriptor: Int32? = nil,
        hooks: CodeMapSecureFileRemovalHooks? = nil
    ) throws -> Bool {
        let descriptor: Int32
        let ownsDescriptor: Bool
        if let heldDescriptor {
            descriptor = heldDescriptor
            ownsDescriptor = false
        } else {
            descriptor = rpce_open_at(parentDescriptor, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC, 0)
            if descriptor < 0, errno == ENOENT {
                return false
            }
            guard descriptor >= 0 else { throw ioError("open") }
            ownsDescriptor = true
        }
        defer {
            if ownsDescriptor {
                PlatformPOSIX.close(descriptor)
            }
        }

        let expected = try fileIdentity(descriptor)
        guard expected.isSecureRegular(in: expectedDevice),
              try pathIdentity(parentDescriptor: parentDescriptor, name: name) == expected
        else { throw CodeMapSecureFileRemovalError.insecureEntry }

        try hooks?.beforePrivateRename?(parentDescriptor, name)

        var privateName: String?
        for _ in 0 ..< maximumPrivateNameAttempts {
            let candidate = ".delete.\(ProcessInfo.processInfo.processIdentifier).\(UUID().uuidString.lowercased())"
            if rpce_rename_exclusive(
                parentDescriptor,
                name,
                parentDescriptor,
                candidate
            ) == 0 {
                privateName = candidate
                break
            }
            if errno == ENOENT {
                return false
            }
            guard errno == EEXIST else { throw ioError("private-rename") }
        }
        guard let privateName else {
            throw CodeMapSecureFileRemovalError.ioFailure(operation: "private-rename", code: EBUSY)
        }

        try hooks?.afterPrivateRename?(parentDescriptor, name, privateName)

        let movedDescriptorIdentity = try fileIdentity(descriptor)
        guard movedDescriptorIdentity.sameObject(as: expected),
              movedDescriptorIdentity.isSecureRegular(in: expectedDevice),
              try pathIdentity(parentDescriptor: parentDescriptor, name: privateName) == movedDescriptorIdentity
        else {
            // Never unlink an operation-private pathname whose inode no longer matches
            // the descriptor retained from validation.
            throw CodeMapSecureFileRemovalError.insecureEntry
        }
        guard rpce_unlink_at(parentDescriptor, privateName, 0) == 0 else {
            if errno == ENOENT {
                return false
            }
            throw ioError("private-unlink")
        }
        try synchronize(parentDescriptor, hook: hooks?.directorySynchronize)
        return true
    }

    private static func synchronize(
        _ descriptor: Int32,
        hook: ((Int32) -> Int32)?
    ) throws {
        while (hook?(descriptor) ?? rpce_fsync_fd(descriptor)) != 0 {
            guard errno == EINTR else { throw ioError("directory-fsync") }
        }
    }

    private static func fileIdentity(_ descriptor: Int32) throws -> Identity {
        var status = rpce_stat_t()
        guard rpce_fstat_fd(descriptor, &status) == 0 else { throw ioError("descriptor-stat") }
        return Identity(status)
    }

    private static func pathIdentity(parentDescriptor: Int32, name: String) throws -> Identity {
        var status = rpce_stat_t()
        guard rpce_fstatat_fd(parentDescriptor, name, 0, &status) == 0 else {
            throw ioError("path-stat")
        }
        return Identity(status)
    }

    private static func ioError(_ operation: String) -> CodeMapSecureFileRemovalError {
        CodeMapSecureFileRemovalError.ioFailure(operation: operation, code: errno)
    }

    private struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t
        let owner: uid_t
        let type: mode_t
        let permissions: mode_t
        let linkCount: nlink_t
        let size: off_t
        let modificationSeconds: Int64
        let modificationNanoseconds: Int64
        let statusChangeSeconds: Int64
        let statusChangeNanoseconds: Int64

        init(_ status: rpce_stat_t) {
            device = dev_t(truncatingIfNeeded: status.st_dev)
            inode = ino_t(truncatingIfNeeded: status.st_ino)
            owner = uid_t(status.st_uid)
            type = mode_t(status.st_mode & UInt32(S_IFMT))
            permissions = mode_t(status.st_mode & 0o777)
            linkCount = nlink_t(truncatingIfNeeded: status.st_nlink)
            size = off_t(status.st_size)
            modificationSeconds = status.st_mtim.tv_sec
            modificationNanoseconds = status.st_mtim.tv_nsec
            statusChangeSeconds = status.st_ctim.tv_sec
            statusChangeNanoseconds = status.st_ctim.tv_nsec
        }

        func isSecureRegular(in expectedDevice: dev_t) -> Bool {
            device == expectedDevice && owner == uid_t(rpce_current_uid()) && type == mode_t(S_IFREG) &&
                permissions == CodeMapSecureFileRemoval.secureFileMode && linkCount == 1
        }

        func sameObject(as other: Identity) -> Bool {
            device == other.device && inode == other.inode
        }
    }
}
