import Foundation
import ActivityKit

/// 灵动岛与锁屏实时活动共享数据模型（主工程与 Widget Extension 共同编译）
struct RideLiveActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// true = 已确认骑行采集中；false = 已连车起步监测中
        var isActiveRiding: Bool
        /// 当前累计里程（米）
        var distanceMeters: Double
        /// 实时速度（km/h）
        var speedKmh: Double
        /// 平均速度（km/h）
        var averageSpeedKmh: Double
        /// 最高速度（km/h）
        var maxSpeedKmh: Double
        /// 骑行开始时刻（供灵动岛与锁屏原生计时器零耗电跳秒使用）
        var rideStartTime: Date
        /// 已采集轨迹点数
        var pointCount: Int
        /// 运动传感器姿态描述（如“骑行中”、“静止”）
        var activityLabel: String

        /// 紧凑胶囊右侧里程文案（如 "420m" 或 "2.35km"）
        var compactDistanceText: String {
            if distanceMeters < 1000 {
                return "\(Int(round(max(0, distanceMeters))))m"
            }
            return String(format: "%.2fkm", distanceMeters / 1000.0)
        }

        /// 展开态/锁屏数值部分（如 "420" 或 "2.35"）
        var distanceNumberText: String {
            if distanceMeters < 1000 {
                return String(format: "%.0f", max(0, distanceMeters))
            }
            return String(format: "%.2f", distanceMeters / 1000.0)
        }

        /// 展开态/锁屏里程单位（"米" 或 "公里"）
        var distanceUnitText: String {
            distanceMeters < 1000 ? "米" : "公里"
        }

        /// 整数时速文案（用于灵动岛紧凑区域）
        var speedRoundedText: String {
            "\(Int(round(max(0, speedKmh))))"
        }

        /// 一位小数时速文案（用于锁屏与展开面板）
        var speedDecimalText: String {
            String(format: "%.1f", max(0, speedKmh))
        }

        var averageSpeedText: String {
            String(format: "%.1f", max(0, averageSpeedKmh))
        }

        var maxSpeedText: String {
            String(format: "%.1f", max(0, maxSpeedKmh))
        }
    }

    /// 车辆显示名称（如“台铃妙恋”）
    var vehicleName: String
}
