//
//  FileSystemProviding.swift
//  RepoPrompt
//
//  Created by Eric Provencher on 2025-08-02.
//

import Foundation

/// Production-neutral seam for filesystem operations used by filesystem services.
public protocol FileSystemProviding {
    func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool
    func contentsOfDirectory(
        at url: URL,
        includingPropertiesForKeys keys: [URLResourceKey]?,
        options mask: FileManager.DirectoryEnumerationOptions
    ) throws -> [URL]
    func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any]
    func createDirectory(
        atPath path: String,
        withIntermediateDirectories createIntermediates: Bool,
        attributes: [FileAttributeKey: Any]?
    ) throws
    func createDirectory(
        at url: URL,
        withIntermediateDirectories createIntermediates: Bool,
        attributes: [FileAttributeKey: Any]?
    ) throws
    func removeItem(at url: URL) throws
    func moveItemToTrash(at url: URL) throws -> URL?
    func isWritableFile(atPath path: String) -> Bool
    func enumerator(
        at url: URL,
        includingPropertiesForKeys keys: [URLResourceKey]?,
        options mask: FileManager.DirectoryEnumerationOptions,
        errorHandler: ((URL, Error) -> Bool)?
    ) -> FileManager.DirectoryEnumerator?
    func contents(atPath path: String) -> Data?
}

extension FileManager: FileSystemProviding {
    public func moveItemToTrash(at url: URL) throws -> URL? {
        #if canImport(Darwin)
            var resultingItemURL: NSURL?
            try trashItem(at: url, resultingItemURL: &resultingItemURL)
            return resultingItemURL as URL?
        #else
            // No platform trash API off-Darwin: move into a Trash/files
            // directory under the user's data home (freedesktop layout on
            // Linux), which keeps the delete reversible.
            let trashFiles: URL
            #if os(Linux)
                let dataHome = ProcessInfo.processInfo.environment["XDG_DATA_HOME"]
                    .flatMap { $0.isEmpty ? nil : $0 }
                    .map { URL(fileURLWithPath: $0) }
                    ?? homeDirectoryForCurrentUser.appendingPathComponent(".local/share", isDirectory: true)
                trashFiles = dataHome.appendingPathComponent("Trash/files", isDirectory: true)
            #else
                let localAppData = ProcessInfo.processInfo.environment["LOCALAPPDATA"]
                    .flatMap { $0.isEmpty ? nil : $0 }
                    .map { URL(fileURLWithPath: $0) }
                    ?? homeDirectoryForCurrentUser.appendingPathComponent("AppData/Local", isDirectory: true)
                trashFiles = localAppData.appendingPathComponent("Trash/files", isDirectory: true)
            #endif
            try createDirectory(at: trashFiles, withIntermediateDirectories: true, attributes: nil)
            var destination = trashFiles.appendingPathComponent(url.lastPathComponent)
            if fileExists(atPath: destination.path) {
                destination = trashFiles.appendingPathComponent(
                    url.lastPathComponent + "." + UUID().uuidString
                )
            }
            try moveItem(at: url, to: destination)
            return destination
        #endif
    }
}
