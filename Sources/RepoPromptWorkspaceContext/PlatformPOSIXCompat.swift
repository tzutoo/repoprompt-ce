import Foundation
import RepoPromptC

#if os(Windows)
    // Drop-in POSIX surface for the Windows build. The internal typealiases
    // deliberately shadow the package aliases other modules export
    // (Persistence/MCPCore/FileSystem), which would otherwise be ambiguous
    // here. O_* values are the rpce layer's private bits, translated by
    // the C shim; standard access bits come from the overlay's <fcntl.h>.

    typealias mode_t = UInt32
    typealias uid_t = UInt32
    typealias ino_t = UInt64
    typealias dev_t = UInt64
    typealias off_t = Int64
    typealias stat = rpce_stat_t

    let O_DIRECTORY: Int32 = 0x0020_0000
    let O_CLOEXEC: Int32 = 0x0040_0000
    let O_NOFOLLOW: Int32 = 0x0010_0000
    let O_NONBLOCK: Int32 = 0x0080_0000

    let AT_SYMLINK_NOFOLLOW: Int32 = 0x100

    let R_OK: Int32 = 4
    let X_OK: Int32 = 1

    let PATH_MAX: Int32 = 4096

    let S_IFMT: mode_t = 0o170000
    let S_IFREG: mode_t = 0o100000
    let S_IFDIR: mode_t = 0o040000
    let S_IFLNK: mode_t = 0o120000
    let S_IRUSR: mode_t = 0o0400
    let S_IWUSR: mode_t = 0o0200
    let S_IXUSR: mode_t = 0o0100
    let S_IRWXU: mode_t = 0o0700
    let S_IRGRP: mode_t = 0o0040
    let S_IWGRP: mode_t = 0o0020
    let S_IXGRP: mode_t = 0o0010
    let S_IRWXG: mode_t = 0o0070
    let S_IROTH: mode_t = 0o0004
    let S_IWOTH: mode_t = 0o0002
    let S_IXOTH: mode_t = 0o0001
    let S_IRWXO: mode_t = 0o0007

    func openat(_ dirfd: Int32, _ path: String, _ flags: Int32) -> Int32 {
        rpce_open_at(dirfd, path, flags, 0)
    }

    func openat(_ dirfd: Int32, _ path: String, _ flags: Int32, _ mode: mode_t) -> Int32 {
        rpce_open_at(dirfd, path, flags, mode)
    }

    func openat(_ dirfd: Int32, _ path: UnsafePointer<CChar>, _ flags: Int32) -> Int32 {
        rpce_open_at(dirfd, path, flags, 0)
    }

    func fstatat(_ dirfd: Int32, _ path: String, _ buf: UnsafeMutablePointer<stat>, _ flags: Int32) -> Int32 {
        rpce_fstatat_fd(dirfd, path, flags & AT_SYMLINK_NOFOLLOW == 0 ? 1 : 0, buf)
    }

    func fstatat(_ dirfd: Int32, _ path: UnsafePointer<CChar>, _ buf: UnsafeMutablePointer<stat>, _ flags: Int32) -> Int32 {
        rpce_fstatat_fd(dirfd, path, flags & AT_SYMLINK_NOFOLLOW == 0 ? 1 : 0, buf)
    }

    func fstat(_ fd: Int32, _ buf: UnsafeMutablePointer<stat>) -> Int32 {
        rpce_fstat_fd(fd, buf)
    }

    func lstat(_ path: String, _ buf: UnsafeMutablePointer<stat>) -> Int32 {
        rpce_lstat_path(path, buf)
    }

    func unlinkat(_ dirfd: Int32, _ path: String, _ flags: Int32) -> Int32 {
        rpce_unlink_at(dirfd, path, flags)
    }

    func fsync(_ fd: Int32) -> Int32 {
        rpce_fsync_fd(fd)
    }

    func read(_ fd: Int32, _ buf: UnsafeMutableRawPointer?, _ count: Int) -> Int {
        Int(rpce_read_fd(fd, buf, count))
    }

    func lseek(_ fd: Int32, _ offset: off_t, _ whence: Int32) -> off_t {
        off_t(rpce_lseek_fd(fd, Int64(offset), whence))
    }

    func getuid() -> uid_t {
        uid_t(truncatingIfNeeded: rpce_current_uid())
    }
#endif
