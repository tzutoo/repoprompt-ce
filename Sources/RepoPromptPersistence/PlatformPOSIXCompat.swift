import Foundation
import RepoPromptC

#if os(Windows)
    // Drop-in POSIX surface for the Windows build, mirroring the rpce_*
    // C shim. The Swift 6.3 Windows overlay no longer exports these
    // names, and the FileSystem/DomainRuntime compat constants are
    // module-internal, so this module carries its own. O_* values are
    // private to this layer (the C shim translates exactly these bits);
    // standard access/create bits come from the overlay's <fcntl.h>.

    // Package (not internal) because Persistence's package API exposes
    // identities built from these types.
    package typealias mode_t = UInt32
    package typealias uid_t = UInt32
    package typealias gid_t = UInt32
    package typealias pid_t = Int32
    package typealias dev_t = UInt64
    package typealias ino_t = UInt64
    package typealias off_t = Int64
    package typealias nlink_t = UInt32
    package typealias stat = rpce_stat_t

    let O_NOFOLLOW: Int32 = 0x0010_0000
    let O_DIRECTORY: Int32 = 0x0020_0000
    let O_CLOEXEC: Int32 = 0x0040_0000
    let O_NONBLOCK: Int32 = 0x0080_0000

    let AT_FDCWD: Int32 = -100
    let AT_SYMLINK_NOFOLLOW: Int32 = 0x100
    let AT_REMOVEDIR: Int32 = 0x200

    let LOCK_SH: Int32 = 1
    let LOCK_EX: Int32 = 2
    let LOCK_NB: Int32 = 4
    let LOCK_UN: Int32 = 8

    let MAXNAMLEN: Int32 = 255

    let S_IFMT: mode_t = 0o170000
    let S_IFLNK: mode_t = 0o120000
    let S_IRUSR: mode_t = 0o0400
    let S_IWUSR: mode_t = 0o0200
    let S_IXUSR: mode_t = 0o0100
    let S_IRWXU: mode_t = 0o0700
    let S_IRGRP: mode_t = 0o0040
    let S_IWGRP: mode_t = 0o0020
    let S_IXGRP: mode_t = 0o0010
    let S_IROTH: mode_t = 0o0004
    let S_IWOTH: mode_t = 0o0002
    let S_IXOTH: mode_t = 0o0001

    let ESTALE: Int32 = 116
    let EDQUOT: Int32 = 122

    let F_DUPFD_CLOEXEC: Int32 = 1030

    func openat(_ dirfd: Int32, _ path: String, _ flags: Int32) -> Int32 {
        rpce_open_at(dirfd, path, flags, 0)
    }

    func openat(_ dirfd: Int32, _ path: String, _ flags: Int32, _ mode: mode_t) -> Int32 {
        rpce_open_at(dirfd, path, flags, mode)
    }

    func fstatat(_ dirfd: Int32, _ path: String, _ buf: UnsafeMutablePointer<stat>, _ flags: Int32) -> Int32 {
        rpce_fstatat_fd(dirfd, path, flags & AT_SYMLINK_NOFOLLOW == 0 ? 1 : 0, buf)
    }

    func fstat(_ fd: Int32, _ buf: UnsafeMutablePointer<stat>) -> Int32 {
        rpce_fstat_fd(fd, buf)
    }

    func lstat(_ path: String, _ buf: UnsafeMutablePointer<stat>) -> Int32 {
        rpce_lstat_path(path, buf)
    }

    func write(_ fd: Int32, _ buf: UnsafeRawPointer?, _ count: Int) -> Int {
        Int(rpce_write_fd(fd, buf, count))
    }

    func pread(_ fd: Int32, _ buf: UnsafeMutableRawPointer?, _ count: Int, _ offset: off_t) -> Int {
        Int(rpce_pread_fd(fd, buf, count, Int64(offset)))
    }

    /// Only F_DUPFD_CLOEXEC is used in this module; the minimum-fd argument
    /// is ignored (rpce_dup_cloexec returns the lowest available descriptor).
    func fcntl(_ fd: Int32, _ command: Int32, _ argument: Int32) -> Int32 {
        guard command == F_DUPFD_CLOEXEC else {
            errno = 95 // ENOTSUP
            return -1
        }
        return rpce_dup_cloexec(fd)
    }

    func flock(_ fd: Int32, _ operation: Int32) -> Int32 {
        rpce_flock_fd(fd, operation)
    }

    func fchmod(_ fd: Int32, _ mode: mode_t) -> Int32 {
        rpce_fchmod_fd(fd, mode)
    }

    func fsync(_ fd: Int32) -> Int32 {
        rpce_fsync_fd(fd)
    }

    func mkdirat(_ dirfd: Int32, _ path: String, _ mode: mode_t) -> Int32 {
        rpce_mkdir_at(dirfd, path, mode)
    }

    func renameat(_ fromDirfd: Int32, _ from: String, _ toDirfd: Int32, _ to: String) -> Int32 {
        rpce_rename_at(fromDirfd, from, toDirfd, to)
    }

    func unlinkat(_ dirfd: Int32, _ path: String, _ flags: Int32) -> Int32 {
        rpce_unlink_at(dirfd, path, flags)
    }

    func getuid() -> uid_t {
        rpce_current_uid()
    }

    func geteuid() -> uid_t {
        rpce_current_uid()
    }

    /// Signal 0 liveness probe only (the sole use in this module); other
    /// signals are unsupported on Windows.
    func kill(_ pid: pid_t, _ sig: Int32) -> Int32 {
        guard sig == 0 else {
            errno = 95 // ENOTSUP
            return -1
        }
        switch rpce_process_alive(Int64(pid)) {
        case 1:
            return 0
        case 0:
            errno = ESRCH
            return -1
        default:
            return -1
        }
    }

    // MARK: - Directory iteration

    /// Minimal dirent record: this module reads only `d_name`.
    struct dirent {
        var d_name: (CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar) = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }

    final class PersistenceDirStreamBox {
        let names: [String]
        var index = 0
        let entryBuffer: UnsafeMutablePointer<dirent>

        init(names: [String]) {
            self.names = names
            entryBuffer = UnsafeMutablePointer<dirent>.allocate(capacity: 1)
            entryBuffer.initialize(to: dirent())
        }

        deinit {
            entryBuffer.deinitialize(count: 1)
            entryBuffer.deallocate()
        }
    }

    typealias DIR = PersistenceDirStreamBox

    /// Names are materialized eagerly via rpce_list_dir_names, so listing
    /// failures surface here instead of mid-iteration; entries stream from
    /// the snapshot afterwards.
    func fdopendir(_ fd: Int32) -> UnsafeMutablePointer<DIR>? {
        var count = 0
        guard let names = rpce_list_dir_names(fd, &count) else { return nil }
        defer { rpce_free_string_list(names, count) }
        var collected: [String] = []
        collected.reserveCapacity(count)
        for offset in 0 ..< count {
            collected.append(String(cString: names[offset]!))
        }
        let box = UnsafeMutablePointer<DIR>.allocate(capacity: 1)
        box.initialize(to: PersistenceDirStreamBox(names: collected))
        return box
    }

    func readdir(_ stream: UnsafeMutablePointer<DIR>) -> UnsafeMutablePointer<dirent>? {
        let box = stream.pointee
        guard box.index < box.names.count else { return nil }
        let name = box.names[box.index]
        box.index += 1
        let buffer = box.entryBuffer
        withUnsafeMutableBytes(of: &buffer.pointee.d_name) { raw in
            var position = 0
            for byte in name.utf8 {
                guard position < 255 else { break }
                raw.storeBytes(of: CChar(bitPattern: byte), toByteOffset: position, as: CChar.self)
                position += 1
            }
            raw.storeBytes(of: CChar(0), toByteOffset: position, as: CChar.self)
        }
        return buffer
    }

    func rewinddir(_ stream: UnsafeMutablePointer<DIR>) {
        stream.pointee.index = 0
    }

    func closedir(_ stream: UnsafeMutablePointer<DIR>) -> Int32 {
        stream.deinitialize(count: 1)
        stream.deallocate()
        return 0
    }
#endif

/// Splits an absolute URL.path-spelled path for fd-relative traversal:
/// returns the anchor to open first ("/" on POSIX, the drive root such
/// as "C:\\" on Windows) plus the remaining components. Returns nil
/// when the path is not absolute in that spelling (relative paths,
/// drive-relative "C:foo", or UNC roots, which the stores reject).
func rpceTraversalAnchor(forPOSIXPath path: String) -> (anchor: String, components: [String])? {
    let parts = path.split(separator: "/").map(String.init)
    guard !parts.isEmpty else { return nil }
    #if os(Windows)
        guard let drive = parts.first, drive.count == 2, drive.hasSuffix(":") else { return nil }
        return (drive + "\\", Array(parts.dropFirst()))
    #else
        guard path.hasPrefix("/") else { return nil }
        return ("/", parts)
    #endif
}
