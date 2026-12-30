import Foundation
import RepoPromptAIContracts

/// A private working directory for noninteractive ACP. It keeps project hooks out of
/// startup without changing the installed CLI's global settings.
package final class AntigravityTemporaryWorkspace: @unchecked Sendable {
    package let id: UUID
    package let url: URL
    private let lock = NSLock()
    private enum State { case unused, prepared, retiring, closed }
    private var state = State.unused

    package init(id: UUID = UUID()) {
        self.id = id
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("RepoPromptAntigravity-\(id.uuidString)", isDirectory: true)
    }

    package func prepare() throws {
        try lock.withLock {
            guard state == .unused else {
                throw AIProviderError.invalidConfiguration(detail: "Start a new Antigravity run to use a fresh directory.")
            }
            #if !os(Windows)
                try FileManager.default.createDirectory(
                    at: url,
                    withIntermediateDirectories: false,
                    attributes: [.posixPermissions: 0o700]
                )
            #else
                try FileManager.default.createDirectory(
                    at: url,
                    withIntermediateDirectories: false,
                    attributes: nil
                )
            #endif
            state = .prepared
        }
    }

    package func closeAdmission() {
        lock.withLock {
            switch state {
            case .unused: state = .closed
            case .prepared: state = .retiring
            case .retiring, .closed: break
            }
        }
    }

    package func requirePrepared() throws {
        guard lock.withLock({ state == .prepared }) else { throw CancellationError() }
    }

    package func cleanUp() {
        lock.withLock {
            let owned = state == .prepared || state == .retiring
            state = .closed
            guard owned else { return }
            try? FileManager.default.removeItem(at: url)
        }
    }

    deinit {
        cleanUp()
    }
}
