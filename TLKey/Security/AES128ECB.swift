import Foundation
import CommonCrypto

enum CryptoCodecError: LocalizedError {
    case invalidHex
    case invalidKeyLength
    case invalidBlockAlignment
    case cryptFailed(CCCryptorStatus)

    var errorDescription: String? {
        switch self {
        case .invalidHex:
            return "十六进制数据格式非法"
        case .invalidKeyLength:
            return "AES 密钥长度必须为 16 字节（32 位 Hex）"
        case .invalidBlockAlignment:
            return "AES/ECB/NoPadding 数据长度必须为 16 字节整数倍"
        case .cryptFailed(let status):
            return "AES 加解密失败（状态码 \(status)）"
        }
    }
}

enum HexCodec {
    private static let hexChars = Array("0123456789ABCDEF".utf8)

    static func encode(_ data: Data) -> String {
        var bytes = [UInt8]()
        bytes.reserveCapacity(data.count * 2)
        for byte in data {
            bytes.append(hexChars[Int(byte >> 4)])
            bytes.append(hexChars[Int(byte & 0x0F)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func decode(_ hex: String) throws -> Data {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count % 2 == 0 else {
            throw CryptoCodecError.invalidHex
        }
        var out = Data(capacity: cleaned.count / 2)
        var index = cleaned.startIndex
        while index < cleaned.endIndex {
            let next = cleaned.index(index, offsetBy: 2)
            let pair = cleaned[index..<next]
            guard let byte = UInt8(pair, radix: 16) else {
                throw CryptoCodecError.invalidHex
            }
            out.append(byte)
            index = next
        }
        return out
    }
}

/// 与安卓版 PacketCodec 完全一致的 AES-128-ECB/NoPadding 编解码器
enum AES128ECB {
    static func encryptHex(keyHex: String, plainHex: String) throws -> Data {
        let key = try HexCodec.decode(keyHex)
        let plain = try HexCodec.decode(plainHex)
        return try crypt(operation: CCOperation(kCCEncrypt), key: key, input: plain)
    }

    static func decryptHex(keyHex: String, cipherData: Data) throws -> String {
        let key = try HexCodec.decode(keyHex)
        let plain = try crypt(operation: CCOperation(kCCDecrypt), key: key, input: cipherData)
        return HexCodec.encode(plain)
    }

    static func crypt(operation: CCOperation, key: Data, input: Data) throws -> Data {
        guard key.count == kCCKeySizeAES128 else {
            throw CryptoCodecError.invalidKeyLength
        }
        guard !input.isEmpty && input.count % kCCBlockSizeAES128 == 0 else {
            throw CryptoCodecError.invalidBlockAlignment
        }

        var outBuffer = Data(count: input.count)
        var outLength: size_t = 0

        let status = outBuffer.withUnsafeMutableBytes { outBytes in
            input.withUnsafeBytes { inBytes in
                key.withUnsafeBytes { keyBytes in
                    CCCrypt(
                        operation,
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionECBMode),
                        keyBytes.baseAddress,
                        key.count,
                        nil,
                        inBytes.baseAddress,
                        input.count,
                        outBytes.baseAddress,
                        outBytes.count,
                        &outLength
                    )
                }
            }
        }

        guard status == kCCSuccess else {
            throw CryptoCodecError.cryptFailed(status)
        }
        outBuffer.count = outLength
        return outBuffer
    }
}
