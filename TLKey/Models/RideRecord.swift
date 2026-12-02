import Foundation
import CoreLocation

/// 单次轨迹采样点（同时保存原始 WGS-84 与纠偏后的国内地图 GCJ-02 经纬度）
struct RideTrackPoint: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var timestamp: Date
    var wgsLatitude: Double
    var wgsLongitude: Double
    var gcjLatitude: Double
    var gcjLongitude: Double
    /// 速度（米/秒，负值已归一化为 0）
    var speedMetersPerSecond: Double
    /// 水平定位精度（米）
    var horizontalAccuracy: Double

    var gcjCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: gcjLatitude, longitude: gcjLongitude)
    }

    var wgsCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: wgsLatitude, longitude: wgsLongitude)
    }

    var speedKmh: Double {
        max(0, speedMetersPerSecond) * 3.6
    }
}

/// 一次完整的电动车骑行路线记录
struct RideRecord: Codable, Identifiable, Equatable {
    var id: UUID
    var vehicleId: String
    var vehicleName: String
    var startTime: Date
    var endTime: Date
    /// 总骑行距离（米）
    var distanceMeters: Double
    /// 平均速度（km/h）
    var averageSpeedKmh: Double
    /// 峰值速度（km/h）
    var maxSpeedKmh: Double
    var startAddress: String?
    var endAddress: String?
    var endTrigger: ParkingTriggerReason
    var points: [RideTrackPoint]

    var durationSeconds: TimeInterval {
        max(1, endTime.timeIntervalSince(startTime))
    }

    var distanceKmText: String {
        if distanceMeters < 1000 {
            return String(format: "%.0f 米", distanceMeters)
        }
        return String(format: "%.2f 公里", distanceMeters / 1000.0)
    }

    var durationText: String {
        let totalMinutes = Int(round(durationSeconds / 60.0))
        if totalMinutes < 1 {
            return "\(Int(durationSeconds)) 秒"
        }
        if totalMinutes < 60 {
            return "\(totalMinutes) 分钟"
        }
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        return mins > 0 ? "\(hours)小时\(mins)分" : "\(hours)小时"
    }
}
