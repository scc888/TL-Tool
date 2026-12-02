import SwiftUI

@main
struct TLKeyApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var container = AppContainer.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(container)
                .environmentObject(container.store)
                .environmentObject(container.bleManager)
                .environmentObject(container.rideTracker)
                .task {
                    await NotificationService.shared.refreshStatus()
                    container.rideTracker.bootstrapInForeground()
                    container.bleManager.refreshMonitoredVehicleConnection()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        container.rideTracker.bootstrapInForeground()
                        container.bleManager.refreshMonitoredVehicleConnection()
                    }
                }
        }
    }
}
