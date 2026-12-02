import Foundation
import Security

/// 基于苹果原生 Security 框架的本地安全存储（无需付费 Keychain Sharing Entitlement）
final class KeychainStore {
    static let shared = KeychainStore()

    private let service = "com.ywpc.tlkey.ios.keychain"

    enum Key: String {
        case authToken = "tailg.auth.token"
        case authUid = "tailg.auth.uid"
        case authPhone = "tailg.auth.phone"
        case deviceMacCode = "tailg.device.mac_code"
        case protocol78Key = "tailg.key.78"
        case protocol85BB = "tailg.key.85.bb"
        case protocol85JW = "tailg.key.85.jw"
        case protocol85JD = "tailg.key.85.jd"
        case protocol85AX = "tailg.key.85.ax"
        case protocol85HJ = "tailg.key.85.hj"
        case protocol85XL = "tailg.key.85.xl"
        case protocol85YY = "tailg.key.85.yy"
    }

    func string(for key: Key) -> String? {
        string(forRawKey: key.rawValue)
    }

    func set(_ value: String?, for key: Key) {
        set(value, forRawKey: key.rawValue)
    }

    func string(forRawKey account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let str = String(data: data, encoding: .utf8) else {
            return nil
        }
        return str
    }

    func set(_ value: String?, forRawKey account: String) {
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        guard let value, !value.isEmpty, let data = value.data(using: .utf8) else {
            return
        }

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            // 允许锁屏后台唤醒时安全读取蓝牙凭据与协议密钥
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    func clearAuth() {
        set(nil, for: .authToken)
        set(nil, for: .authUid)
    }
}
