import SwiftUI

struct RideListView: View {
    @EnvironmentObject private var store: LocalStore

    @State private var preset: TimeFilterPreset = .all
    @State private var customStart: Date = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    @State private var customEnd: Date = Date()
    @State private var searchText: String = ""

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private var filteredRides: [RideRecord] {
        store.rideRecords.filter { ride in
            guard TimeFilterHelper.matches(
                date: ride.startTime,
                preset: preset,
                customStart: customStart,
                customEnd: customEnd
            ) else {
                return false
            }
            let kw = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !kw.isEmpty else { return true }
            return (ride.startAddress ?? "").localizedCaseInsensitiveContains(kw)
                || (ride.endAddress ?? "").localizedCaseInsensitiveContains(kw)
                || ride.vehicleName.localizedCaseInsensitiveContains(kw)
        }
    }

    private var dayGroups: [DayGroup<RideRecord>] {
        TimeFilterHelper.groupByDay(items: filteredRides, dateOf: \.startTime)
    }

    private var filteredDistanceKm: Double {
        filteredRides.reduce(0) { $0 + $1.distanceMeters } / 1000.0
    }

    private var filteredTotalMinutes: Int {
        Int(round(filteredRides.reduce(0) { $0 + $1.durationSeconds } / 60.0))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 12) {
                        DateRangeFilterBar(
                            preset: $preset,
                            customStart: $customStart,
                            customEnd: $customEnd
                        )

                        Divider()

                        HStack(spacing: 0) {
                            summaryItem(value: String(format: "%.1f", filteredDistanceKm), unit: "公里", title: "\(preset.rawValue)里程")
                            Divider().frame(height: 30)
                            summaryItem(value: "\(filteredRides.count)", unit: "趟", title: "骑行次数")
                            Divider().frame(height: 30)
                            summaryItem(value: "\(filteredTotalMinutes)", unit: "分钟", title: "累计骑行")
                        }
                    }
                    .padding(.vertical, 4)
                }

                if dayGroups.isEmpty {
                    Section {
                        ContentUnavailableView(
                            store.rideRecords.isEmpty ? "暂无骑行路线记录" : "该时间段内没有骑行记录",
                            systemImage: "point.topleft.down.curvedto.point.bottomright.up",
                            description: Text(store.rideRecords.isEmpty
                                ? "当你揣着手机刷 NFC 骑行超过 50 米并停好车后，完整的骑行路线地图会自动保存在这里。"
                                : "试试切换上方时间范围查看更早的骑行路线。")
                        )
                        .padding(.vertical, 20)
                    }
                } else {
                    ForEach(dayGroups) { group in
                        Section {
                            ForEach(group.items) { ride in
                                NavigationLink {
                                    RideDetailMapView(ride: ride)
                                } label: {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(Self.timeFormatter.string(from: ride.startTime))
                                                .font(.headline.monospacedDigit())
                                            Text(ride.durationText)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        .frame(width: 58, alignment: .leading)

                                        VStack(alignment: .leading, spacing: 5) {
                                            HStack(spacing: 6) {
                                                Circle().fill(.green).frame(width: 7, height: 7)
                                                Text(ride.startAddress ?? "出发起点")
                                                    .font(.caption)
                                                    .lineLimit(1)
                                            }
                                            HStack(spacing: 6) {
                                                Circle().fill(.orange).frame(width: 7, height: 7)
                                                Text(ride.endAddress ?? "停放终点")
                                                    .font(.caption.weight(.medium))
                                                    .lineLimit(1)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                        Text(ride.distanceKmText)
                                            .font(.subheadline.bold().monospacedDigit())
                                            .foregroundStyle(Color.accentColor)
                                    }
                                    .padding(.vertical, 3)
                                }
                            }
                            .onDelete { offsets in
                                let ids = offsets.map { group.items[$0].id }
                                for id in ids {
                                    store.deleteRideRecord(id: id)
                                }
                            }
                        } header: {
                            HStack {
                                Text(group.title)
                                Spacer()
                                let dayKm = group.items.reduce(0) { $0 + $1.distanceMeters } / 1000.0
                                Text(String(format: "共 %d 趟 · %.1f 公里", group.items.count, dayKm))
                                    .font(.caption2)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $searchText, prompt: "搜索起点或终点路名…")
            .navigationTitle("骑行路线")
        }
    }

    private func summaryItem(value: String, unit: String, title: String) -> some View {
        VStack(spacing: 3) {
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(value).font(.title3.bold().monospacedDigit())
                Text(unit).font(.caption2).foregroundStyle(.secondary)
            }
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
