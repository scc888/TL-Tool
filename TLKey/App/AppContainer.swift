import Foundation
import Combine

/// 全局业务容器（单例确保锁屏后台被蓝牙唤醒时第一时间完成蓝牙与定位委托挂载）
@MainActor
final class AppContainer: ObservableObject {
    static let shared = AppContainer()

    let store: LocalStore
    let bleManager: TailgBleManager
    let rideTracker: RideSessionTracker
    let httpClient: TailgHTTPClient
    let authAPI: AuthAPI
    let vehicleAPI: VehicleAPI

    @Published private(set) var isLoggedIn: Bool = false
    @Published private(set) var loggedInPhone: String = ""
    @Published private(set) var isSyncingVehicles: Bool = false

    private var cancellables = Set<AnyCancellable>()

    private init() {
        let localStore = LocalStore()
        let ble = TailgBleManager(store: localStore)
        let tracker = RideSessionTracker(store: localStore)
        let http = TailgHTTPClient()

        self.store = localStore
        self.bleManager = ble
        self.rideTracker = tracker
        self.httpClient = http
        self.authAPI = AuthAPI(http: http)
        self.vehicleAPI = VehicleAPI(http: http)

        self.isLoggedIn = !(KeychainStore.shared.string(for: .authToken) ?? "").isEmpty
        self.loggedInPhone = KeychainStore.shared.string(for: .authPhone) ?? ""

        // 串联蓝牙事件与轨迹/停车状态机
        ble.onVehicleConnected = { [weak tracker] vehicle in
            tracker?.handleVehicleConnected(vehicle)
        }
        ble.onVehicleDisconnected = { [weak tracker] vehicle in
            tracker?.handleVehicleDisconnected(vehicle)
        }
        ble.onManualStartupSuccess = { [weak tracker] vehicle, action in
            tracker?.handleManualVehicleStartup(vehicle: vehicle, action: action)
        }
        ble.onManualShutdownSuccess = { [weak tracker] vehicle, action in
            tracker?.handleManualVehicleShutdown(vehicle: vehicle, action: action)
        }

        // 转发子模块状态变更以便顶层视图自动刷新
        store.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        ble.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        tracker.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    // MARK: - 台铃账号与云端车辆同步

    func completeLogin(phone: String, result: LoginSessionResult) async throws {
        KeychainStore.shared.set(result.token, for: .authToken)
        if !result.uid.isEmpty {
            KeychainStore.shared.set(result.uid, for: .authUid)
        }
        KeychainStore.shared.set(phone, for: .authPhone)
        isLoggedIn = true
        loggedInPhone = phone
        store.log(.network, "台铃账号登录成功（手机号：\(Self.maskPhone(phone))）")
        do {
            try await refreshCloudVehicles()
        } catch {
            store.log(.network, "登录后自动拉取车辆提示：\(error.localizedDescription)")
        }
    }

    func refreshCloudVehicles() async throws {
        guard let token = KeychainStore.shared.string(for: .authToken), !token.isEmpty else {
            throw TailgAPIError("请先登录台铃账号")
        }
        isSyncingVehicles = true
        defer { isSyncingVehicles = false }

        // 若本地之前只有一辆免登录绑定的蓝牙外设，记住它的 peripheralUUID 以便合并到云端同车上
        let lonelyLocalUUID: UUID? = (store.vehicles.count == 1 && store.vehicles[0].isLocalOnly)
            ? store.vehicles[0].peripheralUUID
            : nil

        let list = try await vehicleAPI.userCarList(token: token)
        store.mergeServerVehicleList(list)

        if let detail = try? await vehicleAPI.carStatus(token: token) {
            if !detail.userId.isEmpty && (KeychainStore.shared.string(for: .authUid) ?? "").isEmpty {
                KeychainStore.shared.set(detail.userId, for: .authUid)
            }
            var enriched = detail
            if enriched.peripheralUUID == nil, let lonelyLocalUUID {
                enriched.peripheralUUID = lonelyLocalUUID
                // 移除旧的临时纯本地占位车辆
                for localItem in store.vehicles where localItem.isLocalOnly {
                    store.removeVehicle(id: localItem.id)
                }
            }
            store.upsertVehicle(enriched, makeActive: true)
            store.log(.network, "已同步云端当前车辆：\(enriched.displayName)（\(enriched.protocolLabel)）")
        } else if let firstCloud = list.first {
            try? await switchActiveVehicle(id: firstCloud.id)
        }

        bleManager.refreshMonitoredVehicleConnection()
    }

    func switchActiveVehicle(id: String) async throws {
        guard let target = store.vehicles.first(where: { $0.id == id }) else { return }
        if target.isLocalOnly || !target.passwordMain.isEmpty || target.modelType == 1 || target.modelType == 2 {
            store.selectVehicle(id: id)
            bleManager.refreshMonitoredVehicleConnection()
            return
        }

        guard let token = KeychainStore.shared.string(for: .authToken), !token.isEmpty else {
            store.selectVehicle(id: id)
            bleManager.refreshMonitoredVehicleConnection()
            return
        }

        isSyncingVehicles = true
        defer { isSyncingVehicles = false }

        try await vehicleAPI.changeUsingCar(token: token, carId: id)
        try? await Task.sleep(nanoseconds: 400_000_000)
        let detail = try await vehicleAPI.carStatus(token: token)
        store.upsertVehicle(detail, makeActive: true)
        bleManager.refreshMonitoredVehicleConnection()
    }

    func logout() {
        KeychainStore.shared.clearAuth()
        isLoggedIn = false
        loggedInPhone = ""
        store.log(.network, "已退出台铃账号（本地历史路线与停车记录已保留）")
    }

    static func maskPhone(_ phone: String) -> String {
        guard phone.count >= 7 else { return phone }
        let prefix = phone.prefix(3)
        let suffix = phone.suffix(4)
        return "\(prefix)****\(suffix)"
    }
}
