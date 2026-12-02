import Foundation

/// 旧版 78 帧协议（modelType = 1 / 2）
final class Protocol78: VehicleProtocol {
    static let tokenRequestPlain = "780000002D1A683D48271A18316E471A"
    static let tokenReplyPrefix = "78000000"
    private static let commandPrefix = "7803C2"
    private static let filler = "11111111111111"

    let family: ProtocolFamily = .legacy78
    let requiresLogin: Bool = false
    private let aesKeyHex: String

    init(aesKeyHex: String) throws {
        let cleaned = aesKeyHex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count == 32, cleaned.allSatisfy(\.isHexDigit) else {
            throw ProtocolError("78 帧 AES 密钥长度必须为 32 位十六进制")
        }
        self.aesKeyHex = cleaned
    }

    func buildTokenRequest() throws -> Data {
        try AES128ECB.encryptHex(keyHex: aesKeyHex, plainHex: Self.tokenRequestPlain)
    }

    func buildLogin(token: String, credential: BleCredential) throws -> Data? {
        nil
    }

    func buildCommand(action: ControlAction, token: String) throws -> Data {
        guard token.count == 8 else {
            throw ProtocolError("BLE token 长度异常")
        }
        let cmd: String
        switch action {
        case .powerOn: cmd = "06"
        case .powerOff: cmd = "07"
        case .lock: cmd = "01"
        case .unlock: cmd = "02"
        case .seat: cmd = "05"
        case .find: cmd = "08"
        }
        let plain = Self.commandPrefix + cmd + "00" + Self.filler + token
        return try AES128ECB.encryptHex(keyHex: aesKeyHex, plainHex: plain)
    }

    func parseIncoming(data: Data) throws -> ProtocolEvent {
        let hex = try AES128ECB.decryptHex(keyHex: aesKeyHex, cipherData: data)
        if hex.hasPrefix(Self.tokenReplyPrefix) {
            return .token(try AuthCodec.tokenFrom(hex))
        }

        // 先判成功：断电成功 07FF0B02 同样以 07FF 开头
        let successAction: ControlAction?
        if hex.hasPrefix("060B02") { successAction = .powerOn }
        else if hex.hasPrefix("07FF0B02") { successAction = .powerOff }
        else if hex.hasPrefix("010B01") { successAction = .lock }
        else if hex.hasPrefix("020B02") { successAction = .unlock }
        else if hex.hasPrefix("0501") { successAction = .seat }
        else if hex.hasPrefix("0801") { successAction = .find }
        else { successAction = nil }

        if let action = successAction {
            return .ack(action: action, success: true, raw: hex)
        }

        let failureAction: ControlAction?
        if hex.hasPrefix("06FF") { failureAction = .powerOn }
        else if hex.hasPrefix("07FF") { failureAction = .powerOff }
        else if hex.hasPrefix("01FF") { failureAction = .lock }
        else if hex.hasPrefix("02FF") { failureAction = .unlock }
        else if hex.hasPrefix("05FF") { failureAction = .seat }
        else if hex.hasPrefix("08FF") { failureAction = .find }
        else { failureAction = nil }

        if let action = failureAction {
            return .ack(action: action, success: false, raw: hex)
        }

        return .unknown(hex)
    }
}
