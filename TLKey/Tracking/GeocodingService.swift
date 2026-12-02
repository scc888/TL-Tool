import Foundation
import CoreLocation

/// 逆地理编码服务：
/// 注意：iOS 原生 CLGeocoder 内部会自行处理中国区基准转换，因此必须传入 CLLocationManager 采集的原始 WGS-84 坐标，
/// 避免把已转过一次 GCJ-02 的坐标再次传入造成约 400 米二次偏移。
@MainActor
final class GeocodingService {
    static let shared = GeocodingService()

    func resolveAddress(wgsLatitude: Double, wgsLongitude: Double) async -> String? {
        let geocoder = CLGeocoder()
        let location = CLLocation(latitude: wgsLatitude, longitude: wgsLongitude)
        do {
            let placemarks = try await geocoder.reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "zh_CN"))
            guard let pm = placemarks.first else { return nil }
            return Self.formatPlacemark(pm)
        } catch {
            return nil
        }
    }

    func retryPendingParkingAddresses(in store: LocalStore) async {
        let pendingItems = store.parkingRecords.filter { $0.addressPending }.prefix(5)
        for item in pendingItems {
            if let resolved = await resolveAddress(wgsLatitude: item.wgsLatitude, wgsLongitude: item.wgsLongitude) {
                store.updateParkingAddress(id: item.id, address: resolved)
                store.log(.location, "已补全离线停车地址：\(resolved)")
            }
        }
    }

    private static func formatPlacemark(_ pm: CLPlacemark) -> String {
        var parts = [String]()
        if let subLocality = pm.subLocality, !subLocality.isEmpty {
            parts.append(subLocality)
        }
        if let thoroughfare = pm.thoroughfare, !thoroughfare.isEmpty {
            if let subThoroughfare = pm.subThoroughfare, !subThoroughfare.isEmpty {
                parts.append(thoroughfare + subThoroughfare)
            } else {
                parts.append(thoroughfare)
            }
        }
        if let name = pm.name, !name.isEmpty, !parts.joined().contains(name) {
            parts.append("靠近\(name)")
        }
        let result = parts.joined(separator: " · ")
        if !result.isEmpty {
            return result
        }
        return [pm.locality, pm.name].compactMap { $0 }.joined(separator: " ")
    }
}
