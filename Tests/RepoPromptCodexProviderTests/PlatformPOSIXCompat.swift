import Foundation
import RepoPromptC

#if os(Windows)
    // Drop-in stat surface for Windows tests. Internal names shadow the
    // overlay's _stat (UInt16 mode) within this test target.

    typealias mode_t = UInt32
    typealias stat = rpce_stat_t

    let S_IFMT: mode_t = 0o170000
    let S_IFREG: mode_t = 0o100000
    let S_IFDIR: mode_t = 0o040000
    let S_IFLNK: mode_t = 0o120000

    func lstat(_ path: String, _ buf: UnsafeMutablePointer<stat>) -> Int32 {
        rpce_lstat_path(path, buf)
    }

    func fstat(_ fd: Int32, _ buf: UnsafeMutablePointer<stat>) -> Int32 {
        rpce_fstat_fd(fd, buf)
    }

    func geteuid() -> UInt32 {
        UInt32(truncatingIfNeeded: rpce_current_uid())
    }
#endif
