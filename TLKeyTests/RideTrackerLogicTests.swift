import XCTest
@testable import TLKey

final class RideTrackerLogicTests: XCTestCase {

    // 1. 验证下楼拿快递路过车旁（连接 20 秒、仅移动 18 米）不会误判为骑行
    func testPassByNearBikeDoesNotQualifyAsRide() {
        let baseTime = Date()
        let p0 = makePoint(lat: 22.54000, lon: 113.94000, speedMps: 0.8, offsetSec: 0, base: baseTime)
        let p1 = makePoint(lat: 22.54012, lon: 113.94008, speedMps: 1.3, offsetSec: 15, base: baseTime)

        let qualifies = RideTrackerCore.qualifiesAsActiveRide(
            points: [p0, p1],
            minDistanceMeters: 50,
            minStartSpeedKmh: 7.0
        )
        XCTAssertFalse(qualifies, "步行路过车旁小于 50 米不应触发骑行与停车更新")
    }

    // 2. 验证刷 NFC 骑行停稳后走开 25 米才断蓝牙，停车点精准回溯至停稳处并剪掉步行尾巴
    func testStopPointBacktracksToStationarySpotInsteadOfWalkAwayDisconnectSpot() throws {
        let baseTime = Date()
        let start = makePoint(lat: 22.54000, lon: 113.94000, speedMps: 0.5, offsetSec: 0, base: baseTime)
        let mid1 = makePoint(lat: 22.54150, lon: 113.94000, speedMps: 5.2, offsetSec: 35, base: baseTime)
        let mid2 = makePoint(lat: 22.54320, lon: 113.94000, speedMps: 4.8, offsetSec: 70, base: baseTime)
        let parkedSpot = makePoint(lat: 22.54400, lon: 113.94000, speedMps: 0.2, offsetSec: 90, base: baseTime)
        let walkAway1 = makePoint(lat: 22.54415, lon: 113.94012, speedMps: 1.1, offsetSec: 100, base: baseTime)
        let walkAwayDisconnect = makePoint(lat: 22.54425, lon: 113.94022, speedMps: 1.0, offsetSec: 108, base: baseTime)

        let allPoints = [start, mid1, mid2, parkedSpot, walkAway1, walkAwayDisconnect]
        XCTAssertTrue(RideTrackerCore.qualifiesAsActiveRide(points: allPoints, minDistanceMeters: 50, minStartSpeedKmh: 7.0))

        let walkStartedAt = baseTime.addingTimeInterval(92)
        let result = try XCTUnwrap(RideTrackerCore.extractStopAndTrimmedRoute(points: allPoints, walkingTransitionAt: walkStartedAt))

        XCTAssertEqual(result.stopPoint.wgsLatitude, parkedSpot.wgsLatitude, accuracy: 0.00001)
        XCTAssertEqual(result.stopPoint.wgsLongitude, parkedSpot.wgsLongitude, accuracy: 0.00001)
        XCTAssertEqual(result.trimmedPoints.count, 4, "下车步行走开的两段尾巴点应当被裁剪掉")
        XCTAssertGreaterThan(result.totalDistanceMeters, 400)
    }

    // 3. 验证原地连续多次点击记录车位或重复锁车时，自动合并而不新增重复记录
    @MainActor
    func testSameSpotParkingDeduplication() {
        let now = Date()
        let first = ParkingRecord(
            id: UUID(),
            vehicleId: "car-1",
            vehicleName: "台铃妙恋",
            timestamp: now,
            wgsLatitude: 22.54000,
            wgsLongitude: 113.94000,
            gcjLatitude: 22.53720,
            gcjLongitude: 113.94480,
            horizontalAccuracy: 12,
            address: "科技南路地铁C口",
            addressPending: false,
            trigger: .manualPin,
            note: "第2排",
            rideId: nil,
            rideDistanceMeters: nil
        )
        // 30 秒后在原地偏移 8 米再次点击“记当前车位”
        let second = ParkingRecord(
            id: UUID(),
            vehicleId: "car-1",
            vehicleName: "台铃妙恋",
            timestamp: now.addingTimeInterval(30),
            wgsLatitude: 22.54005,
            wgsLongitude: 113.94004,
            gcjLatitude: 22.53725,
            gcjLongitude: 113.94484,
            horizontalAccuracy: 8,
            address: "科技南路地铁C口",
            addressPending: false,
            trigger: .manualPin,
            note: "",
            rideId: nil,
            rideDistanceMeters: nil
        )
        XCTAssertTrue(LocalStore.shouldMergeParking(existing: first, incoming: second))
    }

    // 4. 验证短信接口查询参数严格转义 Base64 中的 + / = 符号
    func testStrictQueryPercentEncoding() {
        let token = "Abc+Def/Ghi=="
        let encoded = TailgHTTPClient.percentEncodeQueryComponent(token)
        XCTAssertEqual(encoded, "Abc%2BDef%2FGhi%3D%3D")
    }

    // 5. 验证国内坐标 WGS-84 转 GCJ-02 正常偏移纠偏
    func testCoordinateConverterMainlandOffset() {
        let shenzhenWgs = (lat: 22.543099, lon: 114.057868)
        let gcj = CoordinateConverter.wgs84ToGcj02(latitude: shenzhenWgs.lat, longitude: shenzhenWgs.lon)
        let shift = CoordinateConverter.distanceMeters(
            lat1: shenzhenWgs.lat, lon1: shenzhenWgs.lon,
            lat2: gcj.latitude, lon2: gcj.longitude
        )
        XCTAssertGreaterThan(shift, 200)
        XCTAssertLessThan(shift, 800)
    }

    // 6. 验证灵动岛状态模型里程/时速文案格式与旧版偏好设置兼容解码
    func testLiveActivityStateFormattingAndPreferencesMigration() throws {
        let now = Date()
        let shortRide = RideLiveActivityAttributes.ContentState(
            isActiveRiding: true,
            distanceMeters: 428.4,
            speedKmh: 22.6,
            averageSpeedKmh: 18.3,
            maxSpeedKmh: 25.1,
            rideStartTime: now,
            pointCount: 19,
            activityLabel: "骑行中"
        )
        XCTAssertEqual(shortRide.compactDistanceText, "428m")
        XCTAssertEqual(shortRide.distanceNumberText, "428")
        XCTAssertEqual(shortRide.distanceUnitText, "米")
        XCTAssertEqual(shortRide.speedRoundedText, "23")
        XCTAssertEqual(shortRide.speedDecimalText, "22.6")

        let longRide = RideLiveActivityAttributes.ContentState(
            isActiveRiding: true,
            distanceMeters: 2356.0,
            speedKmh: 19.2,
            averageSpeedKmh: 17.8,
            maxSpeedKmh: 26.0,
            rideStartTime: now,
            pointCount: 84,
            activityLabel: "骑行中"
        )
        XCTAssertEqual(longRide.compactDistanceText, "2.36km")
        XCTAssertEqual(longRide.distanceNumberText, "2.36")
        XCTAssertEqual(longRide.distanceUnitText, "公里")

        // 模拟旧版无 liveActivityEnabled 字段的 JSON 配置，确保升级不丢配置且默认开启灵动岛
        let legacyJSON = #"{"autoTrackingEnabled":true,"notifyOnParkingRecorded":false,"keepLowPowerStandbySession":true,"minRideDistanceMeters":80,"startRideSpeedKmh":9,"stationaryTimeoutSeconds":240}"#
        let decoded = try JSONDecoder().decode(TrackingPreferences.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(decoded.liveActivityEnabled)
        XCTAssertFalse(decoded.notifyOnParkingRecorded)
        XCTAssertEqual(decoded.minRideDistanceMeters, 80)
    }

    // 7. 验证常停熟地 65 米自动识别、原地更新不重复、以及快捷标签与实景照清理逻辑
    @MainActor
    func testFrequentSpotAutoRecognitionAndPhotoCleanup() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TLKeyTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LocalStore(customDirectory: tempDir)
        let spot = store.upsertFrequentSpot(
            name: "家",
            icon: "house.fill",
            wgsLatitude: 22.54000,
            wgsLongitude: 113.94000
        )
        XCTAssertEqual(store.frequentSpots.count, 1)
        XCTAssertEqual(spot.name, "家")

        // 在同一车棚偏移 25 米处停放，应自动认出「家」
        let nearRecord = ParkingRecord(
            id: UUID(),
            vehicleId: "car-1",
            vehicleName: "台铃妙恋",
            timestamp: Date(),
            wgsLatitude: 22.54020,
            wgsLongitude: 113.94005,
            gcjLatitude: 22.53740,
            gcjLongitude: 113.94485,
            horizontalAccuracy: 10,
            address: "粤海街道某小区车棚",
            addressPending: false,
            trigger: .bleDisconnected,
            note: "",
            rideId: nil,
            rideDistanceMeters: 1200
        )
        store.addParkingRecord(nearRecord)
        XCTAssertEqual(store.matchedFrequentSpot(for: nearRecord)?.name, "家")

        // 在同一位置修改熟地名，应原地覆盖而非新增重复熟地
        store.upsertFrequentSpot(
            name: "家楼下车棚",
            icon: "house.fill",
            wgsLatitude: 22.54015,
            wgsLongitude: 113.94002
        )
        XCTAssertEqual(store.frequentSpots.count, 1)
        XCTAssertEqual(store.matchedFrequentSpot(for: nearRecord)?.name, "家楼下车棚")

        // 距离 300 米外的陌生商场不应误匹配为「家」
        XCTAssertNil(store.matchedFrequentSpot(wgsLatitude: 22.54300, wgsLongitude: 113.94000))

        // 测试快捷状态标签与照片磁盘文件自动回收
        store.toggleParkingQuickTag(id: nearRecord.id, tag: .charging)
        XCTAssertTrue(store.parkingRecords[0].isChargingTagged)

        let dummyJPEG = Data([0xFF, 0xD8, 0xFF, 0xD9])
        store.saveParkingPhoto(recordId: nearRecord.id, jpegData: dummyJPEG)
        let savedPhotoURL = try XCTUnwrap(store.parkingPhotoURL(for: store.parkingRecords[0]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: savedPhotoURL.path))

        store.deleteParkingRecord(id: nearRecord.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: savedPhotoURL.path), "删除停车记录时应自动清理磁盘上的实景照片")
    }

    private func makePoint(lat: Double, lon: Double, speedMps: Double, offsetSec: TimeInterval, base: Date) -> RideTrackPoint {
        let gcj = CoordinateConverter.wgs84ToGcj02(latitude: lat, longitude: lon)
        return RideTrackPoint(
            timestamp: base.addingTimeInterval(offsetSec),
            wgsLatitude: lat,
            wgsLongitude: lon,
            gcjLatitude: gcj.latitude,
            gcjLongitude: gcj.longitude,
            speedMetersPerSecond: speedMps,
            horizontalAccuracy: 8.0
        )
    }
}
