import Foundation
import ActivityKit
import UIKit
import Combine

/// 灵动岛与锁屏实时活动生命周期管理器（纯本地驱动，pushType = nil，兼容免费个人 Apple ID 签名）
@MainActor
final class RideLiveActivityManager: ObservableObject {
    static let shared = RideLiveActivityManager()

    @Published private(set) var isIslandActive: Bool = false
    @Published private(set) var isSystemEnabled: Bool = true

    private var serialTask: Task<Void, Never>?
    private var lastUpdateAt: Date = .distantPast
    private var lastSentState: RideLiveActivityAttributes.ContentState?
    private var didSendWakePromptForSession: Bool = false

    private init() {
        refreshSystemStatus()
    }

    func refreshSystemStatus() {
        let info = ActivityAuthorizationInfo()
        isSystemEnabled = info.areActivitiesEnabled
        isIslandActive = !Activity<RideLiveActivityAttributes>.activities.isEmpty
    }

    /// 启动或刷新当前骑行灵动岛状态（内部串行化以消除 ActivityKit 快速启停竞态）
    func sync(
        vehicleName: String,
        state: RideLiveActivityAttributes.ContentState,
        force: Bool = false,
        store: LocalStore
    ) {
        guard store.preferences.autoTrackingEnabled && store.preferences.liveActivityEnabled else {
            endAllImmediately()
            return
        }

        let authInfo = ActivityAuthorizationInfo()
        isSystemEnabled = authInfo.areActivitiesEnabled
        guard authInfo.areActivitiesEnabled else {
            isIslandActive = false
            return
        }

        // 节流保护：非强制刷新且处于同阶段时，控制 IPC 刷新频率以兼顾流畅度与低功耗
        if !force,
           !Activity<RideLiveActivityAttributes>.activities.isEmpty,
           let prev = lastSentState,
           prev.isActiveRiding == state.isActiveRiding {
            let elapsed = Date().timeIntervalSince(lastUpdateAt)
            let speedDelta = abs(prev.speedKmh - state.speedKmh)
            let distDelta = abs(prev.distanceMeters - state.distanceMeters)

            if state.isActiveRiding {
                let fastChange = elapsed >= 1.2 && (speedDelta >= 3.0 || distDelta >= 20.0)
                guard elapsed >= 2.5 || fastChange else { return }
            } else {
                guard elapsed >= 4.0 && distDelta >= 8.0 else { return }
            }
        }

        let previousTask = serialTask
        serialTask = Task { @MainActor [weak self] in
            _ = await previousTask?.value
            guard let self else { return }
            await self.performSync(vehicleName: vehicleName, state: state, store: store)
        }
    }

    /// 结束并立即收起所有骑行灵动岛与锁屏实时活动（支持在后台蓝牙断连回调中直接调用）
    func endAllImmediately(store: LocalStore? = nil) {
        didSendWakePromptForSession = false
        lastSentState = nil
        isIslandActive = false
        NotificationService.shared.clearLiveActivityPromptNotification()

        let previousTask = serialTask
        serialTask = Task { @MainActor [weak self] in
            _ = await previousTask?.value
            let existing = Activity<RideLiveActivityAttributes>.activities
            guard !existing.isEmpty else { return }
            for activity in existing {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            self?.isIslandActive = false
            store?.log(.ride, "骑行结束，已收起灵动岛实时看板")
        }
    }

    private func performSync(
        vehicleName: String,
        state: RideLiveActivityAttributes.ContentState,
        store: LocalStore
    ) async {
        guard store.preferences.autoTrackingEnabled && store.preferences.liveActivityEnabled else {
            return
        }

        let staleDate = Date().addingTimeInterval(300)
        let content = ActivityContent(state: state, staleDate: staleDate)
        let activeList = Activity<RideLiveActivityAttributes>.activities

        if let primary = activeList.first {
            // 若存在多余的旧实例，顺带清理只保留主实例
            if activeList.count > 1 {
                for extra in activeList.dropFirst() {
                    await extra.end(nil, dismissalPolicy: .immediate)
                }
            }
            await primary.update(content)
            lastUpdateAt = Date()
            lastSentState = state
            isIslandActive = true
            NotificationService.shared.clearLiveActivityPromptNotification()
            return
        }

        // 尚无运行中的实时活动：iOS 要求 Activity.request 必须在 App 处于前台可见时发起
        guard UIApplication.shared.applicationState == .active else {
            isIslandActive = false
            if state.isActiveRiding && !didSendWakePromptForSession {
                didSendWakePromptForSession = true
                NotificationService.shared.sendLiveActivityWakePrompt(vehicleName: vehicleName)
                store.log(.ride, "锁屏后台起步：已推送无声上岛轻提示（点开 App 即可点亮灵动岛）")
            }
            return
        }

        do {
            let attributes = RideLiveActivityAttributes(vehicleName: vehicleName)
            _ = try Activity<RideLiveActivityAttributes>.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            lastUpdateAt = Date()
            lastSentState = state
            isIslandActive = true
            NotificationService.shared.clearLiveActivityPromptNotification()
            store.log(.ride, "已点亮灵动岛实时骑行看板（\(state.isActiveRiding ? "骑行采集中" : "连车起步监测")）")
        } catch {
            isIslandActive = false
            store.log(.ride, "点亮灵动岛未成功：\(error.localizedDescription)")
        }
    }
}
