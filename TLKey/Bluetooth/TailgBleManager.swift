import Foundation
import CoreBluetooth
import Combine

struct BleControlOutcome {
    let action: ControlAction
    let success: Bool
    let message: String
    let elapsedMs: Int
}

/// 统一管理台铃蓝牙连接守护（支持锁屏后台自动重连恢复）与主动蓝牙钥匙控车会话
@MainActor
final class TailgBleManager: NSObject, ObservableObject {
    @Published private(set) var bluetoothState: CBManagerState = .unknown
    @Published private(set) var isScanning: Bool = false
    @Published private(set) var scannedDevices: [ScannedBleDevice] = []
    @Published private(set) var isVehicleConnected: Bool = false
    @Published private(set) var lastRssi: Int?
    @Published private(set) var detectedServiceSummary: String = "尚未连接探测"
    @Published private(set) var isControlBusy: Bool = false
    @Published private(set) var lastControlMessage: String?

    var onVehicleConnected: ((Vehicle) -> Void)?
    var onVehicleDisconnected: ((Vehicle) -> Void)?
    var onManualStartupSuccess: ((Vehicle, ControlAction) -> Void)?
    var onManualShutdownSuccess: ((Vehicle, ControlAction) -> Void)?

    private let store: LocalStore
    private var centralManager: CBCentralManager!
    private var monitoredPeripheral: CBPeripheral?
    private var discoveredPeripheralMap: [UUID: CBPeripheral] = [:]
    private var rssiTimer: Timer?
    private var isDiscoveringServices = false

    // GATT 特征缓存
    private var fee5Tx: CBCharacteristic?
    private var fee5Rx: CBCharacteristic?
    private var qgjVariant: QgjVariant?
    private var qgjTx: CBCharacteristic?
    private var qgjRx: CBCharacteristic?

    // 鉴权与安全单次等待器（防超时卡死、防重复 resume 闪退、支持过滤无关蓝牙通知帧）
    private var isAuthenticated: Bool = false
    private var bleToken: String?
    private var connectWaiter: SafeAsyncWaiter<Bool>?
    private var readyCharsWaiter: SafeAsyncWaiter<Bool>?
    private var packetFilter: ((Data, CBUUID) -> Bool)?
    private var packetWaiter: SafeAsyncWaiter<Data>?

    init(store: LocalStore) {
        self.store = store
        super.init()
        self.centralManager = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [
                CBCentralManagerOptionRestoreIdentifierKey: BleConstants.restoreIdentifier,
                CBCentralManagerOptionShowPowerAlertKey: true
            ]
        )
    }

    var bluetoothStateText: String {
        switch bluetoothState {
        case .poweredOn: return "蓝牙已开启"
        case .poweredOff: return "手机蓝牙已关闭"
        case .unauthorized: return "未授予蓝牙权限"
        case .unsupported: return "设备不支持低功耗蓝牙"
        case .resetting: return "蓝牙重置中"
        case .unknown: return "蓝牙初始化中"
        @unknown default: return "未知状态"
        }
    }

    // MARK: - 扫描与配对绑定

    func startScanning() {
        guard centralManager.state == .poweredOn else {
            store.log(.bluetooth, "无法开始扫描：\(bluetoothStateText)")
            return
        }
        scannedDevices.removeAll()
        isScanning = true
        store.log(.bluetooth, "开始扫描附近蓝牙车辆…")
        centralManager.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }

    func stopScanning() {
        guard isScanning else { return }
        centralManager.stopScan()
        isScanning = false
        store.log(.bluetooth, "已停止蓝牙扫描（共发现 \(scannedDevices.count) 个外设）")
    }

    func bindScannedDevice(_ item: ScannedBleDevice, toVehicleId vehicleId: String?) {
        stopScanning()
        store.bindPeripheral(
            uuid: item.id,
            bleName: item.name == "未命名蓝牙设备" ? nil : item.name,
            inferredModelType: item.inferredModelType,
            toVehicleId: vehicleId
        )
        store.log(.bluetooth, "已完成车辆蓝牙绑定：\(item.name) [\(item.id.uuidString.prefix(8))]")
        refreshMonitoredVehicleConnection()
    }

    // MARK: - 无感守护重连

    func refreshMonitoredVehicleConnection() {
        guard centralManager.state == .poweredOn else { return }

        guard let active = store.activeVehicle,
              let targetUUID = active.peripheralUUID else {
            disconnectCurrentPeripheralIfNeeded()
            return
        }

        if let current = monitoredPeripheral, current.identifier != targetUUID {
            centralManager.cancelPeripheralConnection(current)
            resetGattState()
            monitoredPeripheral = nil
            isVehicleConnected = false
        }

        let target: CBPeripheral? = monitoredPeripheral
            ?? discoveredPeripheralMap[targetUUID]
            ?? centralManager.retrievePeripherals(withIdentifiers: [targetUUID]).first

        guard let peripheral = target else {
            store.log(.bluetooth, "暂未从系统取回外设句柄，等待靠近广播…")
            return
        }

        monitoredPeripheral = peripheral
        peripheral.delegate = self

        if peripheral.state == .connected {
            if !isVehicleConnected {
                handleConnected(peripheral)
            }
            return
        }

        if store.preferences.autoTrackingEnabled && peripheral.state != .connecting {
            centralManager.connect(peripheral, options: nil)
            store.log(.bluetooth, "已挂起后台自动连接监听：\(active.displayName)")
        }
    }

    func disconnectCurrentPeripheralIfNeeded() {
        if let current = monitoredPeripheral {
            centralManager.cancelPeripheralConnection(current)
        }
        resetGattState()
        monitoredPeripheral = nil
        isVehicleConnected = false
    }

    // MARK: - 主动手机蓝牙钥匙控车

    func sendControlAction(_ action: ControlAction) async -> BleControlOutcome {
        guard !isControlBusy else {
            return BleControlOutcome(action: action, success: false, message: "正在执行上一条指令，请稍候", elapsedMs: 0)
        }
        guard centralManager.state == .poweredOn else {
            return BleControlOutcome(action: action, success: false, message: bluetoothStateText, elapsedMs: 0)
        }
        guard let vehicle = store.activeVehicle else {
            return BleControlOutcome(action: action, success: false, message: "请先绑定您的台铃妙恋蓝牙", elapsedMs: 0)
        }
        guard let peripheralUUID = vehicle.peripheralUUID else {
            return BleControlOutcome(action: action, success: false, message: "尚未关联本机蓝牙，请先点右上角“绑定蓝牙”", elapsedMs: 0)
        }
        if vehicle.isLocalOnly {
            return BleControlOutcome(
                action: action,
                success: false,
                message: "当前为免登录记录模式，如需手机按键开锁请先登录台铃账号同步车辆密码",
                elapsedMs: 0
            )
        }

        isControlBusy = true
        let startTime = Date()
        defer { isControlBusy = false }

        do {
            // 先确保已连接并完成 GATT 服务探测（这样即使云端 modelType=0 也能根据 FEB0/FFE1 识别出 QGJ 协议）
            let peripheral = try await ensureConnected(uuid: peripheralUUID)
            try await ensureAnyControlChannelReady(peripheral: peripheral)

            let effectiveModelType = resolveEffectiveModelType(for: vehicle)
            let proto = try ProtocolSelector.create(for: effectiveModelType)
            let uid = KeychainStore.shared.string(for: .authUid) ?? vehicle.userId
            if proto.requiresLogin && uid.isEmpty {
                throw ProtocolError("缺少账号 UID，请重新登录台铃账号")
            }

            let hadCachedAuth = isAuthenticated
            do {
                try await performProtocolAction(action: action, vehicle: vehicle, proto: proto, uid: uid, peripheral: peripheral)
            } catch {
                // 若复用了长连接的旧鉴权会话导致车端 Token 过期超时，自动清除会话重鉴权一次
                guard hadCachedAuth, peripheral.state == .connected else {
                    throw error
                }
                store.log(.control, "旧蓝牙会话已失效，正在自动重鉴权后重试…")
                isAuthenticated = false
                bleToken = nil
                try await performProtocolAction(action: action, vehicle: vehicle, proto: proto, uid: uid, peripheral: peripheral)
            }

            let ms = Int(Date().timeIntervalSince(startTime) * 1000)
            let msg = "\(action.title)成功（\(ms) ms）"
            lastControlMessage = msg
            store.log(.control, msg)

            if action.triggersParkingRecord {
                onManualShutdownSuccess?(vehicle, action)
            } else if action == .unlock || action == .powerOn {
                onManualStartupSuccess?(vehicle, action)
            }
            return BleControlOutcome(action: action, success: true, message: msg, elapsedMs: ms)
        } catch {
            isAuthenticated = false
            bleToken = nil
            let ms = Int(Date().timeIntervalSince(startTime) * 1000)
            let msg = "\(action.title)失败：\(error.localizedDescription)"
            lastControlMessage = msg
            store.log(.control, msg)
            return BleControlOutcome(action: action, success: false, message: msg, elapsedMs: ms)
        }
    }

    // MARK: - 内部控车编排

    private func performProtocolAction(
        action: ControlAction,
        vehicle: Vehicle,
        proto: VehicleProtocol,
        uid: String,
        peripheral: CBPeripheral
    ) async throws {
        if proto.family == .qgj {
            try await executeQgjControl(action: action, vehicle: vehicle, uid: uid, peripheral: peripheral)
        } else {
            try await executeFrameControl(action: action, vehicle: vehicle, protocolImpl: proto, uid: uid, peripheral: peripheral)
        }
    }

    private func resolveEffectiveModelType(for vehicle: Vehicle) -> Int {
        if vehicle.modelType != 0 {
            return vehicle.modelType
        }
        if qgjVariant != nil {
            return 8
        }
        if let inferred = BleConstants.inferModelType(fromName: vehicle.btName) {
            return inferred
        }
        return 0
    }

    private func hasAnyNotifyingChannel() -> Bool {
        if qgjTx != nil && qgjRx?.isNotifying == true { return true }
        if fee5Tx != nil && fee5Rx?.isNotifying == true { return true }
        return false
    }

    private func ensureConnected(uuid: UUID) async throws -> CBPeripheral {
        let target: CBPeripheral? = monitoredPeripheral
            ?? discoveredPeripheralMap[uuid]
            ?? centralManager.retrievePeripherals(withIdentifiers: [uuid]).first

        guard let peripheral = target else {
            throw ProtocolError("未找到已绑定的车辆外设，请靠近车辆重试")
        }
        monitoredPeripheral = peripheral
        peripheral.delegate = self

        if peripheral.state == .connected {
            return peripheral
        }

        connectWaiter?.fail(ProtocolError("连接请求已更新"))
        let waiter = SafeAsyncWaiter<Bool>()
        connectWaiter = waiter

        _ = try await waiter.wait(
            timeoutSeconds: 10,
            timeoutError: { ProtocolError("连接车辆蓝牙超时，请确认在车辆 5 米范围内") },
            onStart: {
                self.centralManager.connect(peripheral, options: nil)
            }
        )
        return peripheral
    }

    private func ensureAnyControlChannelReady(peripheral: CBPeripheral) async throws {
        if hasAnyNotifyingChannel() {
            return
        }

        readyCharsWaiter?.fail(ProtocolError("特征发现已更新"))
        let waiter = SafeAsyncWaiter<Bool>()
        readyCharsWaiter = waiter

        _ = try await waiter.wait(
            timeoutSeconds: 6,
            timeoutError: { ProtocolError("发现车辆蓝牙控车通道超时") },
            onStart: {
                if !self.isDiscoveringServices {
                    self.isDiscoveringServices = true
                    peripheral.discoverServices(nil)
                }
            }
        )
    }

    private func executeQgjControl(action: ControlAction, vehicle: Vehicle, uid: String, peripheral: CBPeripheral) async throws {
        guard let variant = qgjVariant, let tx = qgjTx, let rx = qgjRx else {
            throw ProtocolError("车辆未暴露 QGJ 蓝牙服务特征")
        }
        let cred = vehicle.credential(fallbackUid: uid)
        let pwd = cred.isShared ? (cred.childPassword ?? "") : cred.password
        guard !pwd.isEmpty else {
            throw ProtocolError("缺少车辆 QGJ 蓝牙密码，请在设置页点击“同步车辆”")
        }

        if !isAuthenticated {
            let cmd = (variant == .v1) ? QgjCodec.cmdV1Login : QgjCodec.cmdV2Login
            let loginPayload = try QgjCodec.loginPayload(password: pwd, uid: uid, variant: variant)
            let loginFrame = QgjCodec.frame(variant: variant, commandId: cmd, payload: loginPayload)
            let replyData = try await writeAndAwaitMatchingPacket(
                peripheral: peripheral,
                tx: tx,
                expectedRxUUID: rx.uuid,
                data: loginFrame,
                timeout: 5.0
            ) { incoming in
                guard let parsed = QgjCodec.parse(incoming) else { return false }
                return parsed.commandId == cmd || parsed.commandId < 0 || parsed.errorCode != nil
            }
            guard let parsed = QgjCodec.parse(replyData), parsed.errorCode == nil, QgjCodec.statusOk(parsed.payload) else {
                throw ProtocolError("QGJ 车辆拒绝蓝牙密码鉴权")
            }
            isAuthenticated = true
        }

        let ctrlPayload = QgjCodec.controlPayload(action: action)
        if variant == .v1 {
            // V1 的 ECU_SET_STATUS 为无应答指令，写入即完成
            let frame = QgjCodec.frame(variant: .v1, commandId: QgjCodec.cmdV1SetStatus, payload: ctrlPayload)
            writeData(peripheral: peripheral, characteristic: tx, data: frame)
        } else {
            let frame = QgjCodec.frame(variant: .v2, commandId: QgjCodec.cmdV2SetStatus, payload: ctrlPayload)
            let replyData = try await writeAndAwaitMatchingPacket(
                peripheral: peripheral,
                tx: tx,
                expectedRxUUID: rx.uuid,
                data: frame,
                timeout: 3.5
            ) { incoming in
                guard let parsed = QgjCodec.parse(incoming) else { return false }
                return parsed.commandId == QgjCodec.cmdV2SetStatus || parsed.commandId < 0 || parsed.errorCode != nil
            }
            guard let parsed = QgjCodec.parse(replyData), parsed.errorCode == nil, QgjCodec.statusOk(parsed.payload) else {
                throw ProtocolError("车辆拒绝执行 \(action.title)")
            }
        }
    }

    private func executeFrameControl(
        action: ControlAction,
        vehicle: Vehicle,
        protocolImpl: VehicleProtocol,
        uid: String,
        peripheral: CBPeripheral
    ) async throws {
        guard let tx = fee5Tx, let rx = fee5Rx else {
            throw ProtocolError("车辆未暴露 FEE5/FEB5 控车特征")
        }

        if !isAuthenticated || bleToken == nil {
            if protocolImpl.family == .legacy78 {
                try await Task.sleep(nanoseconds: 1_800_000_000)
            }
            let tokenReq = try protocolImpl.buildTokenRequest()
            let tokenReply = try await writeAndAwaitMatchingPacket(
                peripheral: peripheral,
                tx: tx,
                expectedRxUUID: rx.uuid,
                data: tokenReq,
                timeout: 5.0
            ) { incoming in
                guard let ev = try? protocolImpl.parseIncoming(data: incoming) else { return false }
                if case .token = ev { return true }
                return false
            }
            guard case .token(let token) = try protocolImpl.parseIncoming(data: tokenReply) else {
                throw ProtocolError("未能从车辆获取会话 Token")
            }
            bleToken = token

            if protocolImpl.requiresLogin {
                guard let loginFrame = try protocolImpl.buildLogin(token: token, credential: vehicle.credential(fallbackUid: uid)) else {
                    throw ProtocolError("生成车辆登录帧失败")
                }
                let authReply = try await writeAndAwaitMatchingPacket(
                    peripheral: peripheral,
                    tx: tx,
                    expectedRxUUID: rx.uuid,
                    data: loginFrame,
                    timeout: 5.0
                ) { incoming in
                    guard let ev = try? protocolImpl.parseIncoming(data: incoming) else { return false }
                    return ev == .authSuccess || ev == .authFailed
                }
                let authEvent = try protocolImpl.parseIncoming(data: authReply)
                guard authEvent == .authSuccess else {
                    throw ProtocolError("85 帧车辆蓝牙密码校验失败")
                }
            }
            isAuthenticated = true
        }

        guard let activeToken = bleToken else {
            throw ProtocolError("缺少会话 Token")
        }
        let cmdFrame = try protocolImpl.buildCommand(action: action, token: activeToken)
        let ackData = try await writeAndAwaitMatchingPacket(
            peripheral: peripheral,
            tx: tx,
            expectedRxUUID: rx.uuid,
            data: cmdFrame,
            timeout: 3.5
        ) { incoming in
            guard let ev = try? protocolImpl.parseIncoming(data: incoming) else { return false }
            if case .ack(let ackAction, _, _) = ev {
                return ackAction == action
            }
            return false
        }

        let event = try protocolImpl.parseIncoming(data: ackData)
        guard case .ack(let ackAction, let ok, _) = event, ackAction == action else {
            throw ProtocolError("未收到有效的控车应答帧")
        }
        guard ok else {
            throw ProtocolError("车辆返回拒绝状态")
        }
    }

    private func writeData(peripheral: CBPeripheral, characteristic: CBCharacteristic, data: Data) {
        let writeType: CBCharacteristicWriteType = characteristic.properties.contains(.write) ? .withResponse : .withoutResponse
        peripheral.writeValue(data, for: characteristic, type: writeType)
    }

    private func writeAndAwaitMatchingPacket(
        peripheral: CBPeripheral,
        tx: CBCharacteristic,
        expectedRxUUID: CBUUID,
        data: Data,
        timeout: TimeInterval,
        matcher: @escaping (Data) -> Bool
    ) async throws -> Data {
        packetWaiter?.fail(ProtocolError("等待队列已更新"))
        let waiter = SafeAsyncWaiter<Data>()
        packetWaiter = waiter
        packetFilter = { incomingData, charUUID in
            charUUID == expectedRxUUID && matcher(incomingData)
        }
        defer {
            if packetWaiter === waiter {
                packetWaiter = nil
                packetFilter = nil
            }
        }

        return try await waiter.wait(
            timeoutSeconds: timeout,
            timeoutError: { ProtocolError("等待车辆蓝牙应答超时") },
            onStart: {
                self.writeData(peripheral: peripheral, characteristic: tx, data: data)
            }
        )
    }

    private func handleConnected(_ peripheral: CBPeripheral) {
        isVehicleConnected = true
        peripheral.readRSSI()
        if !isDiscoveringServices {
            isDiscoveringServices = true
            peripheral.discoverServices(nil)
        }
        startRssiPolling()

        connectWaiter?.succeed(true)
        connectWaiter = nil

        if let vehicle = store.activeVehicle {
            store.log(.bluetooth, "已连接车辆蓝牙：\(vehicle.displayName)")
            onVehicleConnected?(vehicle)
        }
    }

    private func startRssiPolling() {
        rssiTimer?.invalidate()
        rssiTimer = Timer.scheduledTimer(withTimeInterval: 8.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isVehicleConnected, let p = self.monitoredPeripheral, p.state == .connected else { return }
                p.readRSSI()
            }
        }
    }

    private func resetGattState() {
        rssiTimer?.invalidate()
        rssiTimer = nil
        isDiscoveringServices = false
        lastRssi = nil
        fee5Tx = nil
        fee5Rx = nil
        qgjVariant = nil
        qgjTx = nil
        qgjRx = nil
        isAuthenticated = false
        bleToken = nil
    }
}

// MARK: - CBCentralManagerDelegate & CBPeripheralDelegate

extension TailgBleManager: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let restoredPeripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        Task { @MainActor in
            if let matched = restoredPeripherals.first {
                self.monitoredPeripheral = matched
                matched.delegate = self
                self.isVehicleConnected = (matched.state == .connected)
                self.store.log(.bluetooth, "系统在锁屏后台恢复了车辆蓝牙守护（当前状态：\(matched.state == .connected ? "已连接" : "监听中")）")
                if matched.state == .connected {
                    self.handleConnected(matched)
                }
            }
        }
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor in
            self.bluetoothState = state
            self.store.log(.bluetooth, "蓝牙适配器状态变更：\(self.bluetoothStateText)")
            if state == .poweredOn {
                self.refreshMonitoredVehicleConnection()
            } else {
                self.isVehicleConnected = false
                self.resetGattState()
                self.connectWaiter?.fail(ProtocolError("手机蓝牙未开启"))
                self.connectWaiter = nil
                self.readyCharsWaiter?.fail(ProtocolError("手机蓝牙未开启"))
                self.readyCharsWaiter = nil
                self.packetWaiter?.fail(ProtocolError("手机蓝牙未开启"))
                self.packetWaiter = nil
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let rawName = advName ?? peripheral.name
        let mfgData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let serviceUUIDs = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]
        let rssiInt = RSSI.intValue

        guard rssiInt < 0 && rssiInt > -105 else { return }

        Task { @MainActor in
            self.discoveredPeripheralMap[peripheral.identifier] = peripheral
            let displayName = (rawName?.isEmpty == false) ? rawName! : "未命名蓝牙设备"
            let mfgHex = mfgData.map { HexCodec.encode($0) }
            let inferredType = BleConstants.inferModelType(fromName: rawName)
            let likelyTailg = BleConstants.looksLikeTailg(name: rawName, serviceUUIDs: serviceUUIDs)

            var matchesCloud = false
            if let active = self.store.activeVehicle {
                if let btName = active.btName, !btName.isEmpty, displayName.hasPrefix(btName) || btName == displayName {
                    matchesCloud = true
                }
                if let targetMac = active.normalizedIdentityMac {
                    let candidates = QgjCodec.extractIdentityMacCandidates(manufacturerData: mfgData)
                    if candidates.contains(targetMac) || (mfgHex?.contains(targetMac) == true) {
                        matchesCloud = true
                    }
                }
            }

            let entry = ScannedBleDevice(
                id: peripheral.identifier,
                name: displayName,
                rssi: rssiInt,
                manufacturerHex: mfgHex,
                inferredModelType: inferredType,
                isLikelyTailg: likelyTailg || matchesCloud,
                matchesCloudVehicle: matchesCloud,
                lastSeen: Date()
            )

            if let idx = self.scannedDevices.firstIndex(where: { $0.id == entry.id }) {
                self.scannedDevices[idx] = entry
            } else {
                self.scannedDevices.append(entry)
            }

            self.scannedDevices.sort { lhs, rhs in
                if lhs.matchesCloudVehicle != rhs.matchesCloudVehicle { return lhs.matchesCloudVehicle }
                if lhs.isLikelyTailg != rhs.isLikelyTailg { return lhs.isLikelyTailg }
                return lhs.rssi > rhs.rssi
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            self.handleConnected(peripheral)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let errText = error?.localizedDescription ?? "未知原因"
        Task { @MainActor in
            self.connectWaiter?.fail(ProtocolError("连接失败：\(errText)"))
            self.connectWaiter = nil
            self.store.log(.bluetooth, "连接外设失败：\(errText)")
            if self.store.preferences.autoTrackingEnabled {
                self.refreshMonitoredVehicleConnection()
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            let wasConnected = self.isVehicleConnected
            self.isVehicleConnected = false
            self.resetGattState()
            self.readyCharsWaiter?.fail(ProtocolError("车辆蓝牙已断开"))
            self.readyCharsWaiter = nil
            self.packetWaiter?.fail(ProtocolError("车辆蓝牙已断开"))
            self.packetWaiter = nil
            self.packetFilter = nil

            if wasConnected, let vehicle = self.store.activeVehicle {
                self.store.log(.bluetooth, "车辆蓝牙已断开连接：\(vehicle.displayName)")
                self.onVehicleDisconnected?(vehicle)
            }

            if self.store.preferences.autoTrackingEnabled {
                central.connect(peripheral, options: nil)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard error == nil else { return }
        let val = RSSI.intValue
        Task { @MainActor in
            self.lastRssi = val
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        Task { @MainActor in
            self.isDiscoveringServices = false
            guard error == nil, let services = peripheral.services else {
                self.readyCharsWaiter?.fail(ProtocolError("发现车辆蓝牙服务失败"))
                self.readyCharsWaiter = nil
                return
            }
            let names = services.map { $0.uuid.uuidString.prefix(8) }.joined(separator: ", ")
            self.detectedServiceSummary = names.isEmpty ? "无公开服务" : "GATT: \(names)"

            var matchedControlService = false
            for service in services {
                if service.uuid == BleConstants.serviceFee5 ||
                    service.uuid == BleConstants.serviceQgjV2 ||
                    service.uuid == BleConstants.serviceQgjV1 {
                    matchedControlService = true
                    peripheral.discoverCharacteristics(nil, for: service)
                }
            }
            if !matchedControlService {
                self.readyCharsWaiter?.fail(ProtocolError("该蓝牙外设不包含台铃控车服务"))
                self.readyCharsWaiter = nil
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        Task { @MainActor in
            guard error == nil, let chars = service.characteristics else { return }
            if service.uuid == BleConstants.serviceQgjV2 {
                self.qgjVariant = .v2
                self.qgjTx = chars.first { $0.uuid == BleConstants.charQgjV2Tx }
                self.qgjRx = chars.first { $0.uuid == BleConstants.charQgjV2Rx }
                if let rx = self.qgjRx {
                    if rx.isNotifying {
                        self.readyCharsWaiter?.succeed(true)
                        self.readyCharsWaiter = nil
                    } else {
                        peripheral.setNotifyValue(true, for: rx)
                    }
                }
            } else if service.uuid == BleConstants.serviceQgjV1 && self.qgjVariant == nil {
                self.qgjVariant = .v1
                self.qgjTx = chars.first { $0.uuid == BleConstants.charQgjV1Tx }
                self.qgjRx = chars.first { $0.uuid == BleConstants.charQgjV1Rx }
                if let rx = self.qgjRx {
                    if rx.isNotifying {
                        self.readyCharsWaiter?.succeed(true)
                        self.readyCharsWaiter = nil
                    } else {
                        peripheral.setNotifyValue(true, for: rx)
                    }
                }
            } else if service.uuid == BleConstants.serviceFee5 {
                self.fee5Tx = chars.first { $0.uuid == BleConstants.charFeb5Tx }
                self.fee5Rx = chars.first { $0.uuid == BleConstants.charFeb6Rx }
                if let rx = self.fee5Rx {
                    if rx.isNotifying {
                        self.readyCharsWaiter?.succeed(true)
                        self.readyCharsWaiter = nil
                    } else {
                        peripheral.setNotifyValue(true, for: rx)
                    }
                }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        Task { @MainActor in
            if error == nil && characteristic.isNotifying {
                self.readyCharsWaiter?.succeed(true)
                self.readyCharsWaiter = nil
            } else if let error {
                self.readyCharsWaiter?.fail(ProtocolError("开启车辆蓝牙通知失败：\(error.localizedDescription)"))
                self.readyCharsWaiter = nil
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let value = characteristic.value else { return }
        let charUUID = characteristic.uuid
        Task { @MainActor in
            // 仅当收到符合当前等待特征及协议语义的数据包时才唤醒等待器，忽略车端心跳或无关通知杂包
            if let waiter = self.packetWaiter,
               let filter = self.packetFilter,
               filter(value, charUUID) {
                self.packetWaiter = nil
                self.packetFilter = nil
                waiter.succeed(value)
            }
        }
    }
}
