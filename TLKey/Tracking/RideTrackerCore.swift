import Foundation

/// 纯逻辑算法层：防路过误触判定、下车停稳点回溯裁剪、轨迹距离与速度统计（便于确定性单元测试）
enum RideTrackerCore {
    struct RouteExtractionResult {
        let stopPoint: RideTrackPoint
        let trimmedPoints: [RideTrackPoint]
        let totalDistanceMeters: Double
        let maxSpeedKmh: Double
        let averageSpeedKmh: Double
    }

    /// 判断缓冲轨迹是否满足“真实开始骑行”门槛（避免下楼拿快递路过车旁误记）
    static func qualifiesAsActiveRide(
        points: [RideTrackPoint],
        minDistanceMeters: Double,
        minStartSpeedKmh: Double
    ) -> Bool {
        guard let first = points.first, points.count >= 2 else { return false }
        var maxDisplacement: Double = 0
        var peakSpeedKmh: Double = 0

        for idx in points.indices {
            let p = points[idx]
            let distFromOrigin = CoordinateConverter.distanceMeters(
                lat1: first.wgsLatitude, lon1: first.wgsLongitude,
                lat2: p.wgsLatitude, lon2: p.wgsLongitude
            )
            maxDisplacement = max(maxDisplacement, distFromOrigin)
            peakSpeedKmh = max(peakSpeedKmh, p.speedKmh)

            if idx > 0 {
                let prev = points[idx - 1]
                let dt = p.timestamp.timeIntervalSince(prev.timestamp)
                if dt > 0.5 {
                    let segDist = CoordinateConverter.distanceMeters(
                        lat1: prev.wgsLatitude, lon1: prev.wgsLongitude,
                        lat2: p.wgsLatitude, lon2: p.wgsLongitude
                    )
                    let derivedKmh = (segDist / dt) * 3.6
                    if derivedKmh < 80 {
                        peakSpeedKmh = max(peakSpeedKmh, derivedKmh)
                    }
                }
            }
        }

        return maxDisplacement >= minDistanceMeters && peakSpeedKmh >= minStartSpeedKmh
    }

    /// 从完整采样点中回溯锁定“车刚停稳/下车迈步”的真实停车坐标，并剪除走开断连那十几米的步行尾巴
    static func extractStopAndTrimmedRoute(
        points: [RideTrackPoint],
        walkingTransitionAt: Date?
    ) -> RouteExtractionResult? {
        // 过滤精度过差的室内/基站漂移点（保留 <= 50m；若全为弱信号则回退原数组）
        let accurate = points.filter { $0.horizontalAccuracy > 0 && $0.horizontalAccuracy <= 50 }
        let usable = accurate.isEmpty ? points : accurate
        guard !usable.isEmpty else { return nil }

        var stopIndex = usable.count - 1

        // 优先结合 CoreMotion 检测到的“骑行转步行”时间戳定位下车点
        if let walkTime = walkingTransitionAt,
           let lastTime = usable.last?.timestamp,
           lastTime.timeIntervalSince(walkTime) >= 0,
           lastTime.timeIntervalSince(walkTime) <= 180 {
            if let idx = usable.lastIndex(where: { $0.timestamp <= walkTime }) {
                stopIndex = idx
            }
        } else {
            // 未捕获到运动传感器切换时，从尾部向前跳过低速步行/静止点（< 1.8 m/s ≈ 6.5 km/h），
            // 找到最后一次处于骑行速度后的第一个停稳落点
            if let lastRidingIdx = usable.lastIndex(where: { $0.speedMetersPerSecond >= 1.9 }) {
                if lastRidingIdx + 1 < usable.count {
                    stopIndex = lastRidingIdx + 1
                } else {
                    stopIndex = lastRidingIdx
                }
            }
        }

        let stopPoint = usable[stopIndex]
        let trimmed = Array(usable[0...stopIndex])

        var totalDistance: Double = 0
        var maxSpeedKmh: Double = 0

        for idx in trimmed.indices {
            let p = trimmed[idx]
            maxSpeedKmh = max(maxSpeedKmh, p.speedKmh)
            if idx > 0 {
                let prev = trimmed[idx - 1]
                let seg = CoordinateConverter.distanceMeters(
                    lat1: prev.wgsLatitude, lon1: prev.wgsLongitude,
                    lat2: p.wgsLatitude, lon2: p.wgsLongitude
                )
                let dt = max(0.5, p.timestamp.timeIntervalSince(prev.timestamp))
                // 忽略小于 2 米的原地漂移与超过 35m/s 的跳点
                if seg >= 2.0 && (seg / dt) <= 35.0 {
                    totalDistance += seg
                }
            }
        }

        let durationHours = max(1.0 / 3600.0, trimmed.last!.timestamp.timeIntervalSince(trimmed.first!.timestamp) / 3600.0)
        let avgKmh = (totalDistance / 1000.0) / durationHours

        return RouteExtractionResult(
            stopPoint: stopPoint,
            trimmedPoints: trimmed,
            totalDistanceMeters: totalDistance,
            maxSpeedKmh: max(maxSpeedKmh, avgKmh),
            averageSpeedKmh: avgKmh
        )
    }
}
