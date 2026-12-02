import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self

        // 立即初始化单例容器，确保系统在锁屏后台因蓝牙恢复拉起进程时第一时间接管 CBCentralManager 与 CLLocationManager
        let container = AppContainer.shared
        if let btIds = launchOptions?[.bluetoothCentrals] as? [String], !btIds.isEmpty {
            container.store.log(.bluetooth, "系统因后台蓝牙事件唤醒了 App：\(btIds.joined(separator: ","))")
        }
        if launchOptions?[.location] != nil {
            container.store.log(.location, "系统因后台位置/围栏事件唤醒了 App")
        }
        return true
    }

    /// 前台运行时同样允许展示停车记录通知横幅
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
