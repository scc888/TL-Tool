import Foundation

enum ControlAction: String, CaseIterable, Codable, Identifiable {
    case unlock = "UNLOCK"
    case lock = "LOCK"
    case powerOn = "POWER_ON"
    case powerOff = "POWER_OFF"
    case seat = "SEAT"
    case find = "FIND"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unlock: return "撤防开锁"
        case .lock: return "设防上锁"
        case .powerOn: return "点火上电"
        case .powerOff: return "熄火断电"
        case .seat: return "开启座桶"
        case .find: return "寻车鸣笛"
        }
    }

    var systemImage: String {
        switch self {
        case .unlock: return "lock.open.fill"
        case .lock: return "lock.fill"
        case .powerOn: return "bolt.fill"
        case .powerOff: return "power"
        case .seat: return "archivebox.fill"
        case .find: return "speaker.wave.3.fill"
        }
    }

    /// 是否属于“关电动车”动作（成功时立即触发停车位置记录）
    var triggersParkingRecord: Bool {
        self == .powerOff || self == .lock
    }
}

enum ProtocolFamily: String, Codable {
    case legacy78
    case new85
    case qgj
}

struct BleCredential: Equatable {
    let password: String
    let uid: String
    let isShared: Bool
    let childPassword: String?

    init(password: String, uid: String, isShared: Bool = false, childPassword: String? = nil) {
        self.password = password
        self.uid = uid
        self.isShared = isShared
        self.childPassword = childPassword
    }
}

enum ProtocolEvent: Equatable {
    case token(String)
    case authSuccess
    case authFailed
    case ack(action: ControlAction, success: Bool, raw: String)
    case unknown(String)
}

struct ProtocolError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum AuthCodec {
    /// 官方：String.format("%08x", Integer.parseInt(value)).toUpperCase()
    static func hex8(_ decimal: String) throws -> String {
        let trimmed = decimal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int64(trimmed), value >= 0, value <= Int64(UInt32.max) else {
            throw ProtocolError("蓝牙凭据不是有效的非负整数")
        }
        return String(format: "%08X", UInt32(truncatingIfNeeded: value))
    }

    static func tokenFrom(_ hex: String) throws -> String {
        guard hex.count >= 16 else {
            throw ProtocolError("BLE token 帧长度异常")
        }
        let start = hex.index(hex.startIndex, offsetBy: 8)
        let end = hex.index(hex.startIndex, offsetBy: 16)
        return String(hex[start..<end])
    }

    static func statusFrom(_ hex: String) throws -> String {
        guard hex.count >= 10 else {
            throw ProtocolError("BLE 状态帧长度异常")
        }
        let start = hex.index(hex.startIndex, offsetBy: 8)
        let end = hex.index(hex.startIndex, offsetBy: 10)
        return String(hex[start..<end])
    }
}

protocol VehicleProtocol {
    var family: ProtocolFamily { get }
    var requiresLogin: Bool { get }

    func buildTokenRequest() throws -> Data
    func buildLogin(token: String, credential: BleCredential) throws -> Data?
    func buildCommand(action: ControlAction, token: String) throws -> Data
    func parseIncoming(data: Data) throws -> ProtocolEvent
}
