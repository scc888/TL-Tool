import Foundation

/// 生成并持久化与官方 MacCodeUtils 格式一致的 33 位设备标识（存入 Keychain 跨重装稳定保留）
enum DeviceIdentifier {
    static func macCode() -> String {
        if let existing = KeychainStore.shared.string(for: .deviceMacCode), !existing.isEmpty {
            return existing
        }
        let generated = "2" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        KeychainStore.shared.set(generated, for: .deviceMacCode)
        return generated
    }
}
