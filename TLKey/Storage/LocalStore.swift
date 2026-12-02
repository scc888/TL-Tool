import Foundation
import Combine

enum ParkingUpsertOutcome: Equatable {
    case inserted(ParkingRecord)
    case mergedSameSpot(ParkingRecord)
}

/// 本地持久化仓库：保存车辆配置、历史停车记录（含同地防重合并）、骑行轨迹以及锁屏实测日志
@MainActor
final class LocalStore: ObservableObject {
    @Published private(set) var vehicles: [Vehicle] = []
    @Published private(set) var activeVehicleId: String?
    @Published private(set) var parkingRecords: [ParkingRecord] = []
    @Published private(set) var frequentSpots: [FrequentSpot] = []
    @Published private(set) var rideRecords: [RideRecord] = []
    @Published private(set) var logs: [DiagnosticLogEntry] = []
    @Published var preferences: TrackingPreferences = TrackingPreferences() {
        didSet {
            saveJSON(preferences, to: preferencesURL)
        }
    }

    private let baseDirectory: URL
    private let photosDirectory: URL
    private let vehiclesURL: URL
    private let activeVehicleURL: URL
    private let parkingURL: URL
    private let frequentSpotsURL: URL
    private let ridesURL: URL
    private let logsURL: URL
    private let preferencesURL: URL

    private let maxParkingCount = 300
    private let maxRideCount = 150
    private let maxLogCount = 400

    init(customDirectory: URL? = nil) {
        let fm = FileManager.default
        let root = customDirectory ?? (fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory)
            .appendingPathComponent("TLKeyData", isDirectory: true)
        let photosDir = root.appendingPathComponent("ParkingPhotos", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? fm.createDirectory(at: photosDir, withIntermediateDirectories: true)

        self.baseDirectory = root
        self.photosDirectory = photosDir
        self.vehiclesURL = root.appendingPathComponent("vehicles.json")
        self.activeVehicleURL = root.appendingPathComponent("active_vehicle.json")
        self.parkingURL = root.appendingPathComponent("parking_records.json")
        self.frequentSpotsURL = root.appendingPathComponent("frequent_spots.json")
        self.ridesURL = root.appendingPathComponent("ride_records.json")
        self.logsURL = root.appendingPathComponent("diagnostic_logs.json")
        self.preferencesURL = root.appendingPathComponent("preferences.json")

        loadAll()
    }

    var activeVehicle: Vehicle? {
        if let id = activeVehicleId, let matched = vehicles.first(where: { $0.id == id }) {
            return matched
        }
        return vehicles.first
    }

    var latestParking: ParkingRecord? {
        if let activeId = activeVehicle?.id {
            return parkingRecords.first(where: { $0.vehicleId == activeId }) ?? parkingRecords.first
        }
        return parkingRecords.first
    }

    // MARK: - 车辆管理

    func upsertVehicle(_ vehicle: Vehicle, makeActive: Bool = false) {
        if let index = vehicles.firstIndex(where: { $0.id == vehicle.id }) {
            vehicles[index] = vehicles[index].merged(with: vehicle)
            if let uuid = vehicle.peripheralUUID {
                vehicles[index].peripheralUUID = uuid
            }
            vehicles[index].isLocalOnly = vehicle.isLocalOnly
        } else {
            vehicles.append(vehicle)
        }
        if makeActive || activeVehicleId == nil {
            activeVehicleId = vehicle.id
            saveJSON(activeVehicleId, to: activeVehicleURL)
        }
        saveJSON(vehicles, to: vehiclesURL)
    }

    func mergeServerVehicleList(_ items: [Vehicle]) {
        for fresh in items {
            if let index = vehicles.firstIndex(where: { $0.id == fresh.id }) {
                vehicles[index] = vehicles[index].merged(with: fresh)
            } else {
                vehicles.append(fresh)
            }
        }
        if activeVehicleId == nil, let using = vehicles.first(where: { $0.isUsing }) ?? vehicles.first {
            activeVehicleId = using.id
            saveJSON(activeVehicleId, to: activeVehicleURL)
        }
        saveJSON(vehicles, to: vehiclesURL)
    }

    func selectVehicle(id: String) {
        guard vehicles.contains(where: { $0.id == id }) else { return }
        activeVehicleId = id
        saveJSON(activeVehicleId, to: activeVehicleURL)
    }

    func bindPeripheral(uuid: UUID, bleName: String?, inferredModelType: Int?, toVehicleId id: String?) {
        if let id, let idx = vehicles.firstIndex(where: { $0.id == id }) {
            vehicles[idx].peripheralUUID = uuid
            if let bleName, !bleName.isEmpty {
                vehicles[idx].btName = bleName
            }
            if vehicles[idx].modelType == 0, let inferredModelType {
                vehicles[idx].modelType = inferredModelType
            }
            activeVehicleId = id
        } else {
            let localId = "local-\(uuid.uuidString.prefix(8))"
            let displayName = (bleName?.isEmpty == false) ? "台铃妙恋 (\(bleName!))" : "台铃妙恋 TDT7S016Z"
            let localVehicle = Vehicle(
                id: localId,
                name: displayName,
                carType: "TDT7S016Z",
                modelType: inferredModelType ?? 0,
                btName: bleName,
                peripheralUUID: uuid,
                isLocalOnly: true
            )
            upsertVehicle(localVehicle, makeActive: true)
            return
        }
        saveJSON(vehicles, to: vehiclesURL)
        saveJSON(activeVehicleId, to: activeVehicleURL)
    }

    func removeVehicle(id: String) {
        vehicles.removeAll { $0.id == id }
        if activeVehicleId == id {
            activeVehicleId = vehicles.first?.id
            saveJSON(activeVehicleId, to: activeVehicleURL)
        }
        saveJSON(vehicles, to: vehiclesURL)
    }

    // MARK: - 停车与骑行记录（含智能防重复合并）

    /// 新增或合并停车记录：
    /// - 若车并未骑走（新记录无关联新骑行 rideId）且与该车最近一次停放位置距离 < 45 米；
    /// - 或两次触发间隔 < 3 分钟且距离 < 65 米（如先点断电、再点上锁、随后走开断蓝牙连环触发）；
    /// 则原地刷新上一条记录的时间与更优坐标，保留原备注与骑行里程，绝不重复刷屏。
    @discardableResult
    func addParkingRecord(_ record: ParkingRecord) -> ParkingUpsertOutcome {
        if let latestIdx = parkingRecords.firstIndex(where: { $0.vehicleId == record.vehicleId }) {
            let existing = parkingRecords[latestIdx]
            if Self.shouldMergeParking(existing: existing, incoming: record) {
                let merged = Self.mergeParking(existing: existing, incoming: record)
                parkingRecords.remove(at: latestIdx)
                parkingRecords.insert(merged, at: 0)
                saveJSON(parkingRecords, to: parkingURL)
                return .mergedSameSpot(merged)
            }
        }

        parkingRecords.insert(record, at: 0)
        if parkingRecords.count > maxParkingCount {
            let evicted = Array(parkingRecords.dropFirst(maxParkingCount))
            parkingRecords = Array(parkingRecords.prefix(maxParkingCount))
            for old in evicted {
                deletePhotoFileIfUnreferenced(old.photoFilename)
            }
        }
        saveJSON(parkingRecords, to: parkingURL)
        return .inserted(record)
    }

    static func shouldMergeParking(existing: ParkingRecord, incoming: ParkingRecord) -> Bool {
        let dist = CoordinateConverter.distanceMeters(
            lat1: existing.wgsLatitude, lon1: existing.wgsLongitude,
            lat2: incoming.wgsLatitude, lon2: incoming.wgsLongitude
        )
        let timeGap = abs(incoming.timestamp.timeIntervalSince(existing.timestamp))

        // 1. 中间没有发生真实骑行（手动连点“记当前车位”或原地重复锁车），距离 < 45 米视为同一车位
        if incoming.rideId == nil && dist < 45.0 {
            return true
        }
        // 2. 短时间连环触发（如点断电 + 点上锁 + 走开断蓝牙，3 分钟内且距离 < 65 米）
        if timeGap < 180.0 && dist < 65.0 {
            return true
        }
        // 3. 地址文字完全一致且无新骑行，30 分钟内不重复新增
        if incoming.rideId == nil,
           let addr1 = existing.address, !addr1.isEmpty,
           let addr2 = incoming.address, addr1 == addr2,
           timeGap < 1800.0 {
            return true
        }
        return false
    }

    private static func mergeParking(existing: ParkingRecord, incoming: ParkingRecord) -> ParkingRecord {
        var merged = existing
        merged.timestamp = max(existing.timestamp, incoming.timestamp)
        // 若新定位精度更好，采用更精准的坐标
        if incoming.horizontalAccuracy > 0 && (existing.horizontalAccuracy <= 0 || incoming.horizontalAccuracy <= existing.horizontalAccuracy) {
            merged.wgsLatitude = incoming.wgsLatitude
            merged.wgsLongitude = incoming.wgsLongitude
            merged.gcjLatitude = incoming.gcjLatitude
            merged.gcjLongitude = incoming.gcjLongitude
            merged.horizontalAccuracy = incoming.horizontalAccuracy
        }
        if let newAddr = incoming.address, !newAddr.isEmpty {
            merged.address = newAddr
            merged.addressPending = false
        }
        if !incoming.note.isEmpty {
            merged.note = incoming.note
        }
        if !incoming.quickTags.isEmpty {
            var combined = merged.quickTags
            for tag in incoming.quickTags where !combined.contains(tag) {
                combined.append(tag)
            }
            merged.quickTags = combined
        }
        if let incomingPhoto = incoming.photoFilename, !incomingPhoto.isEmpty {
            merged.photoFilename = incomingPhoto
        }
        if merged.rideId == nil, let rId = incoming.rideId {
            merged.rideId = rId
            merged.rideDistanceMeters = incoming.rideDistanceMeters
            merged.trigger = incoming.trigger
        }
        return merged
    }

    /// 清理历史列表中相邻同地重复项（返回合并移除的条数）
    @discardableResult
    func deduplicateParkingRecords() -> Int {
        guard parkingRecords.count > 1 else { return 0 }
        // 按时间从旧到新依次归并，最后再倒序排列
        let chronological = parkingRecords.sorted { $0.timestamp < $1.timestamp }
        var compacted: [ParkingRecord] = []
        for item in chronological {
            if let lastIdx = compacted.lastIndex(where: { $0.vehicleId == item.vehicleId }),
               Self.shouldMergeParking(existing: compacted[lastIdx], incoming: item) {
                compacted[lastIdx] = Self.mergeParking(existing: compacted[lastIdx], incoming: item)
            } else {
                compacted.append(item)
            }
        }
        let result = compacted.sorted { $0.timestamp > $1.timestamp }
        let removedCount = parkingRecords.count - result.count
        if removedCount > 0 {
            parkingRecords = result
            saveJSON(parkingRecords, to: parkingURL)
        }
        return removedCount
    }

    func updateParkingAddress(id: UUID, address: String) {
        guard let index = parkingRecords.firstIndex(where: { $0.id == id }) else { return }
        parkingRecords[index].address = address
        parkingRecords[index].addressPending = false
        _ = deduplicateParkingRecords()
        saveJSON(parkingRecords, to: parkingURL)
    }

    func updateParkingNote(id: UUID, note: String) {
        guard let index = parkingRecords.firstIndex(where: { $0.id == id }) else { return }
        parkingRecords[index].note = note
        saveJSON(parkingRecords, to: parkingURL)
    }

    func toggleParkingQuickTag(id: UUID, tag: ParkingQuickTag) {
        guard let index = parkingRecords.firstIndex(where: { $0.id == id }) else { return }
        let raw = tag.rawValue
        if let pos = parkingRecords[index].quickTags.firstIndex(of: raw) {
            parkingRecords[index].quickTags.remove(at: pos)
        } else {
            parkingRecords[index].quickTags.append(raw)
        }
        saveJSON(parkingRecords, to: parkingURL)
    }

    // MARK: - 车位实景照本地存取

    func parkingPhotoURL(for record: ParkingRecord) -> URL? {
        guard let name = record.photoFilename, !name.isEmpty else { return nil }
        let url = photosDirectory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func saveParkingPhoto(recordId: UUID, jpegData: Data) {
        guard let index = parkingRecords.firstIndex(where: { $0.id == recordId }) else { return }
        let oldFilename = parkingRecords[index].photoFilename
        let filename = "spot-\(recordId.uuidString).jpg"
        let dest = photosDirectory.appendingPathComponent(filename)
        try? FileManager.default.createDirectory(at: photosDirectory, withIntermediateDirectories: true)
        try? jpegData.write(to: dest, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        parkingRecords[index].photoFilename = filename
        saveJSON(parkingRecords, to: parkingURL)
        if let oldFilename, oldFilename != filename {
            deletePhotoFileIfUnreferenced(oldFilename)
        }
    }

    func removeParkingPhoto(recordId: UUID) {
        guard let index = parkingRecords.firstIndex(where: { $0.id == recordId }) else { return }
        let oldFilename = parkingRecords[index].photoFilename
        parkingRecords[index].photoFilename = nil
        saveJSON(parkingRecords, to: parkingURL)
        deletePhotoFileIfUnreferenced(oldFilename)
    }

    private func deletePhotoFileIfUnreferenced(_ filename: String?) {
        guard let filename, !filename.isEmpty else { return }
        let stillUsed = parkingRecords.contains { $0.photoFilename == filename }
        guard !stillUsed else { return }
        let url = photosDirectory.appendingPathComponent(filename)
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: - 常停熟地自动记忆（标记一次，后续 65 米内自动识别）

    func matchedFrequentSpot(wgsLatitude: Double, wgsLongitude: Double) -> FrequentSpot? {
        var bestSpot: FrequentSpot?
        var bestDist = Double.greatestFiniteMagnitude
        for spot in frequentSpots {
            let dist = CoordinateConverter.distanceMeters(
                lat1: wgsLatitude, lon1: wgsLongitude,
                lat2: spot.wgsLatitude, lon2: spot.wgsLongitude
            )
            if dist <= spot.radiusMeters && dist < bestDist {
                bestDist = dist
                bestSpot = spot
            }
        }
        return bestSpot
    }

    func matchedFrequentSpot(for record: ParkingRecord) -> FrequentSpot? {
        matchedFrequentSpot(wgsLatitude: record.wgsLatitude, wgsLongitude: record.wgsLongitude)
    }

    @discardableResult
    func upsertFrequentSpot(
        name: String,
        icon: String,
        wgsLatitude: Double,
        wgsLongitude: Double,
        radiusMeters: Double = 65.0
    ) -> FrequentSpot {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "常停点" : trimmed
        // 若当前坐标已在某个已有熟地范围内，直接原地更新它的名称和图标，避免同一地点叠出多个熟地
        if let existing = matchedFrequentSpot(wgsLatitude: wgsLatitude, wgsLongitude: wgsLongitude),
           let idx = frequentSpots.firstIndex(where: { $0.id == existing.id }) {
            frequentSpots[idx].name = finalName
            frequentSpots[idx].icon = icon
            frequentSpots[idx].wgsLatitude = wgsLatitude
            frequentSpots[idx].wgsLongitude = wgsLongitude
            frequentSpots[idx].radiusMeters = radiusMeters
            saveJSON(frequentSpots, to: frequentSpotsURL)
            return frequentSpots[idx]
        }

        let created = FrequentSpot(
            name: finalName,
            icon: icon,
            wgsLatitude: wgsLatitude,
            wgsLongitude: wgsLongitude,
            radiusMeters: radiusMeters
        )
        frequentSpots.insert(created, at: 0)
        saveJSON(frequentSpots, to: frequentSpotsURL)
        return created
    }

    func deleteFrequentSpot(id: UUID) {
        frequentSpots.removeAll { $0.id == id }
        saveJSON(frequentSpots, to: frequentSpotsURL)
    }

    func deleteParkingRecord(id: UUID) {
        let target = parkingRecords.first { $0.id == id }
        parkingRecords.removeAll { $0.id == id }
        saveJSON(parkingRecords, to: parkingURL)
        deletePhotoFileIfUnreferenced(target?.photoFilename)
    }

    func clearAllParkingRecords() {
        parkingRecords.removeAll()
        saveJSON(parkingRecords, to: parkingURL)
        if let files = try? FileManager.default.contentsOfDirectory(at: photosDirectory, includingPropertiesForKeys: nil) {
            for f in files {
                try? FileManager.default.removeItem(at: f)
            }
        }
    }

    func addRideRecord(_ record: RideRecord) {
        rideRecords.insert(record, at: 0)
        if rideRecords.count > maxRideCount {
            rideRecords = Array(rideRecords.prefix(maxRideCount))
        }
        saveJSON(rideRecords, to: ridesURL)
    }

    func updateRideAddresses(id: UUID, startAddress: String?, endAddress: String?) {
        guard let index = rideRecords.firstIndex(where: { $0.id == id }) else { return }
        if let startAddress, !startAddress.isEmpty {
            rideRecords[index].startAddress = startAddress
        }
        if let endAddress, !endAddress.isEmpty {
            rideRecords[index].endAddress = endAddress
        }
        saveJSON(rideRecords, to: ridesURL)
    }

    func deleteRideRecord(id: UUID) {
        rideRecords.removeAll { $0.id == id }
        saveJSON(rideRecords, to: ridesURL)
    }

    // MARK: - 诊断日志

    func log(_ category: DiagnosticCategory, _ message: String) {
        let entry = DiagnosticLogEntry(timestamp: Date(), category: category, message: message)
        logs.insert(entry, at: 0)
        if logs.count > maxLogCount {
            logs = Array(logs.prefix(maxLogCount))
        }
        saveJSON(logs, to: logsURL)
    }

    func clearLogs() {
        logs.removeAll()
        saveJSON(logs, to: logsURL)
    }

    func exportBackupJSON() -> String {
        struct BackupPayload: Codable {
            let exportedAt: Date
            let vehicles: [Vehicle]
            let frequentSpots: [FrequentSpot]
            let parkingRecords: [ParkingRecord]
            let rideRecords: [RideRecord]
        }
        let payload = BackupPayload(
            exportedAt: Date(),
            vehicles: vehicles,
            frequentSpots: frequentSpots,
            parkingRecords: parkingRecords,
            rideRecords: rideRecords
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    // MARK: - 私有读写

    private func loadAll() {
        vehicles = loadJSON([Vehicle].self, from: vehiclesURL) ?? []
        activeVehicleId = loadJSON(String.self, from: activeVehicleURL) ?? vehicles.first?.id
        parkingRecords = loadJSON([ParkingRecord].self, from: parkingURL) ?? []
        frequentSpots = loadJSON([FrequentSpot].self, from: frequentSpotsURL) ?? []
        rideRecords = loadJSON([RideRecord].self, from: ridesURL) ?? []
        logs = loadJSON([DiagnosticLogEntry].self, from: logsURL) ?? []
        if let savedPrefs = loadJSON(TrackingPreferences.self, from: preferencesURL) {
            preferences = savedPrefs
        }
        // 启动时自动归并旧数据中的相邻重复停车记录
        _ = deduplicateParkingRecords()
    }

    private func saveJSON<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func loadJSON<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }
}
