import Foundation
import CoreLocation
import UIKit
import Combine

enum RideTrackingPhase: Equatable {
    case disabled
    case standbySleep
    case connectedArmed
    case activeRiding

    var badgeText: String {
        switch self {
        case .disabled: return "无感记录已暂停"
        case .standbySleep: return "睡眠省电待命中"
        case .connectedArmed: return "已连妙恋 · 起步监测中"
        case .activeRiding: return "骑行路线采集中"
        }
    }
}

/// 锁屏无感轨迹记录与每次关车停车点自动捕获核心控制器
@MainActor
final class RideSessionTracker: NSObject, ObservableObject {
    @Published private(set) var locationAuthStatus: CLAuthorizationStatus = .notDetermined
    @Published private(set) var phase: RideTrackingPhase = .standbySleep
    @Published private(set) var liveDistanceMeters: Double = 0
    @Published private(set) var liveSpeedKmh: Double = 0
    @Published private(set) var liveAverageSpeedKmh: Double = 0
    @Published private(set) var liveMaxSpeedKmh: Double = 0
    @Published private(set) var livePointCount: Int = 0
    @Published private(set) var currentRideStartTime: Date?
    @Published private(set) var isManualPinning: Bool = false
    /// 供界面计算“车距离我当前多少米”使用
    @Published private(set) var latestUserLocation: CLLocation?

    let motionMonitor = MotionActivityMonitor()
    let liveActivity = RideLiveActivityManager.shared

    private let store: LocalStore
    private let locationManager = CLLocationManager()
    private var liveActivityCancellable: AnyCancellable?

    private var isBleConnected = false
    private var canArmIslandBeforeDeparture = false
    private var currentVehicle: Vehicle?
    private var sessionPoints: [RideTrackPoint] = []
    private var stationaryAnchor: CLLocation?
    private var stationarySince: Date?
    private var singleLocationWaiter: SafeAsyncWaiter<CLLocation>?

    private let parkingGeofenceId = "com.ywpc.tlkey.last_parking_region"

    init(store: LocalStore) {
        self.store = store
        super.init()
        locationManager.delegate = self
        locationManager.pausesLocationUpdatesAutomatically = false
        if Self.hasBackgroundLocationCapability {
            locationManager.allowsBackgroundLocationUpdates = true
        }
        locationAuthStatus = locationManager.authorizationStatus
        latestUserLocation = locationManager.location
        liveActivityCancellable = liveActivity.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    private static var hasBackgroundLocationCapability: Bool {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        return modes.contains("location")
    }

    var hasAlwaysPermission: Bool {
        locationAuthStatus == .authorizedAlways
    }

    var hasAnyLocationPermission: Bool {
        locationAuthStatus == .authorizedAlways || locationAuthStatus == .authorizedWhenInUse
    }

    /// 计算某个停车记录距离手机当前位置的直线距离描述（如“距你 68 米” / “距你 1.4 公里”）
    func distanceText(to record: ParkingRecord) -> String? {
        guard let userLoc = latestUserLocation ?? locationManager.location,
              userLoc.horizontalAccuracy > 0, userLoc.horizontalAccuracy <= 200 else {
            return nil
        }
        let meters = CoordinateConverter.distanceMeters(
            lat1: userLoc.coordinate.latitude, lon1: userLoc.coordinate.longitude,
            lat2: record.wgsLatitude, lon2: record.wgsLongitude
        )
        if meters < 15 {
            return "就在车旁"
        } else if meters < 1000 {
            return String(format: "距你 %.0f 米", meters)
        } else {
            return String(format: "距你 %.1f 公里", meters / 1000.0)
        }
    }

    // MARK: - 权限与前台会话预热

    func requestLocationPermissions() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            locationManager.requestAlwaysAuthorization()
        default:
            break
        }
    }

    func bootstrapInForeground() {
        locationAuthStatus = locationManager.authorizationStatus
        latestUserLocation = locationManager.location
        liveActivity.refreshSystemStatus()
        guard store.preferences.autoTrackingEnabled else {
            stopAllLocationServices()
            return
        }
        guard hasAnyLocationPermission else { return }

        if isBleConnected {
            if phase != .connectedArmed && phase != .activeRiding {
                canArmIslandBeforeDeparture = true
                enterConnectedArmedMode()
            } else {
                syncLiveActivity(force: true)
            }
        } else {
            enterStandbySleepMode()
        }

        Task {
            await GeocodingService.shared.retryPendingParkingAddresses(in: store)
        }
    }

    func applyPreferencesChanged() {
        if !store.preferences.autoTrackingEnabled {
            stopAllLocationServices()
        } else {
            if !store.preferences.liveActivityEnabled {
                liveActivity.endAllImmediately(store: store)
            }
            bootstrapInForeground()
        }
    }

    // MARK: - 蓝牙与主动控车事件入口

    func handleVehicleConnected(_ vehicle: Vehicle) {
        isBleConnected = true
        canArmIslandBeforeDeparture = true
        currentVehicle = vehicle
        guard store.preferences.autoTrackingEnabled else { return }
        enterConnectedArmedMode()
    }

    func handleVehicleDisconnected(_ vehicle: Vehicle) {
        isBleConnected = false
        canArmIslandBeforeDeparture = false
        currentVehicle = vehicle
        guard store.preferences.autoTrackingEnabled else {
            liveActivity.endAllImmediately()
            return
        }

        let prefs = store.preferences
        let isValidRide = (phase == .activeRiding) || RideTrackerCore.qualifiesAsActiveRide(
            points: sessionPoints,
            minDistanceMeters: prefs.minRideDistanceMeters,
            minStartSpeedKmh: prefs.startRideSpeedKmh
        )

        if isValidRide {
            finalizeRideAndRecordParking(vehicle: vehicle, trigger: .bleDisconnected)
        } else {
            store.log(.ride, "蓝牙断开：移动未达骑行门槛（<\(Int(prefs.minRideDistanceMeters))m），判定为路过车旁，不覆盖上次停车位")
            liveActivity.endAllImmediately()
            resetSessionBuffer()
            enterStandbySleepMode()
        }
    }

    func handleManualVehicleStartup(vehicle: Vehicle, action: ControlAction) {
        isBleConnected = true
        canArmIslandBeforeDeparture = true
        currentVehicle = vehicle
        guard store.preferences.autoTrackingEnabled else { return }
        if phase != .connectedArmed && phase != .activeRiding {
            enterConnectedArmedMode()
        } else {
            syncLiveActivity(force: true)
        }
    }

    func handleManualVehicleShutdown(vehicle: Vehicle, action: ControlAction) {
        currentVehicle = vehicle
        canArmIslandBeforeDeparture = false
        let prefs = store.preferences
        let isValidRide = (phase == .activeRiding) || RideTrackerCore.qualifiesAsActiveRide(
            points: sessionPoints,
            minDistanceMeters: prefs.minRideDistanceMeters,
            minStartSpeedKmh: prefs.startRideSpeedKmh
        )
        if isValidRide {
            finalizeRideAndRecordParking(vehicle: vehicle, trigger: .appLockOrPowerOff)
        } else {
            liveActivity.endAllImmediately(store: store)
            Task {
                _ = await recordInstantSpot(vehicle: vehicle, trigger: .appLockOrPowerOff, note: "")
            }
        }
    }

    /// 用户在首页点击「记当前车位」按钮手动保存停车点（自动执行 45 米同地防重合并）
    func recordManualParkingNow(note: String = "") async throws -> ParkingUpsertOutcome {
        guard hasAnyLocationPermission else {
            requestLocationPermissions()
            throw ProtocolError("请先授予 App 定位权限")
        }
        guard !isManualPinning else {
            throw ProtocolError("正在获取定位中，请勿重复点击")
        }
        isManualPinning = true
        defer { isManualPinning = false }

        let vehicle = store.activeVehicle ?? Vehicle(id: "manual-bike", name: "台铃妙恋", isLocalOnly: true)
        guard let outcome = await recordInstantSpot(vehicle: vehicle, trigger: .manualPin, note: note) else {
            throw ProtocolError("暂时无法获取准确的 GPS 信号，请移步室外开阔处重试")
        }
        return outcome
    }

    // MARK: - 模式切换（锁屏省电核心）

    private func enterStandbySleepMode() {
        motionMonitor.stopMonitoring()
        phase = .standbySleep
        liveActivity.endAllImmediately()

        guard hasAnyLocationPermission else { return }

        // 仅在已授予「始终允许」时启用无灵动岛静默待命（若仅为「使用期间」权限，后台开启定位会强制点亮蓝色灵动岛，因此直接关闭待命定位）
        if store.preferences.keepLowPowerStandbySession && hasAlwaysPermission {
            locationManager.activityType = .otherNavigation
            locationManager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
            locationManager.distanceFilter = 1000
            locationManager.showsBackgroundLocationIndicator = false
            locationManager.startUpdatingLocation()
            store.log(.location, "已进入静默待命档（无灵动岛占用，GPS芯片休眠）")
        } else {
            locationManager.stopUpdatingLocation()
            store.log(.location, hasAlwaysPermission ? "已关闭连续定位（仅靠围栏与蓝牙唤醒）" : "当前为仅使用期间权限，已停止后台待命定位以避免占用灵动岛")
        }

        registerGeofenceAroundLatestParking()
    }

    private func enterConnectedArmedMode() {
        resetSessionBuffer()
        phase = .connectedArmed

        guard hasAnyLocationPermission else {
            store.log(.location, "警告：尚未授予定位权限，无法记录骑行轨迹！")
            return
        }

        locationManager.activityType = .otherNavigation
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 4
        locationManager.showsBackgroundLocationIndicator = false
        locationManager.startUpdatingLocation()
        locationManager.requestLocation()

        motionMonitor.startMonitoring { [weak self] msg in
            self?.store.log(.motion, msg)
        }
        store.log(.location, "已连上妙恋蓝牙，热切换至【高清 GPS 监测档】")
        syncLiveActivity(force: true)
    }

    private func stopAllLocationServices() {
        motionMonitor.stopMonitoring()
        locationManager.stopUpdatingLocation()
        for region in locationManager.monitoredRegions {
            locationManager.stopMonitoring(for: region)
        }
        liveActivity.endAllImmediately(store: store)
        resetSessionBuffer()
        phase = .disabled
    }

    private func resetSessionBuffer() {
        sessionPoints.removeAll()
        liveDistanceMeters = 0
        liveSpeedKmh = 0
        liveAverageSpeedKmh = 0
        liveMaxSpeedKmh = 0
        livePointCount = 0
        currentRideStartTime = nil
        stationaryAnchor = nil
        stationarySince = nil
    }

    private func registerGeofenceAroundLatestParking() {
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self),
              hasAlwaysPermission,
              let latest = store.latestParking else { return }

        let center = CLLocationCoordinate2D(latitude: latest.wgsLatitude, longitude: latest.wgsLongitude)
        let region = CLCircularRegion(center: center, radius: 100, identifier: parkingGeofenceId)
        region.notifyOnExit = true
        region.notifyOnEntry = false
        locationManager.startMonitoring(for: region)
    }

    // MARK: - 实时定位点处理与结算

    private func processIncomingLocation(_ loc: CLLocation) {
        if loc.horizontalAccuracy > 0 && loc.horizontalAccuracy <= 150 {
            latestUserLocation = loc
        }
        guard phase == .connectedArmed || phase == .activeRiding else { return }
        guard abs(loc.timestamp.timeIntervalSinceNow) <= 30, loc.horizontalAccuracy > 0 else { return }
        guard loc.horizontalAccuracy <= 80 else { return }

        let speedMps = max(0, loc.speed)
        liveSpeedKmh = speedMps * 3.6
        if phase == .activeRiding {
            liveMaxSpeedKmh = max(liveMaxSpeedKmh, liveSpeedKmh)
        }

        let gcj = CoordinateConverter.wgs84ToGcj02(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
        let trackPoint = RideTrackPoint(
            timestamp: loc.timestamp,
            wgsLatitude: loc.coordinate.latitude,
            wgsLongitude: loc.coordinate.longitude,
            gcjLatitude: gcj.latitude,
            gcjLongitude: gcj.longitude,
            speedMetersPerSecond: speedMps,
            horizontalAccuracy: loc.horizontalAccuracy
        )

        if let prev = sessionPoints.last {
            let dist = CoordinateConverter.distanceMeters(
                lat1: prev.wgsLatitude, lon1: prev.wgsLongitude,
                lat2: trackPoint.wgsLatitude, lon2: trackPoint.wgsLongitude
            )
            let dt = trackPoint.timestamp.timeIntervalSince(prev.timestamp)
            if dist >= 3.0 || dt >= 10.0 {
                sessionPoints.append(trackPoint)
                if phase == .activeRiding && dist <= 60 {
                    liveDistanceMeters += dist
                }
            }
        } else {
            sessionPoints.append(trackPoint)
        }
        livePointCount = sessionPoints.count

        let prefs = store.preferences

        if phase == .connectedArmed {
            if RideTrackerCore.qualifiesAsActiveRide(
                points: sessionPoints,
                minDistanceMeters: prefs.minRideDistanceMeters,
                minStartSpeedKmh: prefs.startRideSpeedKmh
            ) {
                phase = .activeRiding
                currentRideStartTime = sessionPoints.first?.timestamp ?? Date()
                if let extracted = RideTrackerCore.extractStopAndTrimmedRoute(points: sessionPoints, walkingTransitionAt: nil) {
                    liveDistanceMeters = extracted.totalDistanceMeters
                    liveMaxSpeedKmh = max(liveSpeedKmh, extracted.maxSpeedKmh)
                    liveAverageSpeedKmh = extracted.averageSpeedKmh
                }
                store.log(.ride, "已确认开始骑行（起点已回补，当前累计 \(Int(liveDistanceMeters))m）")
                syncLiveActivity(force: true)
            } else {
                syncLiveActivity(force: false)
            }
        } else if phase == .activeRiding {
            if let start = currentRideStartTime {
                let elapsedHours = max(1.0 / 3600.0, loc.timestamp.timeIntervalSince(start) / 3600.0)
                liveAverageSpeedKmh = (liveDistanceMeters / 1000.0) / elapsedHours
                liveMaxSpeedKmh = max(liveMaxSpeedKmh, liveAverageSpeedKmh)
            }
            checkStationaryTimeout(with: loc, timeoutSeconds: prefs.stationaryTimeoutSeconds)
            if phase == .activeRiding {
                syncLiveActivity(force: false)
            }
        }
    }

    private func checkStationaryTimeout(with loc: CLLocation, timeoutSeconds: Double) {
        let speedMps = max(0, loc.speed)
        if speedMps < 0.85 {
            if let anchor = stationaryAnchor {
                if loc.distance(from: anchor) <= 18 {
                    if let since = stationarySince, Date().timeIntervalSince(since) >= timeoutSeconds {
                        let vehicle = currentVehicle ?? store.activeVehicle ?? Vehicle(id: "default", name: "台铃妙恋", isLocalOnly: true)
                        store.log(.ride, "骑行后原地静止已满 \(Int(timeoutSeconds)) 秒，触发不断连自动结算")
                        finalizeRideAndRecordParking(vehicle: vehicle, trigger: .stationaryTimeout)
                    }
                } else {
                    stationaryAnchor = loc
                    stationarySince = Date()
                }
            } else {
                stationaryAnchor = loc
                stationarySince = Date()
            }
        } else {
            stationaryAnchor = nil
            stationarySince = nil
        }
    }

    private func finalizeRideAndRecordParking(vehicle: Vehicle, trigger: ParkingTriggerReason) {
        let capturedPoints = sessionPoints
        let walkTime = motionMonitor.lastWalkingTransitionAt

        canArmIslandBeforeDeparture = false
        liveActivity.endAllImmediately(store: store)
        resetSessionBuffer()
        if isBleConnected {
            phase = .connectedArmed
        } else {
            enterStandbySleepMode()
        }

        guard let extracted = RideTrackerCore.extractStopAndTrimmedRoute(
            points: capturedPoints,
            walkingTransitionAt: walkTime
        ), let firstPoint = extracted.trimmedPoints.first else {
            return
        }

        var bgTask: UIBackgroundTaskIdentifier = .invalid
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "TLKeyFinalizeRide") {
            Task { @MainActor in
                if bgTask != .invalid {
                    UIApplication.shared.endBackgroundTask(bgTask)
                    bgTask = .invalid
                }
            }
        }

        let rideId = UUID()
        let stop = extracted.stopPoint

        let ride = RideRecord(
            id: rideId,
            vehicleId: vehicle.id,
            vehicleName: vehicle.displayName,
            startTime: firstPoint.timestamp,
            endTime: stop.timestamp,
            distanceMeters: max(extracted.totalDistanceMeters, 10),
            averageSpeedKmh: extracted.averageSpeedKmh,
            maxSpeedKmh: extracted.maxSpeedKmh,
            startAddress: nil,
            endAddress: nil,
            endTrigger: trigger,
            points: extracted.trimmedPoints
        )

        let candidateParking = ParkingRecord(
            id: UUID(),
            vehicleId: vehicle.id,
            vehicleName: vehicle.displayName,
            timestamp: stop.timestamp,
            wgsLatitude: stop.wgsLatitude,
            wgsLongitude: stop.wgsLongitude,
            gcjLatitude: stop.gcjLatitude,
            gcjLongitude: stop.gcjLongitude,
            horizontalAccuracy: stop.horizontalAccuracy,
            address: nil,
            addressPending: true,
            trigger: trigger,
            note: "",
            rideId: rideId,
            rideDistanceMeters: ride.distanceMeters
        )

        store.addRideRecord(ride)
        let outcome = store.addParkingRecord(candidateParking)
        let savedParking: ParkingRecord
        let isMerged: Bool
        switch outcome {
        case .inserted(let rec):
            savedParking = rec
            isMerged = false
        case .mergedSameSpot(let rec):
            savedParking = rec
            isMerged = true
        }
        store.log(.ride, "已保存骑行路线（\(ride.distanceKmText)）及停放点")

        Task { @MainActor in
            let endAddr = await GeocodingService.shared.resolveAddress(
                wgsLatitude: stop.wgsLatitude,
                wgsLongitude: stop.wgsLongitude
            )
            let startAddr = await GeocodingService.shared.resolveAddress(
                wgsLatitude: firstPoint.wgsLatitude,
                wgsLongitude: firstPoint.wgsLongitude
            )

            var notifyRecord = savedParking
            if let endAddr, !endAddr.isEmpty {
                store.updateParkingAddress(id: savedParking.id, address: endAddr)
                notifyRecord.address = endAddr
                notifyRecord.addressPending = false
            }
            store.updateRideAddresses(id: rideId, startAddress: startAddr, endAddress: endAddr)

            if store.preferences.notifyOnParkingRecorded && !isMerged {
                let spotName = store.matchedFrequentSpot(for: notifyRecord)?.name
                NotificationService.shared.sendParkingRecordedNotification(record: notifyRecord, matchedSpotName: spotName)
            }
            registerGeofenceAroundLatestParking()

            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
                bgTask = .invalid
            }
        }
    }

    private func recordInstantSpot(vehicle: Vehicle, trigger: ParkingTriggerReason, note: String) async -> ParkingUpsertOutcome? {
        var bgTask: UIBackgroundTaskIdentifier = .invalid
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "TLKeyInstantPin") {
            Task { @MainActor in
                if bgTask != .invalid {
                    UIApplication.shared.endBackgroundTask(bgTask)
                    bgTask = .invalid
                }
            }
        }
        defer {
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
                bgTask = .invalid
            }
        }

        let location: CLLocation?
        if let cached = locationManager.location, abs(cached.timestamp.timeIntervalSinceNow) <= 12, cached.horizontalAccuracy > 0, cached.horizontalAccuracy <= 45 {
            location = cached
        } else {
            location = try? await requestSingleFreshLocation()
        }

        guard let loc = location ?? locationManager.location else {
            store.log(.location, "记录当前车位失败：未能获取到手机 GPS 坐标")
            return nil
        }
        latestUserLocation = loc

        let gcj = CoordinateConverter.wgs84ToGcj02(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
        let resolvedAddr = await GeocodingService.shared.resolveAddress(
            wgsLatitude: loc.coordinate.latitude,
            wgsLongitude: loc.coordinate.longitude
        )

        let candidate = ParkingRecord(
            id: UUID(),
            vehicleId: vehicle.id,
            vehicleName: vehicle.displayName,
            timestamp: Date(),
            wgsLatitude: loc.coordinate.latitude,
            wgsLongitude: loc.coordinate.longitude,
            gcjLatitude: gcj.latitude,
            gcjLongitude: gcj.longitude,
            horizontalAccuracy: loc.horizontalAccuracy,
            address: resolvedAddr,
            addressPending: (resolvedAddr ?? "").isEmpty,
            trigger: trigger,
            note: note,
            rideId: nil,
            rideDistanceMeters: nil
        )
        let outcome = store.addParkingRecord(candidate)

        if case .inserted(let rec) = outcome, store.preferences.notifyOnParkingRecorded, trigger != .manualPin {
            let spotName = store.matchedFrequentSpot(for: rec)?.name
            NotificationService.shared.sendParkingRecordedNotification(record: rec, matchedSpotName: spotName)
        }
        switch outcome {
        case .inserted(let rec):
            store.log(.ride, "新增停车位置：\(rec.displayAddress)")
        case .mergedSameSpot(let rec):
            store.log(.ride, "车位未变动（<45m），已合并刷新停放时间：\(rec.displayAddress)")
        }
        return outcome
    }

    private func requestSingleFreshLocation() async throws -> CLLocation {
        let previousAccuracy = locationManager.desiredAccuracy
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        defer {
            if phase == .standbySleep && store.preferences.keepLowPowerStandbySession {
                locationManager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
            } else {
                locationManager.desiredAccuracy = previousAccuracy
            }
        }

        singleLocationWaiter?.fail(ProtocolError("单次定位请求已更新"))
        let waiter = SafeAsyncWaiter<CLLocation>()
        singleLocationWaiter = waiter
        defer {
            if singleLocationWaiter === waiter {
                singleLocationWaiter = nil
            }
        }

        return try await waiter.wait(
            timeoutSeconds: 6.0,
            timeoutError: { ProtocolError("单次定位等待超时") },
            onStart: {
                self.locationManager.requestLocation()
            }
        )
    }

    private func syncLiveActivity(force: Bool) {
        guard phase == .activeRiding || (phase == .connectedArmed && canArmIslandBeforeDeparture) else {
            return
        }

        let armedDisplacement: Double
        if phase == .connectedArmed, let first = sessionPoints.first, let last = sessionPoints.last {
            armedDisplacement = CoordinateConverter.distanceMeters(
                lat1: first.wgsLatitude, lon1: first.wgsLongitude,
                lat2: last.wgsLatitude, lon2: last.wgsLongitude
            )
        } else {
            armedDisplacement = liveDistanceMeters
        }

        let start = min(currentRideStartTime ?? sessionPoints.first?.timestamp ?? Date(), Date())
        let vehicleName = (currentVehicle ?? store.activeVehicle)?.displayName ?? "台铃妙恋"
        let state = RideLiveActivityAttributes.ContentState(
            isActiveRiding: phase == .activeRiding,
            distanceMeters: phase == .activeRiding ? liveDistanceMeters : armedDisplacement,
            speedKmh: liveSpeedKmh,
            averageSpeedKmh: liveAverageSpeedKmh,
            maxSpeedKmh: liveMaxSpeedKmh,
            rideStartTime: start,
            pointCount: livePointCount,
            activityLabel: motionMonitor.currentActivityLabel
        )
        liveActivity.sync(vehicleName: vehicleName, state: state, force: force, store: store)
    }
}

// MARK: - CLLocationManagerDelegate

extension RideSessionTracker: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.locationAuthStatus = status
            self.store.log(.location, "定位权限变更为：\(Self.describeAuth(status))")
            self.bootstrapInForeground()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard !locations.isEmpty else { return }
        Task { @MainActor in
            if let waiter = self.singleLocationWaiter, let last = locations.last {
                self.singleLocationWaiter = nil
                waiter.succeed(last)
            }
            for loc in locations {
                self.processIncomingLocation(loc)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        Task { @MainActor in
            guard region.identifier == self.parkingGeofenceId else { return }
            self.store.log(.location, "已驶离上次停车 100m 电子围栏")
            if self.isBleConnected && self.phase == .standbySleep {
                self.enterConnectedArmedMode()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let text = error.localizedDescription
        Task { @MainActor in
            if (error as? CLError)?.code != .locationUnknown {
                self.singleLocationWaiter?.fail(error)
                self.singleLocationWaiter = nil
                self.store.log(.location, "定位回调提示：\(text)")
            }
        }
    }

    private static func describeAuth(_ status: CLAuthorizationStatus) -> String {
        switch status {
        case .authorizedAlways: return "始终允许（支持完美锁屏记录）"
        case .authorizedWhenInUse: return "仅使用期间（建议改为始终允许）"
        case .denied: return "已拒绝"
        case .restricted: return "受限制"
        case .notDetermined: return "尚未选择"
        @unknown default: return "未知"
        }
    }
}
