import Foundation

/// 新版 85 帧协议（modelType = 3 / 10 / 14 / 401 / 928 / 1501 / 1601 / 1701 / 2103 / 2201）
final class Protocol85: VehicleProtocol {
    static let tokenRequestPlain = "850000002EC97FA3518DBFE04A6F5B12"
    static let tokenReplyPrefix = "85000000"
    static let loginHeader = "850A4A11"
    static let authReplyPrefix = "8503B511"

    private static let commandPowerOn = "85034A2200123456789ABCDE"
    private static let commandPowerOff = "85034A2300123456789ABCDE"
    private static let commandLock = "85034A2000123456789ABCDE"
    private static let commandUnlock = "85034A2100123456789ABCDE"
    private static let commandSeat = "85034A2400123456789ABCDE"
    private static let commandFind = "85034A2500123456789ABCDE"

    private static let replyLock = "8503B520"
    private static let replyUnlock = "8503B521"
    private static let replyPowerOn = "8503B522"
    private static let replyPowerOff = "8503B523"
    private static let replySeat = "8503B524"
    private static let replyFind = "8503B525"

    let family: ProtocolFamily = .new85
    let requiresLogin: Bool = true
    private let aesKeyHex: String

    init(aesKeyHex: String) throws {
        let cleaned = aesKeyHex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count == 32, cleaned.allSatisfy(\.isHexDigit) else {
            throw ProtocolError("85 帧 AES 密钥长度必须为 32 位十六进制")
        }
        self.aesKeyHex = cleaned
    }

    func buildTokenRequest() throws -> Data {
        try AES128ECB.encryptHex(keyHex: aesKeyHex, plainHex: Self.tokenRequestPlain)
    }

    func buildLogin(token: String, credential: BleCredential) throws -> Data? {
        guard token.count == 8 else {
            throw ProtocolError("BLE token 长度异常")
        }
        let password: String
        if credential.isShared {
            guard let child = credential.childPassword, !child.isEmpty else {
                throw ProtocolError("共享车辆缺少子密码")
            }
            password = child
        } else {
            guard !credential.password.isEmpty else {
                throw ProtocolError("缺少车辆蓝牙密码")
            }
            password = credential.password
        }
        let plain = try Self.loginHeader + AuthCodec.hex8(password) + AuthCodec.hex8(credential.uid) + token
        return try AES128ECB.encryptHex(keyHex: aesKeyHex, plainHex: plain)
    }

    func buildCommand(action: ControlAction, token: String) throws -> Data {
        guard token.count == 8 else {
            throw ProtocolError("BLE token 长度异常")
        }
        let prefix: String
        switch action {
        case .powerOn: prefix = Self.commandPowerOn
        case .powerOff: prefix = Self.commandPowerOff
        case .lock: prefix = Self.commandLock
        case .unlock: prefix = Self.commandUnlock
        case .seat: prefix = Self.commandSeat
        case .find: prefix = Self.commandFind
        }
        return try AES128ECB.encryptHex(keyHex: aesKeyHex, plainHex: prefix + token)
    }

    func parseIncoming(data: Data) throws -> ProtocolEvent {
        let hex = try AES128ECB.decryptHex(keyHex: aesKeyHex, cipherData: data)
        if hex.hasPrefix(Self.tokenReplyPrefix) {
            return .token(try AuthCodec.tokenFrom(hex))
        }
        if hex.hasPrefix(Self.authReplyPrefix) {
            return (try AuthCodec.statusFrom(hex)) == "01" ? .authSuccess : .authFailed
        }
        if hex.hasPrefix(Self.replyPowerOn) { return try ack(.powerOn, hex: hex) }
        if hex.hasPrefix(Self.replyPowerOff) { return try ack(.powerOff, hex: hex) }
        if hex.hasPrefix(Self.replyLock) { return try ack(.lock, hex: hex) }
        if hex.hasPrefix(Self.replyUnlock) { return try ack(.unlock, hex: hex) }
        if hex.hasPrefix(Self.replyFind) { return try ack(.find, hex: hex) }
        if hex.hasPrefix(Self.replySeat) { return try ack(.seat, hex: hex) }
        return .unknown(hex)
    }

    private func ack(_ action: ControlAction, hex: String) throws -> ProtocolEvent {
        let ok = (try AuthCodec.statusFrom(hex)) == "01"
        return .ack(action: action, success: ok, raw: hex)
    }
}
