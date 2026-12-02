import Foundation
import Combine
import UserNotifications
import MapKit
import UIKit

/// 关车停车记录本地通知服务（无需付费 APNs 权限，免费个人证书可用）
@MainActor
final class NotificationService: ObservableObject {
    static let shared = NotificationService()

    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined

    func refreshStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorizationStatus = settings.authorizationStatus
    }

    func requestPermission() async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            await refreshStatus()
            return granted
        } catch {
            await refreshStatus()
            return false
        }
    }

    func sendParkingRecordedNotification(record: ParkingRecord, matchedSpotName: String? = nil) {
        let content = UNMutableNotificationContent()
        if let spotName = matchedSpotName, !spotName.isEmpty {
            content.title = "🛵 已停放于「\(spotName)」"
        } else {
            content.title = "🛵 已记录\(record.vehicleName)停放位置"
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        let timeStr = formatter.string(from: record.timestamp)

        var body = "\(timeStr) 停放于：\(record.displayAddress)"
        if let dist = record.rideDistanceMeters, dist >= 50 {
            let distStr = dist >= 1000 ? String(format: "%.2f 公里", dist / 1000.0) : String(format: "%.0f 米", dist)
            body += "\n本次骑行 \(distStr)"
        }
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "parking-\(record.id.uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private let liveActivityPromptId = "tlkey-live-activity-prompt"

    /// 当手机全程锁屏刷 NFC 起步、受 iOS 前台创岛限制未能自动点亮灵动岛时，推送一条无声轻提示；点开即刻自动上岛，停稳后自动清除
    func sendLiveActivityWakePrompt(vehicleName: String) {
        let content = UNMutableNotificationContent()
        content.title = "🛵 \(vehicleName)骑行采集中"
        content.body = "轻点此处即可在灵动岛实时显示时速、里程与骑行用时"
        content.sound = nil

        let request = UNNotificationRequest(
            identifier: liveActivityPromptId,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    func clearLiveActivityPromptNotification() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [liveActivityPromptId])
        center.removeDeliveredNotifications(withIdentifiers: [liveActivityPromptId])
    }
}

/// 一键唤起苹果自带地图 / 高德地图 / 百度地图 步行导航找车
enum MapNavigationHelper {
    enum MapApp: String, Identifiable {
        case apple = "苹果自带地图（步行）"
        case amap = "高德地图（步行找车）"
        case baidu = "百度地图（步行找车）"

        var id: String { rawValue }
    }

    @MainActor
    static func availableMapApps() -> [MapApp] {
        var apps: [MapApp] = [.apple]
        if let amapURL = URL(string: "iosamap://"), UIApplication.shared.canOpenURL(amapURL) {
            apps.append(.amap)
        }
        if let baiduURL = URL(string: "baidumap://"), UIApplication.shared.canOpenURL(baiduURL) {
            apps.append(.baidu)
        }
        return apps
    }

    @MainActor
    static func openWalkingNavigation(to record: ParkingRecord, using app: MapApp) {
        let lat = record.gcjLatitude
        let lon = record.gcjLongitude
        let targetName = record.address ?? "\(record.vehicleName)停放处"
        let encodedName = targetName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "电动车停放点"

        switch app {
        case .apple:
            let placemark = MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
            let mapItem = MKMapItem(placemark: placemark)
            mapItem.name = targetName
            mapItem.openInMaps(launchOptions: [
                MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking
            ])
        case .amap:
            // t=2 表示步行路径规划，dev=0 表示传入坐标已是 GCJ-02 无需二次偏移
            let urlStr = "iosamap://path?sourceApplication=TLKey&dlat=\(lat)&dlon=\(lon)&dname=\(encodedName)&dev=0&t=2"
            if let url = URL(string: urlStr) {
                UIApplication.shared.open(url)
            }
        case .baidu:
            let urlStr = "baidumap://map/direction?destination=latlng:\(lat),\(lon)|name:\(encodedName)&coord_type=gcj02&mode=walking&src=ios.tlkey"
            if let url = URL(string: urlStr) {
                UIApplication.shared.open(url)
            }
        }
    }
}
