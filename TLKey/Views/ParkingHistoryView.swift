import SwiftUI
import MapKit

struct ParkingHistoryView: View {
    @EnvironmentObject private var store: LocalStore
    @EnvironmentObject private var rideTracker: RideSessionTracker

    @State private var preset: TimeFilterPreset = .all
    @State private var customStart: Date = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    @State private var customEnd: Date = Date()
    @State private var searchText: String = ""

    @State private var selectedRecord: ParkingRecord?
    @State private var navTargetRecord: ParkingRecord?
    @State private var showNavDialog = false
    @State private var showClearConfirm = false
    @State private var toastMessage: String?

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private var filteredRecords: [ParkingRecord] {
        store.parkingRecords.filter { item in
            guard TimeFilterHelper.matches(
                date: item.timestamp,
                preset: preset,
                customStart: customStart,
                customEnd: customEnd
            ) else {
                return false
            }
            let kw = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !kw.isEmpty else { return true }
            return item.displayAddress.localizedCaseInsensitiveContains(kw)
                || item.note.localizedCaseInsensitiveContains(kw)
                || item.vehicleName.localizedCaseInsensitiveContains(kw)
        }
    }

    private var dayGroups: [DayGroup<ParkingRecord>] {
        TimeFilterHelper.groupByDay(items: filteredRecords, dateOf: \.timestamp)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    DateRangeFilterBar(
                        preset: $preset,
                        customStart: $customStart,
                        customEnd: $customEnd
                    )
                    .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                }

                if dayGroups.isEmpty {
                    Section {
                        ContentUnavailableView(
                            store.parkingRecords.isEmpty ? "暂无关车停放记录" : "该筛选条件下没有停放记录",
                            systemImage: "parkingsign.circle",
                            description: Text(store.parkingRecords.isEmpty
                                ? "每次你刷 NFC 或拧钥匙骑行停稳离开时，都会自动记录停放位置与时间。"
                                : "试试切换上方时间范围或清空搜索关键词。")
                        )
                        .padding(.vertical, 20)
                    }
                } else {
                    ForEach(dayGroups) { group in
                        Section {
                            ForEach(group.items) { record in
                                parkingRow(record)
                            }
                            .onDelete { offsets in
                                let ids = offsets.map { group.items[$0].id }
                                for id in ids {
                                    store.deleteParkingRecord(id: id)
                                }
                            }
                        } header: {
                            HStack {
                                Text(group.title)
                                Spacer()
                                Text("共 \(group.items.count) 次")
                                    .font(.caption2)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $searchText, prompt: "搜索街道、地标或车位备注…")
            .navigationTitle("停车本")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if !store.parkingRecords.isEmpty {
                        Menu {
                            Button {
                                let merged = store.deduplicateParkingRecords()
                                showToast(merged > 0 ? "已合并清理 \(merged) 条相邻同地重复记录" : "当前没有重复记录需要清理")
                            } label: {
                                Label("合并相邻重复车位", systemImage: "arrow.triangle.merge")
                            }

                            Button(role: .destructive) {
                                showClearConfirm = true
                            } label: {
                                Label("清空全部停放记录", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }
            .sheet(item: $selectedRecord) { record in
                ParkingRecordDetailSheet(record: record)
            }
            .confirmationDialog(
                "选择步行找车地图",
                isPresented: $showNavDialog,
                titleVisibility: .visible
            ) {
                if let target = navTargetRecord {
                    ForEach(MapNavigationHelper.availableMapApps()) { app in
                        Button(app.rawValue) {
                            MapNavigationHelper.openWalkingNavigation(to: target, using: app)
                        }
                    }
                }
                Button("取消", role: .cancel) {}
            }
            .alert("确认清空全部停放记录？", isPresented: $showClearConfirm) {
                Button("清空全部", role: .destructive) {
                    store.clearAllParkingRecords()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("清空后无法恢复，历史骑行路线不受影响。")
            }
            .overlay(alignment: .bottom) {
                if let toastMessage {
                    Text(toastMessage)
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

    private func parkingRow(_ record: ParkingRecord) -> some View {
        HStack(alignment: .center, spacing: 12) {
            // 左侧：醒目时分 + 距我直线距离
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.timeFormatter.string(from: record.timestamp))
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(.primary)

                if let distStr = rideTracker.distanceText(to: record) {
                    Text(distStr)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(distStr == "就在车旁" ? .green : .secondary)
                } else {
                    Text(record.timestamp, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(width: 68, alignment: .leading)

            // 中间：点击打开详情与备注编辑
            Button {
                selectedRecord = record
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(record.displayAddress)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    if !record.note.isEmpty {
                        Label(record.note, systemImage: "note.text")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        Text(record.trigger.title)
                        if let dist = record.rideDistanceMeters, dist >= 30 {
                            Text("·")
                            Text(dist >= 1000 ? String(format: "骑行 %.2fkm", dist / 1000.0) : String(format: "骑行 %.0fm", dist))
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            // 右侧：独立的一键步行找车快捷按钮
            Button {
                let apps = MapNavigationHelper.availableMapApps()
                if apps.count == 1 {
                    MapNavigationHelper.openWalkingNavigation(to: record, using: .apple)
                } else {
                    navTargetRecord = record
                    showNavDialog = true
                }
            } label: {
                Image(systemName: "figure.walk")
                    .font(.subheadline.bold())
                    .foregroundStyle(.orange)
                    .frame(width: 36, height: 36)
                    .background(Color.orange.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("步行导航到此车位")
        }
        .padding(.vertical, 4)
    }

    private func showToast(_ text: String) {
        withAnimation { toastMessage = text }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if toastMessage == text {
                withAnimation { toastMessage = nil }
            }
        }
    }
}

struct ParkingRecordDetailSheet: View {
    @EnvironmentObject private var store: LocalStore
    @EnvironmentObject private var rideTracker: RideSessionTracker
    @Environment(\.dismiss) private var dismiss

    let record: ParkingRecord
    @State private var noteDraft: String = ""
    @State private var showNavDialog = false

    private var linkedRide: RideRecord? {
        guard let rideId = record.rideId else { return nil }
        return store.rideRecords.first { $0.id == rideId }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Map(initialPosition: .region(MKCoordinateRegion(
                        center: record.gcjCoordinate,
                        latitudinalMeters: 240,
                        longitudinalMeters: 240
                    ))) {
                        Annotation(record.vehicleName, coordinate: record.gcjCoordinate) {
                            VStack(spacing: 2) {
                                ZStack {
                                    Circle()
                                        .fill(Color.orange)
                                        .frame(width: 38, height: 38)
                                        .shadow(radius: 4)
                                    Image(systemName: "scooter")
                                        .foregroundStyle(.white)
                                        .font(.headline)
                                }
                                Text("停放处")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }
                        }
                    }
                    .id("\(record.id)-\(record.gcjLatitude)-\(record.gcjLongitude)")
                    .frame(height: 250)
                    .clipShape(RoundedRectangle(cornerRadius: 16))

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(record.displayAddress)
                                .font(.headline)
                            Spacer()
                            if let distText = rideTracker.distanceText(to: record) {
                                Text(distText)
                                    .font(.caption.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.orange.opacity(0.14), in: Capsule())
                                    .foregroundStyle(.orange)
                            }
                        }
                        Text("停放时间：\(record.timestamp.formatted(date: .complete, time: .standard))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("记录方式：\(record.trigger.title) · 卫星精度 ±\(Int(max(1, record.horizontalAccuracy)))m")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("车位特征备注（如：B1电梯口、超市右侧第2排）")
                            .font(.subheadline.weight(.medium))
                        HStack {
                            TextField("输入好记的位置特征…", text: $noteDraft)
                                .textFieldStyle(.roundedBorder)
                            Button("保存") {
                                store.updateParkingNote(id: record.id, note: noteDraft.trimmingCharacters(in: .whitespacesAndNewlines))
                                dismiss()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }

                    Button {
                        let apps = MapNavigationHelper.availableMapApps()
                        if apps.count == 1 {
                            MapNavigationHelper.openWalkingNavigation(to: record, using: .apple)
                        } else {
                            showNavDialog = true
                        }
                    } label: {
                        Label("开始步行导航找车", systemImage: "figure.walk.motion")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)

                    if let ride = linkedRide {
                        NavigationLink {
                            RideDetailMapView(ride: ride)
                        } label: {
                            Label("查看当次骑行路线（\(ride.distanceKmText)）", systemImage: "map.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(16)
            }
            .navigationTitle("停车位置详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                noteDraft = record.note
            }
            .confirmationDialog(
                "选择步行找车地图",
                isPresented: $showNavDialog,
                titleVisibility: .visible
            ) {
                ForEach(MapNavigationHelper.availableMapApps()) { app in
                    Button(app.rawValue) {
                        MapNavigationHelper.openWalkingNavigation(to: record, using: app)
                    }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }
}
