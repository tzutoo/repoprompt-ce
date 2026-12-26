#if canImport(Darwin)
    import Darwin
#endif
import Foundation
import RepoPromptC

package extension DomainWorkspaceStoragePath {
    /// Outstanding writes still carry the old name. Neither spelling may hide prior history.
    static func permitsRename(id: UUID, name: String, to newName: String, document: URL) -> Bool {
        let directory = document.deletingLastPathComponent().standardizedFileURL
        let outgoing = SecondaryHistory(id: id, name: name, registered: directory, correctingName: true)
        let incoming = SecondaryHistory(id: id, name: newName, registered: directory)
        return outgoing.permitsRename && incoming.permitsRename
    }

    /// Earlier writers interpolated the untrimmed display name, including slashes.
    /// Neither spelling can ever supply a transcript or a save destination.
    struct SecondaryHistory: Equatable {
        private let registered: URL
        private let candidates: [String]

        package init(id: UUID, name: String, registered: URL) {
            self.init(id: id, name: name, registered: registered, correctingName: false)
        }

        fileprivate init(id: UUID, name: String, registered: URL, correctingName: Bool) {
            self.registered = registered
            let sanitized = DomainWorkspaceStoragePath.directoryName(name: name, id: id)
            var raw = DomainWorkspaceStoragePath.rawDirectoryName(name: name, id: id)
            if correctingName, !sanitized.utf8.elementsEqual(raw.utf8) {
                // A legacy writer treated "." as the current directory. Probe that location
                // only to veto a correction. Never resolve ".." against the storage root.
                let parts = Self.components(raw)
                if parts.contains("..") {
                    raw = sanitized
                } else if parts.contains(".") {
                    raw = parts.filter { $0 != "." }.joined(separator: "/")
                }
            }
            let names = sanitized.utf8.elementsEqual(raw.utf8) ? [sanitized] : [sanitized, raw]
            candidates = names.filter { !$0.utf8.elementsEqual(registered.lastPathComponent.utf8) }
        }

        package func contains(folder: String, filename: String? = nil) throws -> Bool {
            try matches(folder: folder) { directory in
                guard let filename else { return true }
                guard Self.validComponent(filename) else { throw CocoaError(.fileReadUnknown) }
                var entry = rpce_stat_t()
                if rpce_fstatat_fd(directory, filename, 0, &entry) == 0 {
                    guard entry.st_mode & UInt32(S_IFMT) == UInt32(S_IFREG) else { throw CocoaError(.fileReadUnknown) }
                    return true
                }
                guard errno == ENOENT else { throw CocoaError(.fileReadUnknown) }
                return false
            }
        }

        package static func validComponent(_ name: String) -> Bool {
            !name.isEmpty && name != "." && name != ".." && !name.utf8.contains(0) && !name.utf8.contains(UInt8(ascii: "/"))
        }

        fileprivate var permitsRename: Bool {
            do {
                for (folder, prefix) in [("AgentSessions", "AgentSession-"), ("Chats", "ChatSession-")] {
                    if try matches(folder: folder, check: { try Self.containsTranscript($0, prefix: prefix) }) { return false }
                }
                return true
            } catch { return false }
        }

        private static func components(_ name: String) -> [String] {
            name.utf8.split(separator: UInt8(ascii: "/")).map { String(decoding: $0, as: UTF8.self) }
        }

        private func matches(folder: String, check: (Int32) throws -> Bool) throws -> Bool {
            guard !candidates.isEmpty else { return false }
            guard Self.validComponent(folder) else { throw CocoaError(.fileReadUnknown) }
            let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC
            let root = rpce_open_at(AT_FDCWD, registered.deletingLastPathComponent().path, flags | O_NOFOLLOW, 0)
            guard root >= 0 else { throw CocoaError(.fileReadUnknown) }
            defer { rpce_close_fd(root) }
            var primary = rpce_stat_t()
            let exists = rpce_fstatat_fd(root, registered.lastPathComponent, 0, &primary) == 0
            if exists {
                guard primary.st_mode & UInt32(S_IFMT) == UInt32(S_IFDIR) else { throw CocoaError(.fileReadUnknown) }
            } else if errno != ENOENT {
                throw CocoaError(.fileReadUnknown)
            }

            for name in candidates {
                // POSIX treats repeated separators as one. Keep dot components for rejection
                // and preserve every slash in the separately sanitized spelling.
                let parts = Self.components(name)
                guard parts.allSatisfy(Self.validComponent) else {
                    throw CocoaError(.fileReadUnknown)
                }
                // O_NOFOLLOW_ANY (all components) is macOS-only; elsewhere
                // O_NOFOLLOW covers the final component, so walk intermediates
                // explicitly to reject a linked ancestor the same way.
                #if canImport(Darwin)
                    let relative = parts.count > 1 ? parts.joined(separator: "/") : name
                    let other = openat(root, relative, flags | O_NOFOLLOW_ANY)
                    if other < 0, errno == ENOENT { continue }
                    guard other >= 0 else { throw CocoaError(.fileReadUnknown) }
                    defer { rpce_close_fd(other) }
                #else
                    var walked = root
                    var missing = false
                    for part in parts {
                        let next = rpce_open_at(walked, part, flags | O_NOFOLLOW, 0)
                        if next < 0 {
                            if errno == ENOENT { missing = true
                                break
                            }
                            if walked != root { rpce_close_fd(walked) }
                            throw CocoaError(.fileReadUnknown)
                        }
                        if walked != root { rpce_close_fd(walked) }
                        walked = next
                    }
                    if missing {
                        if walked != root { rpce_close_fd(walked) }
                        continue
                    }
                    let other = walked
                    defer { rpce_close_fd(other) }
                #endif
                var identity = rpce_stat_t()
                guard rpce_fstat_fd(other, &identity) == 0 else { throw CocoaError(.fileReadUnknown) }
                if exists, primary.st_dev == identity.st_dev, primary.st_ino == identity.st_ino { continue }
                let child = rpce_open_at(other, folder, flags | O_NOFOLLOW, 0)
                if child < 0, errno == ENOENT { continue }
                guard child >= 0 else { throw CocoaError(.fileReadUnknown) }
                defer { rpce_close_fd(child) }
                if try check(child) { return true }
            }
            return false
        }

        /// Only rename needs a listing. Stop on the first potential transcript.
        private static func containsTranscript(_ directory: Int32, prefix: String) throws -> Bool {
            var entryCount = 0
            guard let entryNames = rpce_list_dir_names(directory, &entryCount) else {
                throw CocoaError(.fileReadUnknown)
            }
            defer { rpce_free_string_list(entryNames, entryCount) }
            for index in 0 ..< entryCount {
                let name = String(cString: entryNames[index]!)
                if name.hasPrefix(prefix), name.lowercased().hasSuffix(".json") { return true }
            }
            return false
        }
    }
}
