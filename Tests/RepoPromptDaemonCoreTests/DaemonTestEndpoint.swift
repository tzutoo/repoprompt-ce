import Foundation
import RepoPromptPlatform

extension PlatformIPCEndpoint {
    /// Test endpoint for a would-be Unix socket URL. Windows named pipes
    /// cannot carry path separators (listen fails with ERROR_INVALID_NAME),
    /// so derive a unique pipe name from the socket file name and its
    /// UUID-tagged parent directory instead.
    static func testEndpoint(at url: URL) -> PlatformIPCEndpoint {
        #if os(Windows)
            let parent = url.deletingLastPathComponent().lastPathComponent
            let file = url.deletingPathExtension().lastPathComponent
            return .windowsNamedPipe("rpce-test-\(parent)-\(file)")
        #else
            return .unixSocket(url)
        #endif
    }
}
