import Foundation
import RepoPromptAgentProviderContracts
import RepoPromptDomainRuntime
import RepoPromptPlatform

/// In-memory image payload for the pi RPC prompt. Callers encode composer
/// attachments before crossing into the pi session controller. This stays out
/// of the shared native-runtime contract because Claude and Codex sends are text-only.
package struct NativeAgentRuntimeImage: Equatable {
    package let data: Data
    package let mimeType: String

    package init(data: Data, mimeType: String) {
        self.data = data
        self.mimeType = mimeType
    }
}

/// Pi-only prompt send. The shared `NativeAgentRuntimeControlling` send stays text-only.
package protocol PiNativeImagePromptSending: Actor {
    func sendUserMessage(_ text: String, configuration: NativeAgentRuntimeConfigurationProof, images: [NativeAgentRuntimeImage]) async throws -> UUID
}

/// Encodes composer image attachments into pi RPC `ImageContent` payloads.
///
/// RPCE stores attachments as local files or URLs. pi RPC wants base64 + mimeType.
/// Keep this encoder independent of the session actor so tests can cover the
/// file/mime/size rules without launching pi.
package enum PiPromptImageEncoder {
    package static let maximumBytesPerImage = 8 * 1024 * 1024
    package static let maximumImageCount = 8

    package enum EncoderError: Error, LocalizedError, Equatable {
        case emptyAttachmentList
        case tooManyImages(count: Int)
        case unsupportedSource(String)
        case unreadableFile(String)
        case emptyFile(String)
        case tooLarge(path: String, byteCount: Int)
        case unsupportedType(String)
        case remoteURLNotSupported(String)

        package var errorDescription: String? {
            switch self {
            case .emptyAttachmentList:
                "No image attachments were provided."
            case let .tooManyImages(count):
                "pi accepts at most \(maximumImageCount) images per turn (\(count) attached)."
            case let .unsupportedSource(detail):
                "Unsupported image attachment: \(detail)"
            case let .unreadableFile(path):
                "Could not read image file: \(path)"
            case let .emptyFile(path):
                "Image file is empty: \(path)"
            case let .tooLarge(path, byteCount):
                "Image is too large (\(byteCount) bytes, max \(maximumBytesPerImage)): \(path)"
            case let .unsupportedType(path):
                "Unsupported image type for pi: \(path). Use PNG, JPEG, GIF, or WebP."
            case let .remoteURLNotSupported(url):
                "pi image prompts currently support local files, not remote URLs (\(url))."
            }
        }
    }

    package static func encode(_ attachments: [AgentFileAttachment]) throws -> [NativeAgentRuntimeImage] {
        let images = attachments.filter { $0.kind == .image }
        guard !images.isEmpty else { return [] }
        guard images.count <= maximumImageCount else {
            throw EncoderError.tooManyImages(count: images.count)
        }
        return try images.map(encode)
    }

    package static func encode(_ attachment: AgentFileAttachment) throws -> NativeAgentRuntimeImage {
        switch attachment.source {
        case let .url(rawURL):
            throw EncoderError.remoteURLNotSupported(rawURL)
        case let .localFile(path):
            let expanded = (path as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded)
            let mimeType = try mimeType(for: url)
            let data: Data
            do {
                data = try Data(contentsOf: url, options: [.mappedIfSafe])
            } catch {
                throw EncoderError.unreadableFile(url.path)
            }
            guard !data.isEmpty else {
                throw EncoderError.emptyFile(url.path)
            }
            guard data.count <= maximumBytesPerImage else {
                throw EncoderError.tooLarge(path: url.path, byteCount: data.count)
            }
            return NativeAgentRuntimeImage(data: data, mimeType: mimeType)
        }
    }

    package static func mimeType(for url: URL) throws -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "png":
            return "image/png"
        case "jpg", "jpeg", "jpe", "jfif":
            return "image/jpeg"
        case "gif":
            return "image/gif"
        case "webp":
            return "image/webp"
        default:
            if let mime = PlatformUTType.preferredImageMIMEType(forFilenameExtension: ext),
               ["image/png", "image/jpeg", "image/gif", "image/webp"].contains(mime.lowercased())
            {
                return mime.lowercased()
            }
            throw EncoderError.unsupportedType(url.path)
        }
    }
}
