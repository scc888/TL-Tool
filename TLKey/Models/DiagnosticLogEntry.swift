import Foundation

enum DiagnosticCategory: String, Codable, CaseIterable {
    case bluetooth = "BLE"
    case location = "GPS"
    case motion = "姿态"
    case ride = "行程"
    case control = "控车"
    case network = "网络"
}

struct DiagnosticLogEntry: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    var category: DiagnosticCategory
    var message: String
}

/// 无感骑行与停车判定可调参数
struct TrackingPreferences: Codable, Equatable {
    /// 是否开启后台无感骑行路线与关车位置自动记录
    var autoTrackingEnabled: Bool = true
    /// 骑行时是否在灵动岛与锁屏实时活动中显示实时时速、里程与用时
    var liveActivityEnabled: Bool = true
    /// 每次关车记录成功后是否推送锁屏通知
    var notifyOnParkingRecorded: Bool = true
    /// 锁屏定位保活模式：true = 3km睡眠省电档热切高清GPS（最稳）；false = 仅靠围栏与蓝牙事件临时唤醒
    var keepLowPowerStandbySession: Bool = true
    /// 认定为真实骑行的最小移动距离门槛（米，防止下楼拿快递路过误记）
    var minRideDistanceMeters: Double = 50.0
    /// 认定为开始骑行的速度门槛（km/h）
    var startRideSpeedKmh: Double = 7.0
    /// 骑行后原地长停不断蓝牙时的自动结算时长（秒，默认 180 秒 = 3 分钟）
    var stationaryTimeoutSeconds: Double = 180.0

    init() {}

    enum CodingKeys: String, CodingKey {
        case autoTrackingEnabled
        case liveActivityEnabled
        case notifyOnParkingRecorded
        case keepLowPowerStandbySession
        case minRideDistanceMeters
        case startRideSpeedKmh
        case stationaryTimeoutSeconds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.autoTrackingEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoTrackingEnabled) ?? true
        self.liveActivityEnabled = try container.decodeIfPresent(Bool.self, forKey: .liveActivityEnabled) ?? true
        self.notifyOnParkingRecorded = try container.decodeIfPresent(Bool.self, forKey: .notifyOnParkingRecorded) ?? true
        self.keepLowPowerStandbySession = try container.decodeIfPresent(Bool.self, forKey: .keepLowPowerStandbySession) ?? true
        self.minRideDistanceMeters = try container.decodeIfPresent(Double.self, forKey: .minRideDistanceMeters) ?? 50.0
        self.startRideSpeedKmh = try container.decodeIfPresent(Double.self, forKey: .startRideSpeedKmh) ?? 7.0
        self.stationaryTimeoutSeconds = try container.decodeIfPresent(Double.self, forKey: .stationaryTimeoutSeconds) ?? 180.0
    }
}
