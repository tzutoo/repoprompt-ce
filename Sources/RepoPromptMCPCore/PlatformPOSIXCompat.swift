#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif
import Foundation
import RepoPromptC
import RepoPromptPlatform

#if os(Windows)
    // Drop-in POSIX surface for the Windows build. The Swift 6.3 Windows
    // overlay no longer exports poll/fcntl and friends. O_* values are the
    // rpce layer's private bits (translated by the C shim); F_GETFL cannot
    // read a flag word on Windows and reports blocking, which matches how
    // callers use it (save, add O_NONBLOCK, restore).

    package typealias pid_t = Int32
    package typealias mode_t = UInt32
    package typealias uid_t = UInt32
    package typealias stat = rpce_stat_t

    let O_NONBLOCK: Int32 = 0x0080_0000
    let O_CLOEXEC: Int32 = 0x0040_0000
    let O_NOFOLLOW: Int32 = 0x0010_0000
    let O_DIRECTORY: Int32 = 0x0020_0000

    let F_GETFL: Int32 = 3
    let F_SETFL: Int32 = 4
    let F_DUPFD_CLOEXEC: Int32 = 1030

    let POLLIN: Int32 = 1
    let POLLOUT: Int32 = 4
    let POLLERR: Int32 = 8
    let POLLHUP: Int32 = 16
    let POLLNVAL: Int32 = 32

    let SHUT_RDWR: Int32 = 2

    let S_IFMT: mode_t = 0o170000
    let S_IFSOCK: mode_t = 0o140000
    let S_IFREG: mode_t = 0o100000
    let S_IFLNK: mode_t = 0o120000
    let S_IFDIR: mode_t = 0o040000

    struct pollfd {
        var fd: Int32
        var events: Int16
        var revents: Int16

        init(fd: Int32, events: Int16, revents: Int16) {
            self.fd = fd
            self.events = events
            self.revents = revents
        }
    }

    func poll(_ fds: UnsafeMutablePointer<pollfd>, _ nfds: Int32, _ timeout: Int32) -> Int32 {
        var ready: Int32 = 0
        for index in 0 ..< Int(nfds) {
            var outEvents: Int32 = 0
            let rc = rpce_poll_fd(fds[index].fd, Int32(fds[index].events), timeout, &outEvents)
            if rc < 0 { return -1 }
            fds[index].revents = Int16(truncatingIfNeeded: outEvents)
            if outEvents != 0 { ready += 1 }
        }
        return ready
    }

    func fcntl(_ fd: Int32, _ command: Int32) -> Int32 {
        fcntl(fd, command, 0)
    }

    func fcntl(_ fd: Int32, _ command: Int32, _ argument: Int32) -> Int32 {
        switch command {
        case F_GETFL:
            return PlatformPOSIX.setNonBlocking(fd, false) == 0 ? 0 : -1
        case F_SETFL:
            return PlatformPOSIX.setNonBlocking(fd, argument & O_NONBLOCK != 0)
        case F_DUPFD_CLOEXEC:
            return rpce_dup_cloexec(fd)
        default:
            errno = 95 // ENOTSUP
            return -1
        }
    }

    func getuid() -> uid_t {
        uid_t(truncatingIfNeeded: rpce_current_uid())
    }

    func geteuid() -> uid_t {
        uid_t(truncatingIfNeeded: rpce_current_uid())
    }

    /// No parent query on Windows; the constant keeps ppid-change checks inert.
    func getppid() -> pid_t {
        -1
    }

    func lstat(_ path: String, _ buf: UnsafeMutablePointer<stat>) -> Int32 {
        rpce_lstat_path(path, buf)
    }

    func read(_ fd: Int32, _ buf: UnsafeMutableRawPointer?, _ count: Int) -> Int {
        Int(rpce_read_fd(fd, buf, count))
    }

    func fstat(_ fd: Int32, _ buf: UnsafeMutablePointer<stat>) -> Int32 {
        rpce_fstat_fd(fd, buf)
    }

    /// Socket shutdown is unreachable on Windows (no Unix-socket transport);
    /// fails closed like other unsupported socket operations here.
    func shutdown(_ fd: Int32, _ how: Int32) -> Int32 {
        _ = fd
        _ = how
        errno = 95 // ENOTSUP
        return -1
    }
#endif

/// Named statPath: a `stat` function would illegally redeclare the Windows
/// `stat` typealias above. Defined on every platform so call sites stay
/// unconditional; on POSIX it forwards to the C stat(2).
func statPath(_ path: String, _ buf: UnsafeMutablePointer<stat>) -> Int32 {
    #if os(Windows)
        rpce_stat_path(path, buf)
    #else
        stat(path, buf)
    #endif
}
