import Foundation
#if canImport(UniformTypeIdentifiers)
    import UniformTypeIdentifiers
#endif

/// Cross-platform MIME type, filename extension, and drop-type identifier helpers.
/// Delegates to `UniformTypeIdentifiers` on Apple platforms and uses a deterministic
/// static table on Linux/Windows.
public extension PlatformUTType {
    struct ExtensionInfo: Equatable, Sendable {
        public let preferredExtension: String?
        public let mimeType: String?
        public let localizedDescription: String?
        public let isImage: Bool

        public init(
            preferredExtension: String?,
            mimeType: String?,
            localizedDescription: String?,
            isImage: Bool
        ) {
            self.preferredExtension = preferredExtension
            self.mimeType = mimeType
            self.localizedDescription = localizedDescription
            self.isImage = isImage
        }
    }

    static func info(forFilenameExtension rawExtension: String) -> ExtensionInfo? {
        let ext = rawExtension
            .trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespacesAndNewlines))
            .lowercased()
        guard !ext.isEmpty else { return nil }
        #if canImport(UniformTypeIdentifiers)
            guard let type = UTType(filenameExtension: ext) else { return nil }
            return ExtensionInfo(
                preferredExtension: type.preferredFilenameExtension,
                mimeType: type.preferredMIMEType,
                localizedDescription: type.localizedDescription,
                isImage: type.conforms(to: .image)
            )
        #else
            if let entry = fallbackExtensionTable[ext] {
                return entry
            }
            return nil
        #endif
    }

    static func preferredImageMIMEType(forFilenameExtension rawExtension: String) -> String? {
        guard let entry = info(forFilenameExtension: rawExtension),
              let mime = entry.mimeType,
              mime.lowercased().hasPrefix("image/")
        else {
            return nil
        }
        return mime
    }

    static func acceptsDropTypeIdentifier(_ identifier: String) -> Bool {
        if identifier == "Apple PNG pasteboard type" || identifier == "NeXT TIFF v4.0 pasteboard type" {
            return true
        }
        #if canImport(UniformTypeIdentifiers)
            guard let type = UTType(identifier) else { return false }
            return type.conforms(to: .fileURL) || type.conforms(to: .image)
        #else
            let lower = identifier.lowercased()
            if lower == "public.file-url" || lower == "text/uri-list" || lower.hasPrefix("image/") {
                return true
            }
            return lower == "public.image"
                || lower == "public.png"
                || lower == "public.jpeg"
                || lower == "public.tiff"
                || lower == "public.heic"
                || lower == "org.webmproject.webp"
                || lower == "com.compuserve.gif"
        #endif
    }

    #if !canImport(UniformTypeIdentifiers)
        private static let fallbackExtensionTable: [String: ExtensionInfo] = [
            "png": ExtensionInfo(preferredExtension: "png", mimeType: "image/png", localizedDescription: "PNG image", isImage: true),
            "jpg": ExtensionInfo(preferredExtension: "jpeg", mimeType: "image/jpeg", localizedDescription: "JPEG image", isImage: true),
            "jpeg": ExtensionInfo(preferredExtension: "jpeg", mimeType: "image/jpeg", localizedDescription: "JPEG image", isImage: true),
            "gif": ExtensionInfo(preferredExtension: "gif", mimeType: "image/gif", localizedDescription: "GIF image", isImage: true),
            "webp": ExtensionInfo(preferredExtension: "webp", mimeType: "image/webp", localizedDescription: "WebP image", isImage: true),
            "heic": ExtensionInfo(preferredExtension: "heic", mimeType: "image/heic", localizedDescription: "HEIF image", isImage: true),
            "heif": ExtensionInfo(preferredExtension: "heif", mimeType: "image/heif", localizedDescription: "HEIF image", isImage: true),
            "tif": ExtensionInfo(preferredExtension: "tiff", mimeType: "image/tiff", localizedDescription: "TIFF image", isImage: true),
            "tiff": ExtensionInfo(preferredExtension: "tiff", mimeType: "image/tiff", localizedDescription: "TIFF image", isImage: true),
            "bmp": ExtensionInfo(preferredExtension: "bmp", mimeType: "image/bmp", localizedDescription: "BMP image", isImage: true),
            "avif": ExtensionInfo(preferredExtension: "avif", mimeType: "image/avif", localizedDescription: "AVIF image", isImage: true),
            "svg": ExtensionInfo(preferredExtension: "svg", mimeType: "image/svg+xml", localizedDescription: "SVG image", isImage: true),
            "pdf": ExtensionInfo(preferredExtension: "pdf", mimeType: "application/pdf", localizedDescription: "PDF document", isImage: false),
            "txt": ExtensionInfo(preferredExtension: "txt", mimeType: "text/plain", localizedDescription: "Plain Text Document", isImage: false),
            "md": ExtensionInfo(preferredExtension: "md", mimeType: "text/markdown", localizedDescription: "Markdown Document", isImage: false),
            "json": ExtensionInfo(preferredExtension: "json", mimeType: "application/json", localizedDescription: "JSON", isImage: false),
            "xml": ExtensionInfo(preferredExtension: "xml", mimeType: "application/xml", localizedDescription: "XML", isImage: false),
            "yaml": ExtensionInfo(preferredExtension: "yaml", mimeType: "application/x-yaml", localizedDescription: "YAML", isImage: false),
            "yml": ExtensionInfo(preferredExtension: "yaml", mimeType: "application/x-yaml", localizedDescription: "YAML", isImage: false),
            "csv": ExtensionInfo(preferredExtension: "csv", mimeType: "text/csv", localizedDescription: "CSV", isImage: false),
            "swift": ExtensionInfo(preferredExtension: "swift", mimeType: "text/x-swift", localizedDescription: "Swift Source", isImage: false),
            "py": ExtensionInfo(preferredExtension: "py", mimeType: "text/x-python", localizedDescription: "Python Script", isImage: false),
            "ts": ExtensionInfo(preferredExtension: "ts", mimeType: "text/typescript", localizedDescription: "TypeScript Source", isImage: false),
            "js": ExtensionInfo(preferredExtension: "js", mimeType: "text/javascript", localizedDescription: "JavaScript", isImage: false),
            "rs": ExtensionInfo(preferredExtension: "rs", mimeType: "text/rust", localizedDescription: "Rust Source", isImage: false),
            "go": ExtensionInfo(preferredExtension: "go", mimeType: "text/x-go", localizedDescription: "Go Source", isImage: false),
            "c": ExtensionInfo(preferredExtension: "c", mimeType: "text/x-c", localizedDescription: "C Source", isImage: false),
            "h": ExtensionInfo(preferredExtension: "h", mimeType: "text/x-c", localizedDescription: "C Header", isImage: false),
            "cpp": ExtensionInfo(preferredExtension: "cpp", mimeType: "text/x-c++", localizedDescription: "C++ Source", isImage: false),
            "sh": ExtensionInfo(preferredExtension: "sh", mimeType: "application/x-sh", localizedDescription: "Shell Script", isImage: false)
        ]
    #endif
}
