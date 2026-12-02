import SwiftUI
import MapKit
import UIKit

struct HomeDashboardView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var store: LocalStore
    @EnvironmentObject private var bleManager: TailgBleManager
    @EnvironmentObject private var rideTracker: RideSessionTracker

    @State private var showBlePairSheet = false
    @State private var showLoginSheet = false
    @State private var showNavDialog = false
    @State private var selectedParkingDetail: ParkingRecord?
    @State private var toastMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    permissionBannerIfNeeded
                    vehicleStatusCard
                    if rideTracker.phase == .activeRiding || rideTracker.phase == .connectedArmed {
                        liveRidingCard
                    }
                    latestParkingCard
                    bleKeyControlCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("我的台铃妙恋")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showBlePairSheet = true
                    } label: {
                        Label("绑定蓝牙", systemImage: "dot.radiowaves.left.and.right")
                    }
                }
            }
            .sheet(isPresented: $showBlePairSheet) {
                BlePairSheetView()
            }
            .sheet(isPresented: $showLoginSheet) {
                LoginSheetView()
            }
            .sheet(item: $selectedParkingDetail) { rec in
                ParkingRecordDetailSheet(record: rec)
            }
            .confirmationDialog(
                "选择步行找车地图",
                isPresented: $showNavDialog,
                titleVisibility: .visible
            ) {
                if let latest = store.latestParking {
                    ForEach(MapNavigationHelper.availableMapApps()) { app in
                        Button(app.rawValue) {
                            MapNavigationHelper.openWalkingNavigation(to: latest, using: app)
                        }
                    }
                }
                Button("取消", role: .cancel) {}
            }
            .overlay(alignment: .bottom) {
                if let toastMessage {
                    Text(toastMessage)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.black.opacity(0.84), in: Capsule())
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }

    // MARK: - 1. 权限提醒横幅

    @ViewBuilder
    private var permissionBannerIfNeeded: some View {
        if !rideTracker.hasAlwaysPermission {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "location.slash.fill")
                        .foregroundStyle(.orange)
                    Text("建议开启「始终允许」定位权限")
                        .font(.subheadline.bold())
                    Spacer()
                }
                Text("只有开启「始终允许」并打开精确位置，手机锁屏揣兜里刷 NFC 骑车和关车时才能自动记下路线和停车点。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    if !rideTracker.hasAnyLocationPermission {
                        Button("立即授权定位") {
                            rideTracker.requestLocationPermissions()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else {
                        Button("升级为始终允许") {
                            rideTracker.requestLocationPermissions()
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }
            .padding(14)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    // MARK: - 2. 顶部车辆与守护状态卡

    private var vehicleStatusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(bleManager.isVehicleConnected ? Color.green.opacity(0.16) : Color.blue.opacity(0.12))
                        .frame(width: 48, height: 48)
                    Image(systemName: "scooter")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(bleManager.isVehicleConnected ? .green : .blue)
                }

                VStack(alignment: .leading, spacing: 4) {
                    if let vehicle = store.activeVehicle {
                        HStack(spacing: 6) {
                            Text(vehicle.displayName)
                                .font(.headline)
                            if store.vehicles.count > 1 {
                                Menu {
                                    ForEach(store.vehicles) { item in
                                        Button {
                                            Task { try? await container.switchActiveVehicle(id: item.id) }
                                        } label: {
                                            Label(
                                                item.displayName,
                                                systemImage: item.id == vehicle.id ? "checkmark.circle.fill" : "circle"
                                            )
                                        }
                                    }
                                } label: {
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.caption.bold())
                                        .padding(4)
                                        .background(Color(.tertiarySystemFill), in: Circle())
                                }
                            }
                        }
                        Text("\(vehicle.protocolLabel) · \(vehicle.peripheralUUID != nil ? "已绑定本机蓝牙" : "待关联本机蓝牙")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("尚未绑定您的台铃妙恋")
                            .font(.headline)
                        Text("站在车旁点右上角「绑定蓝牙」即可开启无感记录")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

            Divider()

            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(bleManager.isVehicleConnected ? Color.green : Color.gray)
                        .frame(width: 8, height: 8)
                    Text(bleManager.isVehicleConnected ? "车蓝牙已连接" : "车蓝牙待命监听中")
                        .font(.caption.weight(.medium))
                    if let rssi = bleManager.lastRssi, bleManager.isVehicleConnected {
                        Text("(\(rssi) dBm)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text(rideTracker.phase.badgeText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(rideTracker.phase == .activeRiding ? .green : .secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color(.tertiarySystemFill), in: Capsule())
            }

            if store.activeVehicle?.peripheralUUID == nil {
                Button {
                    showBlePairSheet = true
                } label: {
                    Label("现在扫描绑定妙恋蓝牙", systemImage: "wave.3.right")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    // MARK: - 3. 实时骑行动态卡片

    private var liveRidingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "record.circle.fill")
                    .foregroundStyle(.green)
                Text(rideTracker.phase == .activeRiding ? "正在记录本次骑行路线…" : "已连车，等待起步达 \(Int(store.preferences.minRideDistanceMeters)) 米确认骑行")
                    .font(.subheadline.bold())
                Spacer()
                if rideTracker.liveActivity.isIslandActive {
                    Text("灵动岛已上岛")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.18), in: Capsule())
                        .foregroundStyle(.green)
                } else {
                    Text(rideTracker.motionMonitor.currentActivityLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 0) {
                statPill(value: String(format: "%.2f", rideTracker.liveDistanceMeters / 1000.0), unit: "公里", label: "当前里程")
                statPill(value: String(format: "%.1f", rideTracker.liveSpeedKmh), unit: "km/h", label: "实时时速")
                statPill(value: "\(rideTracker.livePointCount)", unit: "点", label: "已采轨迹")
            }
        }
        .padding(16)
        .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 18))
    }

    private func statPill(value: String, unit: String, label: String) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(value).font(.title3.bold().monospacedDigit())
                Text(unit).font(.caption2).foregroundStyle(.secondary)
            }
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 4. 最近一次停放位置卡片

    private var latestParkingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("最近一次电动车停放位置", systemImage: "mappin.and.ellipse")
                    .font(.headline)
                Spacer()
                if let latest = store.latestParking {
                    if let distStr = rideTracker.distanceText(to: latest) {
                        Text(distStr)
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                            .foregroundStyle(.orange)
                    } else {
                        Text(latest.timestamp, style: .relative)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let latest = store.latestParking {
                Button {
                    selectedParkingDetail = latest
                } label: {
                    Map(initialPosition: .region(MKCoordinateRegion(
                        center: latest.gcjCoordinate,
                        latitudinalMeters: 260,
                        longitudinalMeters: 260
                    )), interactionModes: []) {
                        Annotation(latest.vehicleName, coordinate: latest.gcjCoordinate) {
                            ZStack {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 34, height: 34)
                                    .shadow(radius: 3)
                                Image(systemName: "scooter")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    // 关键：当最新停车点坐标变更时强制刷新小地图相机中心，防止视角停留在旧位置
                    .id("\(latest.id)-\(latest.gcjLatitude)-\(latest.gcjLongitude)")
                    .frame(height: 165)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)

                let matchedSpot = store.matchedFrequentSpot(for: latest)

                Button {
                    selectedParkingDetail = latest
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .center, spacing: 8) {
                            if let spot = matchedSpot {
                                Label(spot.name, systemImage: spot.icon)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.primary)
                                Text("常停熟地")
                                    .font(.system(size: 10, weight: .semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                                    .foregroundStyle(Color.accentColor)
                            } else {
                                Text(latest.displayAddress)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }

                        if matchedSpot != nil {
                            Text(latest.displayAddress)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        HStack(spacing: 8) {
                            Label(latest.trigger.title, systemImage: latest.trigger.badgeIcon)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("·")
                                .foregroundStyle(.secondary)
                            Text(latest.timestamp.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if latest.hasPhoto || !latest.quickTags.isEmpty || !latest.note.isEmpty {
                            HStack(spacing: 6) {
                                if latest.hasPhoto {
                                    Label("实景照", systemImage: "camera.fill")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Color.orange.opacity(0.14), in: Capsule())
                                        .foregroundStyle(.orange)
                                }
                                ForEach(latest.quickTags.prefix(3), id: \.self) { tag in
                                    Text(tag)
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Color(.tertiarySystemFill), in: Capsule())
                                        .foregroundStyle(.secondary)
                                }
                                if !latest.note.isEmpty {
                                    Text(latest.note)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                HStack(spacing: 10) {
                    Button {
                        let apps = MapNavigationHelper.availableMapApps()
                        if apps.count == 1 {
                            MapNavigationHelper.openWalkingNavigation(to: latest, using: .apple)
                        } else {
                            showNavDialog = true
                        }
                    } label: {
                        Label("步行导航找车", systemImage: "figure.walk.motion")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)

                    Button {
                        triggerManualPin()
                    } label: {
                        Label(rideTracker.isManualPinning ? "定位中…" : "记当前车位", systemImage: "plus.viewfinder")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .disabled(rideTracker.isManualPinning)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "parkingsign.circle")
                        .font(.system(size: 38))
                        .foregroundStyle(.secondary)
                    Text("暂无停放记录")
                        .font(.subheadline.weight(.medium))
                    Text("绑定妙恋蓝牙后，平时刷 NFC 骑车并关车离开时会自动在这里记下停放地点；你也可以现在点下方按钮手动记一次。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button {
                        triggerManualPin()
                    } label: {
                        Label(rideTracker.isManualPinning ? "正在获取定位…" : "立即记录当前位置", systemImage: "location.fill")
                            .font(.subheadline.bold())
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(rideTracker.isManualPinning)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    // MARK: - 5. 手机蓝牙钥匙 6 键面板

    private var bleKeyControlCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("手机蓝牙钥匙（备用控车）", systemImage: "key.radiowaves.forward.fill")
                    .font(.headline)
                Spacer()
                if !container.isLoggedIn {
                    Button("登录台铃启用") {
                        showLoginSheet = true
                    }
                    .font(.caption.bold())
                }
            }

            if let lastMsg = bleManager.lastControlMessage {
                Text(lastMsg)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10)
            ], spacing: 10) {
                ForEach(ControlAction.allCases) { action in
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        Task {
                            let res = await bleManager.sendControlAction(action)
                            showToast(res.message)
                        }
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: action.systemImage)
                                .font(.title3.weight(.semibold))
                            Text(action.title)
                                .font(.caption.weight(.medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(buttonBackground(for: action), in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(buttonForeground(for: action))
                    }
                    .disabled(bleManager.isControlBusy)
                }
            }

            if store.activeVehicle?.isLocalOnly == true || !container.isLoggedIn {
                Text("提示：平时刷 NFC 骑车无需登录即可自动记路线与停车点；若想忘带钥匙时用手机按键开锁，点右上「登录台铃启用」同步车辆密码即可。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private func buttonBackground(for action: ControlAction) -> Color {
        switch action {
        case .unlock, .powerOn:
            return Color.accentColor.opacity(0.15)
        case .lock, .powerOff:
            return Color.orange.opacity(0.15)
        case .seat, .find:
            return Color(.tertiarySystemFill)
        }
    }

    private func buttonForeground(for action: ControlAction) -> Color {
        switch action {
        case .unlock, .powerOn:
            return .accentColor
        case .lock, .powerOff:
            return .orange
        case .seat, .find:
            return .primary
        }
    }

    private func triggerManualPin() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task {
            do {
                let outcome = try await rideTracker.recordManualParkingNow()
                switch outcome {
                case .inserted:
                    showToast("✅ 已记录当前停车位置")
                case .mergedSameSpot:
                    showToast("📍 车位未移动，已为您刷新停放时间")
                }
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    private func showToast(_ text: String) {
        withAnimation {
            toastMessage = text
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if toastMessage == text {
                withAnimation {
                    toastMessage = nil
                }
            }
        }
    }
}
