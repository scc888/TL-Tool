import SwiftUI

enum TimeFilterPreset: String, CaseIterable, Identifiable {
    case all = "全部"
    case today = "今天"
    case last7Days = "近7天"
    case last30Days = "近30天"
    case custom = "指定日期"

    var id: String { rawValue }
}

struct DayGroup<Item: Identifiable>: Identifiable {
    let id: Date
    let title: String
    let items: [Item]
}

enum TimeFilterHelper {
    static func matches(
        date: Date,
        preset: TimeFilterPreset,
        customStart: Date,
        customEnd: Date,
        calendar: Calendar = .current
    ) -> Bool {
        let now = Date()
        switch preset {
        case .all:
            return true
        case .today:
            return calendar.isDateInToday(date)
        case .last7Days:
            guard let start = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)) else { return true }
            return date >= start
        case .last30Days:
            guard let start = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: now)) else { return true }
            return date >= start
        case .custom:
            let lower = calendar.startOfDay(for: min(customStart, customEnd))
            let upperBase = calendar.startOfDay(for: max(customStart, customEnd))
            let upper = calendar.date(byAdding: DateComponents(day: 1, second: -1), to: upperBase) ?? upperBase
            return date >= lower && date <= upper
        }
    }

    static func groupByDay<Item: Identifiable>(
        items: [Item],
        dateOf: (Item) -> Date,
        calendar: Calendar = .current
    ) -> [DayGroup<Item>] {
        var buckets: [Date: [Item]] = [:]
        for item in items {
            let dayStart = calendar.startOfDay(for: dateOf(item))
            buckets[dayStart, default: []].append(item)
        }
        let sortedDays = buckets.keys.sorted(by: >)
        return sortedDays.map { day in
            let dayItems = buckets[day] ?? []
            return DayGroup(id: day, title: formatDayHeader(day, calendar: calendar), items: dayItems)
        }
    }

    static func formatDayHeader(_ day: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        if calendar.isDateInToday(day) {
            formatter.dateFormat = "M月d日 EEEE"
            return "今天 · \(formatter.string(from: day))"
        } else if calendar.isDateInYesterday(day) {
            formatter.dateFormat = "M月d日 EEEE"
            return "昨天 · \(formatter.string(from: day))"
        } else if calendar.isDate(day, equalTo: Date(), toGranularity: .year) {
            formatter.dateFormat = "M月d日 EEEE"
            return formatter.string(from: day)
        } else {
            formatter.dateFormat = "yyyy年M月d日 EEEE"
            return formatter.string(from: day)
        }
    }
}

struct DateRangeFilterBar: View {
    @Binding var preset: TimeFilterPreset
    @Binding var customStart: Date
    @Binding var customEnd: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(TimeFilterPreset.allCases) { option in
                        let selected = (preset == option)
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                preset = option
                            }
                        } label: {
                            Text(option.rawValue)
                                .font(.caption.weight(selected ? .bold : .medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    selected ? Color.accentColor : Color(.tertiarySystemFill),
                                    in: Capsule()
                                )
                                .foregroundStyle(selected ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 2)
            }

            if preset == .custom {
                HStack(spacing: 8) {
                    DatePicker("从", selection: $customStart, displayedComponents: .date)
                        .labelsHidden()
                        .environment(\.locale, Locale(identifier: "zh_CN"))
                    Text("至")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    DatePicker("至", selection: $customEnd, displayedComponents: .date)
                        .labelsHidden()
                        .environment(\.locale, Locale(identifier: "zh_CN"))
                    Spacer()
                }
                .padding(.top, 2)
            }
        }
    }
}
