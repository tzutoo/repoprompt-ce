#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif
import Foundation
import RepoPromptC

public enum PlatformCryptoError: Error, Equatable, Sendable {
    case invalidByteCount(Int)
    case entropyUnavailable(code: Int32)
}

public enum PlatformCrypto {
    public static let sha256ByteCount = 32

    public static func sha1(_ data: Data) -> Data {
        Data(Insecure.SHA1.hash(data: data))
    }

    public static func sha256(_ data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }

    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        var hex = ""
        hex.reserveCapacity(64)
        for byte in digest {
            hex.append(Self.hexTable[Int(byte >> 4)])
            hex.append(Self.hexTable[Int(byte & 0x0F)])
        }
        return hex
    }

    public static func hmacSHA256(key: Data, message: Data) -> Data {
        let symmetricKey = SymmetricKey(data: key)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: symmetricKey)
        return Data(mac)
    }

    public static func randomBytes(count: Int) throws -> Data {
        guard count >= 0 else {
            throw PlatformCryptoError.invalidByteCount(count)
        }
        if count == 0 {
            return Data()
        }
        var bytes = Data(count: count)
        let status: Int32 = bytes.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else {
                return Int32(EINVAL)
            }
            return rpce_random_bytes(baseAddress, rawBuffer.count)
        }
        guard status == 0 else {
            throw PlatformCryptoError.entropyUnavailable(code: status)
        }
        return bytes
    }

    public static func randomHexToken(byteCount: Int = 16) throws -> String {
        let data = try randomBytes(count: byteCount)
        var hex = ""
        hex.reserveCapacity(data.count * 2)
        for byte in data {
            hex.append(Self.hexTable[Int(byte >> 4)])
            hex.append(Self.hexTable[Int(byte & 0x0F)])
        }
        return hex
    }

    /// Constant-time comparison for bearer tokens and MACs.
    public static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let lhsBytes = Array(lhs.utf8)
        let rhsBytes = Array(rhs.utf8)
        guard lhsBytes.count == rhsBytes.count else { return false }
        var diff: UInt8 = 0
        for index in 0 ..< lhsBytes.count {
            diff |= lhsBytes[index] ^ rhsBytes[index]
        }
        return diff == 0
    }

    fileprivate static let hexTable: [Character] = Array("0123456789abcdef")
}

public struct PlatformSHA256Hasher: Sendable {
    private var hasher = SHA256()

    public init() {}

    public mutating func update(data: Data) {
        hasher.update(data: data)
    }

    public func finalizeData() -> Data {
        Data(hasher.finalize())
    }

    public func finalizeHex() -> String {
        let digest = hasher.finalize()
        var hex = ""
        hex.reserveCapacity(64)
        for byte in digest {
            hex.append(PlatformCrypto.hexTable[Int(byte >> 4)])
            hex.append(PlatformCrypto.hexTable[Int(byte & 0x0F)])
        }
        return hex
    }
}
