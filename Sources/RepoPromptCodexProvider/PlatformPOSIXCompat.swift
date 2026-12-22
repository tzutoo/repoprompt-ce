import Foundation
import RepoPromptC

#if os(Windows)
    // Drop-in stat surface for the Windows build, mirroring the
    // WorkspaceContext shim: internal names shadow package aliases
    // other modules export. st_mode comes from rpce_stat_t (UInt32).

    typealias mode_t = UInt32
    typealias stat = rpce_stat_t

    let S_IFMT: mode_t = 0o170000
    let S_IFREG: mode_t = 0o100000
    let S_IFDIR: mode_t = 0o040000
    let S_IFLNK: mode_t = 0o120000

    func stat(_ path: String, _ buf: UnsafeMutablePointer<stat>) -> Int32 {
        rpce_stat_path(path, buf)
    }

    func stat(_ path: UnsafePointer<CChar>, _ buf: UnsafeMutablePointer<stat>) -> Int32 {
        rpce_stat_path(path, buf)
    }

    func lstat(_ path: String, _ buf: UnsafeMutablePointer<stat>) -> Int32 {
        rpce_lstat_path(path, buf)
    }
#endif
