import Foundation

/// 协议密钥读取与车型协议选择器：
/// 优先读取用户在 App「设置 -> 协议密钥配置」中填入的 Keychain 值，次选 Info.plist 编译注入值，最后回退内置默认常量。
/// QGJ 车型（8 / 283）无需任何密钥。
enum ProtocolKeys {
    struct KeySlot: Identifiable {
        let id: String
        let title: String
        let modelTypesText: String
        let keychainKey: KeychainStore.Key
        let infoPlistKey: String
        let defaultHex: String
    }

    static let allSlots: [KeySlot] = [
        KeySlot(id: "78", title: "78 帧通用密钥", modelTypesText: "modelType 1, 2 (KKS/YJ)", keychainKey: .protocol78Key, infoPlistKey: "TLKeyProtocol78Key", defaultHex: "3A60432A5C01211F291E0F4E0C132825"),
        KeySlot(id: "85_bb", title: "85 帧 · BB", modelTypesText: "modelType 3, 401", keychainKey: .protocol85BB, infoPlistKey: "TLKeyProtocol85BB", defaultHex: "1AF78CD35BE92F4CA06DB89EC2D7EF01"),
        KeySlot(id: "85_jw", title: "85 帧 · JW/C39", modelTypesText: "modelType 10, 14, 928", keychainKey: .protocol85JW, infoPlistKey: "TLKeyProtocol85JW", defaultHex: "1AF78CD35BE92F4CA06DB89E6F8B39A5"),
        KeySlot(id: "85_jd", title: "85 帧 · JD", modelTypesText: "modelType 1501", keychainKey: .protocol85JD, infoPlistKey: "TLKeyProtocol85JD", defaultHex: "1AF78CD35BE92F4CA06DB89E5F3D2A8C"),
        KeySlot(id: "85_ax", title: "85 帧 · AX", modelTypesText: "modelType 1601", keychainKey: .protocol85AX, infoPlistKey: "TLKeyProtocol85AX", defaultHex: "1AF78CD35BE92F4CA06DB89E7C4B1E6A"),
        KeySlot(id: "85_hj", title: "85 帧 · HJ", modelTypesText: "modelType 1701", keychainKey: .protocol85HJ, infoPlistKey: "TLKeyProtocol85HJ", defaultHex: "1AF78CD35BE92F4CA06DB89E9E6C4B1A"),
        KeySlot(id: "85_xl", title: "85 帧 · XL", modelTypesText: "modelType 2103", keychainKey: .protocol85XL, infoPlistKey: "TLKeyProtocol85XL", defaultHex: "1AF78CD35BE92F4CA06DB89E1E6C8A9A"),
        KeySlot(id: "85_yy", title: "85 帧 · YY", modelTypesText: "modelType 2201", keychainKey: .protocol85YY, infoPlistKey: "TLKeyProtocol85YY", defaultHex: "1AF78CD35BE92F4CA06DB89E2A8C3F5D")
    ]

    static func resolve(_ slot: KeySlot) -> String? {
        if let fromKeychain = KeychainStore.shared.string(for: slot.keychainKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
           isValidHex32(fromKeychain) {
            return fromKeychain.uppercased()
        }
        if let fromPlist = Bundle.main.object(forInfoDictionaryKey: slot.infoPlistKey) as? String {
            let trimmed = fromPlist.trimmingCharacters(in: .whitespacesAndNewlines)
            if isValidHex32(trimmed) {
                return trimmed.uppercased()
            }
        }
        if isValidHex32(slot.defaultHex) {
            return slot.defaultHex.uppercased()
        }
        return nil
    }

    static func legacy78() -> String? {
        resolve(allSlots[0])
    }

    static func new85(for modelType: Int) -> String? {
        let id: String?
        switch modelType {
        case 3, 401: id = "85_bb"
        case 10, 14, 928: id = "85_jw"
        case 1501: id = "85_jd"
        case 1601: id = "85_ax"
        case 1701: id = "85_hj"
        case 2103: id = "85_xl"
        case 2201: id = "85_yy"
        default: id = nil
        }
        guard let id, let slot = allSlots.first(where: { $0.id == id }) else { return nil }
        return resolve(slot)
    }

    static func isValidHex32(_ text: String) -> Bool {
        text.count == 32 && text.allSatisfy(\.isHexDigit)
    }
}

enum ProtocolSelector {
    static let legacy78Types: Set<Int> = [1, 2]
    static let new85Types: Set<Int> = [3, 10, 14, 401, 928, 1501, 1601, 1701, 2103, 2201]
    static let qgjTypes: Set<Int> = [8, 283]

    static func family(for modelType: Int) -> ProtocolFamily? {
        if legacy78Types.contains(modelType) { return .legacy78 }
        if new85Types.contains(modelType) { return .new85 }
        if qgjTypes.contains(modelType) { return .qgj }
        return nil
    }

    static func create(for modelType: Int) throws -> VehicleProtocol {
        guard let family = family(for: modelType) else {
            throw ProtocolError("暂不支持该车型蓝牙控车（modelType=\(modelType)）")
        }
        switch family {
        case .qgj:
            return QgjProtocolMarker()
        case .legacy78:
            guard let key = ProtocolKeys.legacy78() else {
                throw ProtocolError("该车为 78 帧协议（modelType=\(modelType)），请先在「设置 -> 协议密钥配置」填入 78 帧 AES 密钥")
            }
            return try Protocol78(aesKeyHex: key)
        case .new85:
            guard let key = ProtocolKeys.new85(for: modelType) else {
                throw ProtocolError("该车为 85 帧协议（modelType=\(modelType)），请先在「设置 -> 协议密钥配置」填入对应 32 位 AES 密钥")
            }
            return try Protocol85(aesKeyHex: key)
        }
    }
}
