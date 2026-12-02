import SwiftUI
import MapKit
import PhotosUI
import UIKit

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
    @State private var showFrequentSpotsSheet = false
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
            let spotName = store.matchedFrequentSpot(for: item)?.name ?? ""
            let tagsJoined = item.quickTags.joined(separator: " ")
            return spotName.localizedCaseInsensitiveContains(kw)
                || item.displayAddress.localizedCaseInsensitiveContains(kw)
                || tagsJoined.localizedCaseInsensitiveContains(kw)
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
            .searchable(text: $searchText, prompt: "搜索熟地（如家/公司）、路名或标签…")
            .navigationTitle("停车本")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if !store.parkingRecords.isEmpty || !store.frequentSpots.isEmpty {
                        Menu {
                            Button {
                                showFrequentSpotsSheet = true
                            } label: {
                                Label("管理常停熟地（\(store.frequentSpots.count)）", systemImage: "mappin.and.ellipse")
                            }

                            if !store.parkingRecords.isEmpty {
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
            .sheet(isPresented: $showFrequentSpotsSheet) {
                FrequentSpotsManageSheet()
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
                Text("清空后历史停车点与车位照片将被移除，已保存的「常停熟地」与历史骑行路线仍会保留。")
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
        let matchedSpot = store.matchedFrequentSpot(for: record)

        return HStack(alignment: .center, spacing: 12) {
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

            // 中间：点击打开详情（熟地记忆 / 实景照 / 路线回看）
            Button {
                selectedRecord = record
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    if let spot = matchedSpot {
                        HStack(spacing: 6) {
                            Label(spot.name, systemImage: spot.icon)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)
                            if record.hasPhoto {
                                Image(systemName: "camera.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                        Text(record.displayAddress)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        HStack(spacing: 6) {
                            Text(record.displayAddress)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            if record.hasPhoto {
                                Image(systemName: "camera.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }

                    if !record.quickTags.isEmpty || !record.note.isEmpty {
                        HStack(spacing: 5) {
                            ForEach(record.quickTags.prefix(2), id: \.self) { tag in
                                Text(tag)
                                    .font(.system(size: 10, weight: .semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(tag == ParkingQuickTag.charging.rawValue ? Color.green.opacity(0.15) : Color(.tertiarySystemFill), in: Capsule())
                                    .foregroundStyle(tag == ParkingQuickTag.charging.rawValue ? .green : .secondary)
                            }
                            if !record.note.isEmpty {
                                Text(record.note)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.orange)
                                    .lineLimit(1)
                            }
                        }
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
                .contentShape(Rectangle())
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

// MARK: - 常停熟地管理列表

struct FrequentSpotsManageSheet: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if store.frequentSpots.isEmpty {
                    ContentUnavailableView(
                        "尚未标记常停熟地",
                        systemImage: "house.and.flag",
                        description: Text("点开任意一条停车记录，轻点一次「🏠 家」或「🏢 公司」，以后停在附近 65 米内都会自动认出。")
                    )
                    .padding(.vertical, 24)
                } else {
                    Section {
                        ForEach(store.frequentSpots) { spot in
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(Color.accentColor.opacity(0.14))
                                        .frame(width: 36, height: 36)
                                    Image(systemName: spot.icon)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(spot.name)
                                        .font(.subheadline.weight(.bold))
                                    Text("自动识别范围 \(Int(spot.radiusMeters)) 米内")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .onDelete { offsets in
                            let ids = offsets.map { store.frequentSpots[$0].id }
                            for id in ids {
                                store.deleteFrequentSpot(id: id)
                            }
                        }
                    } footer: {
                        Text("左滑可移除不再使用的熟地记忆点。")
                    }
                }
            }
            .navigationTitle("常停熟地管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 停车位置详情页（熟地一键记忆 + 实景拍照 + 免打字标签）

struct ParkingRecordDetailSheet: View {
    @EnvironmentObject private var store: LocalStore
    @EnvironmentObject private var rideTracker: RideSessionTracker
    @Environment(\.dismiss) private var dismiss

    let record: ParkingRecord

    @State private var showNavDialog = false
    @State private var showCameraSheet = false
    @State private var showFullPhoto = false
    @State private var selectedPhotoItem: PhotosPickerItem?

    @State private var showCustomSpotAlert = false
    @State private var customSpotName: String = ""

    @State private var showPillarInput = false
    @State private var pillarDraft: String = ""
    @FocusState private var isPillarFocused: Bool

    /// 始终读取 Store 中的实时记录，保证点选标签、拍照或设熟地后页面原地即时刷新而不关闭弹窗
    private var liveRecord: ParkingRecord {
        store.parkingRecords.first { $0.id == record.id } ?? record
    }

    private var matchedSpot: FrequentSpot? {
        store.matchedFrequentSpot(for: liveRecord)
    }

    private var linkedRide: RideRecord? {
        guard let rideId = liveRecord.rideId else { return nil }
        return store.rideRecords.first { $0.id == rideId }
    }

    private var loadedPhotoImage: UIImage? {
        guard let url = store.parkingPhotoURL(for: liveRecord) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    mapHeaderSection
                    locationSummarySection
                    navigationActionSection
                    frequentSpotCard
                    scenePhotoAndQuickTagsCard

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
            .background(Color(.systemGroupedBackground))
            .navigationTitle("停车位置详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        commitPillarDraft()
                        dismiss()
                    }
                }
            }
            .onAppear {
                pillarDraft = liveRecord.note
                showPillarInput = !liveRecord.note.isEmpty
            }
            .onDisappear {
                commitPillarDraft()
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let rawData = try? await newItem.loadTransferable(type: Data.self),
                       let uiImg = UIImage(data: rawData),
                       let compressed = ParkingImageCompressor.compressToJPEG(uiImg) {
                        store.saveParkingPhoto(recordId: liveRecord.id, jpegData: compressed)
                    }
                    selectedPhotoItem = nil
                }
            }
            .sheet(isPresented: $showCameraSheet) {
                CameraCaptureSheet { jpegData in
                    store.saveParkingPhoto(recordId: liveRecord.id, jpegData: jpegData)
                }
                .ignoresSafeArea()
            }
            .fullScreenCover(isPresented: $showFullPhoto) {
                if let img = loadedPhotoImage {
                    FullScreenPhotoPreviewSheet(
                        image: img,
                        title: matchedSpot?.name ?? "车位周边实景"
                    )
                }
            }
            .alert("设置常停熟地名称", isPresented: $showCustomSpotAlert) {
                TextField("如：北门车棚、健身房楼下", text: $customSpotName)
                Button("保存熟地") {
                    let trimmed = customSpotName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    store.upsertFrequentSpot(
                        name: trimmed,
                        icon: "mappin.circle.fill",
                        wgsLatitude: liveRecord.wgsLatitude,
                        wgsLongitude: liveRecord.wgsLongitude
                    )
                    customSpotName = ""
                }
                Button("取消", role: .cancel) {
                    customSpotName = ""
                }
            } message: {
                Text("保存后，今后停在附近 65 米内都会自动认出并显示该名称。")
            }
            .confirmationDialog(
                "选择步行找车地图",
                isPresented: $showNavDialog,
                titleVisibility: .visible
            ) {
                ForEach(MapNavigationHelper.availableMapApps()) { app in
                    Button(app.rawValue) {
                        MapNavigationHelper.openWalkingNavigation(to: liveRecord, using: app)
                    }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    // MARK: - 子模块视图

    private var mapHeaderSection: some View {
        Map(initialPosition: .region(MKCoordinateRegion(
            center: liveRecord.gcjCoordinate,
            latitudinalMeters: 220,
            longitudinalMeters: 220
        ))) {
            Annotation(liveRecord.vehicleName, coordinate: liveRecord.gcjCoordinate) {
                VStack(spacing: 2) {
                    ZStack {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 38, height: 38)
                            .shadow(radius: 4)
                        Image(systemName: matchedSpot?.icon ?? "scooter")
                            .foregroundStyle(.white)
                            .font(.headline)
                    }
                    Text(matchedSpot?.name ?? "停放处")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.ultraThinMaterial, in: Capsule())
                }
            }
        }
        .id("\(liveRecord.id)-\(liveRecord.gcjLatitude)-\(liveRecord.gcjLongitude)")
        .frame(height: 220)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var locationSummarySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                if let spot = matchedSpot {
                    Label(spot.name, systemImage: spot.icon)
                        .font(.title3.weight(.bold))
                } else {
                    Text(liveRecord.displayAddress)
                        .font(.headline)
                }
                Spacer()
                if let distText = rideTracker.distanceText(to: liveRecord) {
                    Text(distText)
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                        .foregroundStyle(.orange)
                }
            }

            if matchedSpot != nil {
                Text(liveRecord.displayAddress)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Text("停放时间：\(liveRecord.timestamp.formatted(date: .complete, time: .standard))")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("记录方式：\(liveRecord.trigger.title) · 卫星精度 ±\(Int(max(1, liveRecord.horizontalAccuracy)))m")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var navigationActionSection: some View {
        Button {
            let apps = MapNavigationHelper.availableMapApps()
            if apps.count == 1 {
                MapNavigationHelper.openWalkingNavigation(to: liveRecord, using: .apple)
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
    }

    // MARK: - 1. 常停熟地一键记忆卡片

    private var frequentSpotCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let spot = matchedSpot {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(Color.accentColor.opacity(0.15))
                            .frame(width: 34, height: 34)
                        Image(systemName: spot.icon)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已记忆为常停熟地：\(spot.name)")
                            .font(.subheadline.weight(.bold))
                        Text("今后停在附近 \(Int(spot.radiusMeters)) 米内都会自动认出")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu {
                        Button {
                            customSpotName = spot.name
                            showCustomSpotAlert = true
                        } label: {
                            Label("修改熟地名称", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            store.deleteFrequentSpot(id: spot.id)
                        } label: {
                            Label("取消该熟地记忆", systemImage: "trash")
                        }
                    } label: {
                        Text("管理")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color(.tertiarySystemFill), in: Capsule())
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Label("常停这里？点一下设为熟地", systemImage: "sparkles")
                        .font(.subheadline.weight(.bold))
                    Text("标记一次即可，今后停在附近 65 米内首页和通知都会自动显示熟地名")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(FrequentSpot.presets) { preset in
                            Button {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                store.upsertFrequentSpot(
                                    name: preset.name,
                                    icon: preset.icon,
                                    wgsLatitude: liveRecord.wgsLatitude,
                                    wgsLongitude: liveRecord.wgsLongitude
                                )
                            } label: {
                                Label(preset.name, systemImage: preset.icon)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 7)
                                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                                    .foregroundStyle(Color.accentColor)
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            customSpotName = ""
                            showCustomSpotAlert = true
                        } label: {
                            Label("自定义…", systemImage: "plus")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                                .foregroundStyle(.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - 2. 陌生车位实景照 & 免打字快捷标签卡片

    private var scenePhotoAndQuickTagsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("车位环境辅助记忆", systemImage: "camera.viewfinder")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Text("点选即自动保存")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            // 实景照片区
            if let uiImage = loadedPhotoImage {
                ZStack(alignment: .topTrailing) {
                    Button {
                        showFullPhoto = true
                    } label: {
                        ZStack(alignment: .bottomLeading) {
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFill()
                                .frame(maxWidth: .infinity)
                                .frame(height: 185)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 12))

                            Label("点击全屏放大看细节", systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(.black.opacity(0.62), in: Capsule())
                                .padding(10)
                        }
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 8) {
                        Button {
                            showCameraSheet = true
                        } label: {
                            Image(systemName: "camera.rotate.fill")
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .padding(8)
                                .background(.black.opacity(0.62), in: Circle())
                        }
                        Button(role: .destructive) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            store.removeParkingPhoto(recordId: liveRecord.id)
                        } label: {
                            Image(systemName: "trash.fill")
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .padding(8)
                                .background(.red.opacity(0.82), in: Circle())
                        }
                    }
                    .padding(10)
                }
            } else {
                HStack(spacing: 10) {
                    Button {
                        showCameraSheet = true
                    } label: {
                        Label("拍张车位环境照", systemImage: "camera.fill")
                            .font(.caption.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 11))
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)

                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Label("从相册选", systemImage: "photo.on.rectangle")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 11))
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            // 免打字一键状态标签
            LazyVGrid(columns: [
                GridItem(.adaptive(minimum: 94), spacing: 8)
            ], spacing: 8) {
                ForEach(ParkingQuickTag.allCases) { tag in
                    let isSelected = liveRecord.quickTags.contains(tag.rawValue)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        store.toggleParkingQuickTag(id: liveRecord.id, tag: tag)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: tag.systemImage)
                                .font(.system(size: 11, weight: .semibold))
                            Text(tag.rawValue)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            isSelected ? Color.accentColor.opacity(0.18) : Color(.tertiarySystemFill),
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            // 低调可选的地库柱号/门牌短语（默认折叠不打扰，输入自动保存不关页面）
            if showPillarInput {
                HStack(spacing: 8) {
                    Image(systemName: "number.square")
                        .foregroundStyle(.secondary)
                    TextField("地库柱号或门牌（如 B2-C08，自动保存）", text: $pillarDraft)
                        .font(.caption)
                        .focused($isPillarFocused)
                        .submitLabel(.done)
                        .onSubmit {
                            commitPillarDraft()
                        }
                        .onChange(of: pillarDraft) { _, newValue in
                            store.updateParkingNote(
                                id: liveRecord.id,
                                note: newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                            )
                        }

                    if !pillarDraft.isEmpty {
                        Button {
                            pillarDraft = ""
                            store.updateParkingNote(id: liveRecord.id, note: "")
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
            } else {
                Button {
                    showPillarInput = true
                    isPillarFocused = true
                } label: {
                    Label("补充地库柱号或简短门牌（可选）", systemImage: "plus.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func commitPillarDraft() {
        let cleaned = pillarDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned != liveRecord.note {
            store.updateParkingNote(id: liveRecord.id, note: cleaned)
        }
    }
}
