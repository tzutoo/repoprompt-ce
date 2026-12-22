import Foundation
import RepoPromptC

#if os(Windows)
    // Drop-in POSIX surface for the Windows build, mirroring the rpce_*
    // C shim. The Swift 6.3 Windows overlay no longer exports these
    // names, and the FileSystem/DomainRuntime compat constants are
    // module-internal, so this module carries its own. O_* values are
    // private to this layer (the C shim translates exactly these bits);
    // standard access/create bits come from the overlay's <fcntl.h>.

    typealias mode_t = UInt32
    typealias uid_t = UInt32
    typealias gid_t = UInt32
    typealias pid_t = Int32
    typealias dev_t = UInt64
    typealias ino_t = UInt64
    typealias off_t = Int64
    typealias nlink_t = UInt32
    typealias stat = rpce_stat_t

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

    func closedir(_ stream: UnsafeMutablePointer<DIR>) -> Int32 {
        stream.deinitialize(count: 1)
        stream.deallocate()
        return 0
    }
#endif
