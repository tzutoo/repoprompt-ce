import Foundation
#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif
import RepoPromptC

#if os(Windows)
    // Drop-in stat surface for the Windows build, mirroring the other
    // module shims: internal names shadow package aliases. rpce_stat_t
    // carries st_mtim/st_ctim so non-Darwin call sites read identically.

    typealias mode_t = UInt32
    typealias stat = rpce_stat_t

    let S_IFMT: mode_t = 0o170000
    let S_IFREG: mode_t = 0o100000
    let S_IFDIR: mode_t = 0o040000
    let S_IFLNK: mode_t = 0o120000

    func lstat(_ path: String, _ buf: UnsafeMutablePointer<stat>) -> Int32 {
        rpce_lstat_path(path, buf)
    }

    func lstat(_ path: UnsafePointer<CChar>, _ buf: UnsafeMutablePointer<stat>) -> Int32 {
        rpce_lstat_path(path, buf)
    }
#endif

/// Named statPath: a `stat` function would illegally redeclare the
/// Windows `stat` typealias above. Defined on every platform so call
/// sites stay unconditional; on POSIX it forwards to the C stat(2).
func statPath(_ path: UnsafePointer<CChar>, _ buf: UnsafeMutablePointer<stat>) -> Int32 {
    #if os(Windows)
        rpce_stat_path(path, buf)
    #else
        stat(path, buf)
    #endif
}
