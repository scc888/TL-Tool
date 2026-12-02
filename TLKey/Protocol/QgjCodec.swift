import Foundation

enum QgjVariant: CaseIterable, Equatable {
    case v1
    case v2
    case gps
}

struct QgjFrame: Equatable {
    let variant: QgjVariant
    let commandId: Int
    let payload: Data
    let errorCode: Int?
}

/// QGJ（Kuyi SDK，modelType = 8 / 283）帧编解码，无需 AES 密钥
enum QgjCodec {
    static let cmdV1Login = 4098
    static let cmdV1SetStatus = 8193
    static let cmdV1Bind = 20481

    static let cmdV2Login = 4097
    static let cmdV2SetStatus = 4098
    static let cmdV2Bind = 4096

    static let cmdGpsQueryImei = 12377
    static let cmdGpsCustomDataGet = 13825
    static let cmdEcuGpsConnectLocal = 8482
    static let cmdGpsSetStatus = 12373

    private static let headerV1: UInt8 = 0xA5
    private static let headerV2: UInt8 = 0xA7
    private static let headerGps: UInt8 = 0xA6

    static func opCode(for action: ControlAction) -> UInt8 {
        switch action {
        case .unlock: return 1
        case .lock: return 2
        case .powerOn: return 3
        case .powerOff: return 4
        case .seat: return 7
        case .find: return 8
        }
    }

    static func frame(variant: QgjVariant, commandId: Int, payload: Data) -> Data {
        let header: UInt8
        switch variant {
        case .v1: header = headerV1
        case .v2: header = headerV2
        case .gps: header = headerGps
        }

        let lengthField = (variant == .v2) ? (payload.count + 2) : (payload.count + 6)
        var out = Data(capacity: 6 + payload.count)
        out.append(header)
        out.append(0x00)
        out.append(UInt8((lengthField >> 8) & 0xFF))
        out.append(UInt8(lengthField & 0xFF))
        out.append(UInt8((commandId >> 8) & 0xFF))
        out.append(UInt8(commandId & 0xFF))
        out.append(payload)
        return out
    }

    static func parse(_ data: Data) -> QgjFrame? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { return nil }

        let variant: QgjVariant
        switch bytes[0] {
        case headerV1: variant = .v1
        case headerV2: variant = .v2
        case headerGps: variant = .gps
        default: return nil
        }

        if variant == .v2 {
            let statusNibble = Int((bytes[1] >> 4) & 0x0F)
            if statusNibble != 0 {
                let err = (1...6).contains(statusNibble) ? -statusNibble : -255
                return QgjFrame(variant: variant, commandId: -1, payload: Data(), errorCode: err)
            }
        } else if variant == .gps {
            let statusNibble = Int(bytes[1] & 0x0F)
            if (1...5).contains(statusNibble) {
                return QgjFrame(
                    variant: variant,
                    commandId: -1,
                    payload: Data(),
                    errorCode: statusNibble == 3 ? -3 : -1
                )
            }
        }

        guard bytes.count >= 6 else { return nil }
        let lengthField = (Int(bytes[2]) << 8) | Int(bytes[3])
        let validLength = (variant == .v2) ? (lengthField == bytes.count - 4) : (lengthField == bytes.count)
        guard validLength else { return nil }

        let commandId = (Int(bytes[4]) << 8) | Int(bytes[5])
        if variant == .v1 && ((commandId >> 12) & 0x0F) == 0x0F {
            let err = (commandId == 0xF001) ? -3 : -1
            return QgjFrame(variant: variant, commandId: commandId, payload: Data(), errorCode: err)
        }

        let payload = bytes.count > 6 ? Data(bytes[6..<bytes.count]) : Data()
        return QgjFrame(variant: variant, commandId: commandId, payload: payload, errorCode: nil)
    }

    static func uint32Bytes(decimal: String, label: String) throws -> Data {
        let trimmed = decimal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let int64Val = Int64(trimmed) else {
            throw ProtocolError("QGJ \(label) 不是十进制整数")
        }
        let bits = UInt32(truncatingIfNeeded: int64Val)
        return Data([
            UInt8((bits >> 24) & 0xFF),
            UInt8((bits >> 16) & 0xFF),
            UInt8((bits >> 8) & 0xFF),
            UInt8(bits & 0xFF)
        ])
    }

    static func loginPayload(password: String, uid: String, variant: QgjVariant) throws -> Data {
        let pwdBytes = try uint32Bytes(decimal: password, label: "密码")
        if variant == .v1 {
            return pwdBytes
        }
        let uidBytes = try uint32Bytes(decimal: uid, label: "uid")
        return pwdBytes + uidBytes
    }

    static func controlPayload(action: ControlAction) -> Data {
        Data([opCode(for: action)])
    }

    static func statusOk(_ payload: Data) -> Bool {
        guard let first = payload.first else { return false }
        return first == 1
    }

    /// 从 iOS CBAdvertisementDataManufacturerDataKey（首 2 字节可能为 Company ID）或原始广播中提取 6 字节身份 MAC
    static func extractIdentityMacCandidates(manufacturerData: Data?) -> [String] {
        guard let data = manufacturerData, data.count >= 6 else { return [] }
        let bytes = [UInt8](data)
        var candidates = [String]()

        // 原始 6 字节（无 Company ID）或尾部 6 字节（8/10 字节含 Company ID）
        if bytes.count == 6 {
            candidates.append(bytes.map { String(format: "%02X", $0) }.joined())
        } else if bytes.count == 8 {
            candidates.append(bytes[2..<8].map { String(format: "%02X", $0) }.joined())
            candidates.append(bytes[0..<6].map { String(format: "%02X", $0) }.joined())
        } else if bytes.count >= 10 {
            let tail6 = bytes[(bytes.count - 6)..<bytes.count]
            candidates.append(tail6.map { String(format: "%02X", $0) }.joined())
        } else {
            let fullHex = HexCodec.encode(data)
            candidates.append(fullHex)
        }
        return Array(Set(candidates))
    }
}

final class QgjProtocolMarker: VehicleProtocol {
    let family: ProtocolFamily = .qgj
    let requiresLogin: Bool = true

    func buildTokenRequest() throws -> Data {
        throw ProtocolError("QGJ 协议不使用 BLE token")
    }

    func buildLogin(token: String, credential: BleCredential) throws -> Data? {
        throw ProtocolError("QGJ 登录由专用 GATT 通道处理")
    }

    func buildCommand(action: ControlAction, token: String) throws -> Data {
        throw ProtocolError("QGJ 控制帧由专用 GATT 通道处理")
    }

    func parseIncoming(data: Data) throws -> ProtocolEvent {
        .unknown("QGJ")
    }
}
