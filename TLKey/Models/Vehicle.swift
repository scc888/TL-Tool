import Foundation

/// 车辆模型：同时兼容「台铃官方账号同步车辆」与「免登录直接蓝牙绑定的纯记录车辆」。
struct Vehicle: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var carType: String
    var modelType: Int
    var mac: String
    var btName: String?
    var btMac: String?
    var btPin: String?
    var passwordMain: String
    var passwordChildren: [String]
    var shareCarFlag: Bool
    var frame: String
    var imei: String
    var userId: String
    var isUsing: Bool
    /// iOS CoreBluetooth 为该车外设分配的本机唯一标识（首次近场扫描关联后永久缓存）
    var peripheralUUID: UUID?
    /// 是否为免登录直接扫描创建的“纯轨迹与停车记录模式”车辆
    var isLocalOnly: Bool

    init(
        id: String,
        name: String,
        carType: String = "TDT7S016Z",
        modelType: Int = 0,
        mac: String = "",
        btName: String? = nil,
        btMac: String? = nil,
        btPin: String? = nil,
        passwordMain: String = "",
        passwordChildren: [String] = [],
        shareCarFlag: Bool = false,
        frame: String = "",
        imei: String = "",
        userId: String = "",
        isUsing: Bool = false,
        peripheralUUID: UUID? = nil,
        isLocalOnly: Bool = false
    ) {
        self.id = id
        self.name = name
        self.carType = carType
        self.modelType = modelType
        self.mac = mac
        self.btName = btName
        self.btMac = btMac
        self.btPin = btPin
        self.passwordMain = passwordMain
        self.passwordChildren = passwordChildren
        self.shareCarFlag = shareCarFlag
        self.frame = frame
        self.imei = imei
        self.userId = userId
        self.isUsing = isUsing
        self.peripheralUUID = peripheralUUID
        self.isLocalOnly = isLocalOnly
    }

    var displayName: String {
        if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        if !carType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return carType
        }
        return btName ?? "台铃妙恋"
    }

    /// 归一化后的 12 位大写 Hex MAC（不含冒号），用于和蓝牙广播 ManufacturerData 匹配
    var normalizedIdentityMac: String? {
        let candidate = !(btMac ?? "").isEmpty ? (btMac ?? "") : mac
        let hex = candidate.uppercased().filter { $0.isHexDigit }
        return hex.count == 12 ? hex : nil
    }

    /// 是否具备发起手机蓝牙钥匙控车的云端凭据
    var hasControlCredentials: Bool {
        guard !isLocalOnly, modelType != 0, peripheralUUID != nil else { return false }
        if modelType == 1 || modelType == 2 {
            return true
        }
        return !passwordMain.isEmpty || !passwordChildren.isEmpty
    }

    var protocolLabel: String {
        if isLocalOnly {
            return "无感记录绑定模式"
        }
        switch modelType {
        case 1: return "KKS · 78 帧"
        case 2: return "YJ · 78 帧"
        case 3: return "BB · 85 帧"
        case 10, 14: return "C39 · 85 帧"
        case 401: return "BGPSBB · 85 帧"
        case 928: return "BGPSJW · 85 帧"
        case 1501: return "JD · 85 帧"
        case 1601: return "AX · 85 帧"
        case 1701: return "HJ · 85 帧"
        case 2103: return "BGPSXL · 85 帧"
        case 2201: return "BGPSYY · 85 帧"
        case 8, 283: return "QGJ · Kuyi"
        case 0: return "待识别车型"
        default: return "modelType \(modelType)"
        }
    }

    func credential(fallbackUid: String) -> BleCredential {
        let resolvedUid = !fallbackUid.isEmpty ? fallbackUid : userId
        return BleCredential(
            password: passwordMain,
            uid: resolvedUid,
            isShared: shareCarFlag,
            childPassword: passwordChildren.first
        )
    }

    /// 用服务器最新列表项刷新车辆元数据，同时保留本地已绑定的 peripheralUUID 和蓝牙密码
    func merged(with fresh: Vehicle) -> Vehicle {
        var copy = self
        if !fresh.name.isEmpty { copy.name = fresh.name }
        if !fresh.carType.isEmpty { copy.carType = fresh.carType }
        if fresh.modelType != 0 { copy.modelType = fresh.modelType }
        if !fresh.mac.isEmpty { copy.mac = fresh.mac }
        if let btName = fresh.btName, !btName.isEmpty { copy.btName = btName }
        if let btMac = fresh.btMac, !btMac.isEmpty { copy.btMac = btMac }
        if let btPin = fresh.btPin, !btPin.isEmpty { copy.btPin = btPin }
        if !fresh.passwordMain.isEmpty { copy.passwordMain = fresh.passwordMain }
        if !fresh.passwordChildren.isEmpty { copy.passwordChildren = fresh.passwordChildren }
        copy.shareCarFlag = fresh.shareCarFlag || copy.shareCarFlag
        if !fresh.frame.isEmpty { copy.frame = fresh.frame }
        if !fresh.imei.isEmpty { copy.imei = fresh.imei }
        if !fresh.userId.isEmpty { copy.userId = fresh.userId }
        copy.isUsing = fresh.isUsing || copy.isUsing
        if let uuid = fresh.peripheralUUID { copy.peripheralUUID = uuid }
        copy.isLocalOnly = false
        return copy
    }

    static func fromServerJSON(_ dict: [String: Any], isDetail: Bool) -> Vehicle? {
        let id = dict.stringValue("carId")
        guard !id.isEmpty else { return nil }
        let rawName = dict.stringValue("carName")
        let nickName = dict.stringValue("carNickName")
        let passwordInfo = dict["passwordInfo"] as? [String: Any]
        let mainPwd = isDetail ? (passwordInfo?.stringValue("main") ?? "") : ""
        let childrenPwd: [String] = isDetail ? (passwordInfo?.stringArray("children") ?? []) : []

        return Vehicle(
            id: id,
            name: !rawName.isEmpty ? rawName : nickName,
            carType: dict.stringValue("carType"),
            modelType: dict.intValue("modelType"),
            mac: dict.stringValue("mac"),
            btName: dict.nonEmptyString("btname"),
            btMac: dict.nonEmptyString("btmac"),
            btPin: dict.nonEmptyString("btpin"),
            passwordMain: mainPwd,
            passwordChildren: childrenPwd,
            shareCarFlag: dict.boolValue("shareCarFlag"),
            frame: dict.stringValue("frame"),
            imei: dict.stringValue("imei"),
            userId: dict.stringValue("userId"),
            isUsing: dict.boolValue("isUsing"),
            peripheralUUID: nil,
            isLocalOnly: false
        )
    }
}

extension Dictionary where Key == String, Value == Any {
    func stringValue(_ key: String) -> String {
        guard let val = self[key], !(val is NSNull) else { return "" }
        if let str = val as? String { return str }
        if let num = val as? NSNumber { return num.stringValue }
        return "\(val)"
    }

    func nonEmptyString(_ key: String) -> String? {
        let str = stringValue(key).trimmingCharacters(in: .whitespacesAndNewlines)
        return str.isEmpty ? nil : str
    }

    func intValue(_ key: String) -> Int {
        guard let val = self[key], !(val is NSNull) else { return 0 }
        if let num = val as? NSNumber { return num.intValue }
        if let str = val as? String { return Int(str.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 }
        return 0
    }

    func boolValue(_ key: String) -> Bool {
        guard let val = self[key], !(val is NSNull) else { return false }
        if let b = val as? Bool { return b }
        if let num = val as? NSNumber { return num.boolValue }
        if let str = val as? String {
            return str.lowercased() == "true" || str == "1"
        }
        return false
    }

    func stringArray(_ key: String) -> [String] {
        guard let arr = self[key] as? [Any] else { return [] }
        return arr.compactMap { item -> String? in
            if let s = item as? String, !s.isEmpty { return s }
            if let n = item as? NSNumber { return n.stringValue }
            return nil
        }
    }
}
