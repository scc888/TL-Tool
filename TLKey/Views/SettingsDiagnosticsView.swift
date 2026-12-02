import SwiftUI
import UIKit

struct SettingsDiagnosticsView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var store: LocalStore
    @EnvironmentObject private var bleManager: TailgBleManager
    @EnvironmentObject private var rideTracker: RideSessionTracker
    @ObservedObject private var notifService = NotificationService.shared

    @State private var showLoginSheet = false
    @State private var showBlePairSheet = false
    @State private var selectedLogFilter: DiagnosticCategory?
    @State private var copiedBanner = false

    private var filteredLogs: [DiagnosticLogEntry] {
        guard let filter = selectedLogFilter else { return store.logs }
        return store.logs.filter { $0.category == filter }
    }

    var body: some View {
        NavigationStack {
            Form {
                accountSection
                permissionSection
                trackingPreferencesSection
                protocolKeysSection
                diagnosticsLogSection
            }
            .navigationTitle("设置与锁屏实测台")
            .sheet(isPresented: $showLoginSheet) {
                LoginSheetView()
            }
            .sheet(isPresented: $showBlePairSheet) {
                BlePairSheetView()
            }
            .overlay(alignment: .bottom) {
                if copiedBanner {
                    Text("已复制到剪贴板")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.black.opacity(0.82), in: Capsule())
                        .padding(.bottom, 16)
                }
            }
        }
    }

    // MARK: - 1. 账号与车辆管理

    private var accountSection: some View {
        Section("车辆与台铃账号") {
            if container.isLoggedIn {
                HStack {
                    Label("已登录：\(AppContainer.maskPhone(container.loggedInPhone))", systemImage: "person.crop.circle.badge.checkmark")
                    Spacer()
                    Button("同步车辆") {
                        Task { try? await container.refreshCloudVehicles() }
                    }
                    .disabled(container.isSyncingVehicles)
                }
            } else {
                Button {
                    showLoginSheet = true
                } label: {
                    Label("登录台铃官方账号（启用手机按键开锁）", systemImage: "person.badge.key.fill")
                }
            }

            Button {
                showBlePairSheet = true
            } label: {
                Label("重新扫描绑定妙恋蓝牙", systemImage: "dot.radiowaves.left.and.right")
            }

            if let vehicle = store.activeVehicle {
                LabeledContent("当前车辆", value: vehicle.displayName)
                LabeledContent("识别协议", value: vehicle.protocolLabel)
                LabeledContent("外设特征", value: bleManager.detectedServiceSummary)
            }

            if container.isLoggedIn {
                Button("退出台铃账号", role: .destructive) {
                    container.logout()
                }
            }
        }
    }

    // MARK: - 2. 权限健康体检

    private var permissionSection: some View {
        Section {
            HStack {
                Label("低功耗蓝牙", systemImage: "bolt.horizontal.circle.fill")
                Spacer()
                Text(bleManager.bluetoothStateText)
                    .foregroundStyle(bleManager.bluetoothState == .poweredOn ? .green : .orange)
            }

            HStack {
                Label("后台定位权限", systemImage: "location.circle.fill")
                Spacer()
                Text(rideTracker.hasAlwaysPermission ? "始终允许" : "未达始终允许")
                    .foregroundStyle(rideTracker.hasAlwaysPermission ? .green : .orange)
            }

            HStack {
                Label("灵动岛与实时活动", systemImage: "capsule.portrait.fill")
                Spacer()
                Text(rideTracker.liveActivity.isSystemEnabled ? "已允许" : "系统已关闭")
                    .foregroundStyle(rideTracker.liveActivity.isSystemEnabled ? .green : .orange)
            }

            HStack {
                Label("关车锁屏通知", systemImage: "bell.badge.fill")
                Spacer()
                if notifService.authorizationStatus == .authorized {
                    Text("已开启").foregroundStyle(.green)
                } else {
                    Button("开启通知") {
                        Task { _ = await notifService.requestPermission() }
                    }
                }
            }

            Button("打开系统权限设置页") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
        } header: {
            Text("锁屏无感记录权限体检")
        } footer: {
            Text("重要：请勿在 iPhone 多任务后台上滑强杀本 App；平时挂在后台待命时 GPS 卫星芯片处于休眠状态，几乎不耗电。")
        }
    }

    // MARK: - 3. 无感骑行与停车判定调节

    private var trackingPreferencesSection: some View {
        Section {
            Toggle("开启无感路线与关车自动记位置", isOn: Binding(
                get: { store.preferences.autoTrackingEnabled },
                set: { val in
                    store.preferences.autoTrackingEnabled = val
                    rideTracker.applyPreferencesChanged()
                    bleManager.refreshMonitoredVehicleConnection()
                }
            ))

            Toggle("骑行时在灵动岛显示实时信息", isOn: Binding(
                get: { store.preferences.liveActivityEnabled },
                set: { val in
                    store.preferences.liveActivityEnabled = val
                    rideTracker.applyPreferencesChanged()
                }
            ))

            Toggle("锁屏睡眠省电档保活（防黑屏断轨迹）", isOn: Binding(
                get: { store.preferences.keepLowPowerStandbySession },
                set: { val in
                    store.preferences.keepLowPowerStandbySession = val
                    rideTracker.applyPreferencesChanged()
                }
            ))

            Toggle("每次关车记录后推送通知提醒", isOn: $store.preferences.notifyOnParkingRecorded)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("防路过误触门槛（有效骑行距离）")
                    Spacer()
                    Text("\(Int(store.preferences.minRideDistanceMeters)) 米")
                        .foregroundStyle(.secondary)
                }
                Slider(value: $store.preferences.minRideDistanceMeters, in: 20...200, step: 10)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("骑行起步识别时速")
                    Spacer()
                    Text(String(format: "%.0f km/h", store.preferences.startRideSpeedKmh))
                        .foregroundStyle(.secondary)
                }
                Slider(value: $store.preferences.startRideSpeedKmh, in: 5...15, step: 1)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("原地长停不断蓝牙结算时长")
                    Spacer()
                    Text("\(Int(store.preferences.stationaryTimeoutSeconds / 60)) 分钟")
                        .foregroundStyle(.secondary)
                }
                Slider(value: $store.preferences.stationaryTimeoutSeconds, in: 60...600, step: 60)
            }
        } header: {
            Text("无感起止判定参数")
        }
    }

    // MARK: - 4. 可选 78/85 帧协议密钥

    private var protocolKeysSection: some View {
        Section {
            NavigationLink {
                ProtocolKeysConfigView()
            } label: {
                Label("78 / 85 帧协议 AES 密钥配置（可选）", systemImage: "key.horizontal.fill")
            }

            Button {
                UIPasteboard.general.string = store.exportBackupJSON()
                flashCopied()
            } label: {
                Label("复制全部停车与路线备份 JSON", systemImage: "square.and.arrow.up")
            }
        } header: {
            Text("高级与数据备份")
        } footer: {
            Text("已内置全套 78 / 85 / QGJ 协议常量，开箱即可直接蓝牙控车；仅在特殊批次车型需要自定义覆盖密钥时修改。")
        }
    }

    // MARK: - 5. 锁屏实车运行日志台

    private var diagnosticsLogSection: some View {
        Section {
            Picker("日志分类", selection: $selectedLogFilter) {
                Text("全部").tag(Optional<DiagnosticCategory>.none)
                ForEach(DiagnosticCategory.allCases, id: \.self) { cat in
                    Text(cat.rawValue).tag(Optional(cat))
                }
            }
            .pickerStyle(.segmented)

            HStack {
                Button("复制日志") {
                    let lines = filteredLogs.map { item in
                        "[\(item.timestamp.formatted(date: .omitted, time: .standard))][\(item.category.rawValue)] \(item.message)"
                    }.joined(separator: "\n")
                    UIPasteboard.general.string = lines
                    flashCopied()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("清空日志", role: .destructive) {
                    store.clearLogs()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if filteredLogs.isEmpty {
                Text("暂无运行日志")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(filteredLogs.prefix(80)) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(entry.category.rawValue)
                                .font(.caption2.bold())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                            Text(entry.timestamp.formatted(date: .omitted, time: .standard))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text(entry.message)
                            .font(.caption)
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            Text("锁屏实车运行流水日志（共 \(store.logs.count) 条）")
        }
    }

    private func flashCopied() {
        withAnimation { copiedBanner = true }
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation { copiedBanner = false }
        }
    }
}

struct ProtocolKeysConfigView: View {
    @State private var values: [String: String] = [:]
    @State private var savedMessage: String?

    var body: some View {
        Form {
            Section {
                ForEach(ProtocolKeys.allSlots) { slot in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(slot.title) · \(slot.modelTypesText)")
                            .font(.caption.weight(.semibold))
                        TextField("32 位十六进制 AES 密钥（可留空）", text: Binding(
                            get: { values[slot.id] ?? "" },
                            set: { values[slot.id] = $0 }
                        ))
                        .font(.caption.monospaced())
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    }
                }
            } footer: {
                Text("已预置默认协议密钥；自定义修改将加密保存在本机 Keychain，清空保存可恢复内置默认值。")
            }

            if let savedMessage {
                Section {
                    Text(savedMessage)
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            Section {
                Button("保存到本机钥匙串") {
                    for slot in ProtocolKeys.allSlots {
                        let raw = (values[slot.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        KeychainStore.shared.set(raw.isEmpty ? nil : raw, for: slot.keychainKey)
                    }
                    savedMessage = "已保存协议密钥配置"
                }
                .font(.headline)
            }
        }
        .navigationTitle("协议密钥配置")
        .onAppear {
            for slot in ProtocolKeys.allSlots {
                values[slot.id] = ProtocolKeys.resolve(slot) ?? ""
            }
        }
    }
}
