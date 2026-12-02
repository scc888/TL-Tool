import Foundation
import CoreLocation

/// 触发生成停车位置记录的具体原因
enum ParkingTriggerReason: String, Codable, CaseIterable {
    case bleDisconnected = "ble_disconnected"
    case appLockOrPowerOff = "app_lock_command"
    case stationaryTimeout = "stationary_timeout"
    case manualPin = "manual_pin"

    var title: String {
        switch self {
        case .bleDisconnected:
            return "刷NFC/关车离开自动记录"
        case .appLockOrPowerOff:
            return "手机锁车/断电自动记录"
        case .stationaryTimeout:
            return "骑行停稳自动记录"
        case .manualPin:
            return "手动标记当前车位"
        }
    }

    var badgeIcon: String {
        switch self {
        case .bleDisconnected:
            return "antenna.radiowaves.left.and.right.slash"
        case .appLockOrPowerOff:
            return "lock.fill"
        case .stationaryTimeout:
            return "parkingsign.circle.fill"
        case .manualPin:
            return "mappin.and.ellipse"
        }
    }
}

/// 免打字一键点选的车位环境/状态标签
enum ParkingQuickTag: String, Codable, CaseIterable, Identifiable {
    case charging = "正在充电"
    case underground = "地库/车棚"
    case subway = "地铁口"
    case mall = "商圈周边"
    case roadside = "路边划线"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .charging: return "bolt.fill"
        case .underground: return "parkingsign.radiowaves.left.and.right"
        case .subway: return "tram.fill"
        case .mall: return "bag.fill"
        case .roadside: return "road.lanes"
        }
    }
}

/// 常停熟地记忆点（标记一次后，后续停在半径范围内自动认领显示，无需每次重复操作）
struct FrequentSpot: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var icon: String
    var wgsLatitude: Double
    var wgsLongitude: Double
    /// 自动识别半径（默认 65 米，兼顾小区/写字楼车棚范围与 GPS 误差）
    var radiusMeters: Double = 65.0
    var createdAt: Date = Date()

    struct Preset: Identifiable {
        let id: String
        let name: String
        let icon: String
    }

    static let presets: [Preset] = [
        Preset(id: "home", name: "家", icon: "house.fill"),
        Preset(id: "work", name: "公司", icon: "building.2.fill"),
        Preset(id: "subway", name: "地铁站", icon: "tram.fill"),
        Preset(id: "charger", name: "常去充电点", icon: "bolt.car.fill")
    ]
}

/// 每次关电动车时自动记录的一条停车位置信息
struct ParkingRecord: Codable, Identifiable, Equatable {
    var id: UUID
    var vehicleId: String
    var vehicleName: String
    var timestamp: Date
    var wgsLatitude: Double
    var wgsLongitude: Double
    var gcjLatitude: Double
    var gcjLongitude: Double
    var horizontalAccuracy: Double
    /// 逆地理编码后的街道/地标名称（如“南山区粤海街道高新南一道 · 靠近赋安科技大厦”）
    var address: String?
    /// 地库无信号时标记为 true，联网后自动补解析中文地址
    var addressPending: Bool
    var trigger: ParkingTriggerReason
    /// 可选简短柱号/补充字条（兼容旧数据，如“B2-C08”）
    var note: String
    /// 免打字快捷状态标签（如 ["正在充电", "地库/车棚"]）
    var quickTags: [String] = []
    /// 随手拍车位实景照本地文件名（保存在 TLKeyData/ParkingPhotos 目录下）
    var photoFilename: String? = nil
    /// 关联的当次骑行轨迹 ID（若有）
    var rideId: UUID?
    /// 当次骑行距离（米，方便在通知和卡片上直接看到刚骑了多远停下的）
    var rideDistanceMeters: Double?

    init(
        id: UUID,
        vehicleId: String,
        vehicleName: String,
        timestamp: Date,
        wgsLatitude: Double,
        wgsLongitude: Double,
        gcjLatitude: Double,
        gcjLongitude: Double,
        horizontalAccuracy: Double,
        address: String?,
        addressPending: Bool,
        trigger: ParkingTriggerReason,
        note: String,
        quickTags: [String] = [],
        photoFilename: String? = nil,
        rideId: UUID?,
        rideDistanceMeters: Double?
    ) {
        self.id = id
        self.vehicleId = vehicleId
        self.vehicleName = vehicleName
        self.timestamp = timestamp
        self.wgsLatitude = wgsLatitude
        self.wgsLongitude = wgsLongitude
        self.gcjLatitude = gcjLatitude
        self.gcjLongitude = gcjLongitude
        self.horizontalAccuracy = horizontalAccuracy
        self.address = address
        self.addressPending = addressPending
        self.trigger = trigger
        self.note = note
        self.quickTags = quickTags
        self.photoFilename = photoFilename
        self.rideId = rideId
        self.rideDistanceMeters = rideDistanceMeters
    }

    enum CodingKeys: String, CodingKey {
        case id, vehicleId, vehicleName, timestamp
        case wgsLatitude, wgsLongitude, gcjLatitude, gcjLongitude, horizontalAccuracy
        case address, addressPending, trigger, note
        case quickTags, photoFilename
        case rideId, rideDistanceMeters
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.vehicleId = try c.decode(String.self, forKey: .vehicleId)
        self.vehicleName = try c.decode(String.self, forKey: .vehicleName)
        self.timestamp = try c.decode(Date.self, forKey: .timestamp)
        self.wgsLatitude = try c.decode(Double.self, forKey: .wgsLatitude)
        self.wgsLongitude = try c.decode(Double.self, forKey: .wgsLongitude)
        self.gcjLatitude = try c.decode(Double.self, forKey: .gcjLatitude)
        self.gcjLongitude = try c.decode(Double.self, forKey: .gcjLongitude)
        self.horizontalAccuracy = try c.decode(Double.self, forKey: .horizontalAccuracy)
        self.address = try c.decodeIfPresent(String.self, forKey: .address)
        self.addressPending = try c.decodeIfPresent(Bool.self, forKey: .addressPending) ?? false
        self.trigger = try c.decode(ParkingTriggerReason.self, forKey: .trigger)
        self.note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        self.quickTags = try c.decodeIfPresent([String].self, forKey: .quickTags) ?? []
        self.photoFilename = try c.decodeIfPresent(String.self, forKey: .photoFilename)
        self.rideId = try c.decodeIfPresent(UUID.self, forKey: .rideId)
        self.rideDistanceMeters = try c.decodeIfPresent(Double.self, forKey: .rideDistanceMeters)
    }

    var gcjCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: gcjLatitude, longitude: gcjLongitude)
    }

    var displayAddress: String {
        if let address, !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return address
        }
        return String(format: "坐标 %.5f, %.5f（待联网解析路名）", gcjLatitude, gcjLongitude)
    }

    var isChargingTagged: Bool {
        quickTags.contains(ParkingQuickTag.charging.rawValue)
    }

    var hasPhoto: Bool {
        guard let photoFilename else { return false }
        return !photoFilename.isEmpty
    }
}
