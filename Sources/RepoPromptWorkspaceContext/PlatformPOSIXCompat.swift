import Foundation
import RepoPromptC

#if os(Windows)
    // Drop-in POSIX surface for the Windows build. The internal `stat`
    // alias deliberately shadows the package aliases other modules export
    // (Persistence/MCPCore), which would otherwise be ambiguous here.
    // O_* values are the rpce layer's private bits, translated by the C
    // shim; standard access bits come from the overlay's <fcntl.h>.

    typealias stat = rpce_stat_t

    let O_DIRECTORY: Int32 = 0x0020_0000
    let O_CLOEXEC: Int32 = 0x0040_0000
    let O_NOFOLLOW: Int32 = 0x0010_0000

    let AT_SYMLINK_NOFOLLOW: Int32 = 0x100

    let S_IRUSR: mode_t = 0o0400
    let S_IWUSR: mode_t = 0o0200

    func openat(_ dirfd: Int32, _ path: String, _ flags: Int32) -> Int32 {
        rpce_open_at(dirfd, path, flags, 0)
    }

    func fstatat(_ dirfd: Int32, _ path: String, _ buf: UnsafeMutablePointer<stat>, _ flags: Int32) -> Int32 {
        rpce_fstatat_fd(dirfd, path, flags & AT_SYMLINK_NOFOLLOW == 0 ? 1 : 0, buf)
    }

    func fsync(_ fd: Int32) -> Int32 {
        rpce_fsync_fd(fd)
    }
#endif
