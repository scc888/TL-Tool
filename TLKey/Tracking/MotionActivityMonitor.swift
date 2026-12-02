import Foundation
import CoreMotion
import Combine

/// 封装 iPhone 运动协处理器，辅助识别从“骑行/乘车”切换为“下车步行”的精确时刻
@MainActor
final class MotionActivityMonitor: ObservableObject {
    @Published private(set) var currentActivityLabel: String = "待命"
    @Published private(set) var lastWalkingTransitionAt: Date?

    private let manager = CMMotionActivityManager()
    private var wasMovingOnVehicle = false
    private var isMonitoring = false

    static var isSupported: Bool {
        CMMotionActivityManager.isActivityAvailable()
    }

    func startMonitoring(onLog: @escaping (String) -> Void) {
        guard Self.isSupported, !isMonitoring else { return }
        isMonitoring = true
        wasMovingOnVehicle = false
        lastWalkingTransitionAt = nil

        manager.startActivityUpdates(to: .main) { [weak self] activity in
            guard let activity else { return }
            let isCycling = activity.cycling
            let isAutomotive = activity.automotive
            let isWalking = activity.walking || activity.running
            let isStationary = activity.stationary

            Task { @MainActor [weak self] in
                guard let self else { return }
                if isCycling || isAutomotive {
                    self.wasMovingOnVehicle = true
                    self.currentActivityLabel = isCycling ? "骑行中" : "行车中"
                } else if isWalking {
                    if self.wasMovingOnVehicle && self.lastWalkingTransitionAt == nil {
                        self.lastWalkingTransitionAt = Date()
                        onLog("传感器检测到姿态切换为【下车步行】，已标记候选停稳时刻")
                    }
                    self.currentActivityLabel = "步行"
                } else if isStationary {
                    self.currentActivityLabel = "静止"
                }
            }
        }
    }

    func stopMonitoring() {
        guard isMonitoring else { return }
        manager.stopActivityUpdates()
        isMonitoring = false
        currentActivityLabel = "待命"
    }
}
