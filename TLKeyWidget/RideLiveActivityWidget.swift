import ActivityKit
import WidgetKit
import SwiftUI

@main
struct TLKeyWidgetBundle: WidgetBundle {
    var body: some Widget {
        RideLiveActivityWidget()
    }
}

struct RideLiveActivityWidget: Widget {
    private let deepLinkURL = URL(string: "tlkey://live-ride")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RideLiveActivityAttributes.self) { context in
            RideLockScreenBannerView(
                vehicleName: context.attributes.vehicleName,
                state: context.state
            )
            .widgetURL(deepLinkURL)
            .activityBackgroundTint(Color.black.opacity(0.84))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            let accent: Color = state.isActiveRiding ? .green : .cyan
            let safeStart = min(state.rideStartTime, Date())

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(accent.opacity(0.22))
                                .frame(width: 24, height: 24)
                            Image(systemName: "scooter")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(accent)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(context.attributes.vehicleName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(state.isActiveRiding ? "骑行采集中" : "已连车·待起步")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(accent)
                        }
                    }
                }

                DynamicIslandExpandedRegion(.trailing) {
                    if state.isActiveRiding {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(.green)
                                .frame(width: 6, height: 6)
                            Text("00:00:00")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .hidden()
                                .overlay(alignment: .trailing) {
                                    Text(timerInterval: safeStart...Date.distantFuture, countsDown: false)
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .multilineTextAlignment(.trailing)
                                        .foregroundStyle(.green)
                                }
                        }
                    } else {
                        Text(state.activityLabel)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.cyan.opacity(0.18), in: Capsule())
                            .foregroundStyle(.cyan)
                    }
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        HStack(spacing: 0) {
                            islandMetricItem(
                                value: state.speedDecimalText,
                                unit: "km/h",
                                label: "实时时速",
                                highlight: state.isActiveRiding
                            )
                            Divider()
                                .frame(height: 26)
                                .overlay(Color.white.opacity(0.14))
                            islandMetricItem(
                                value: state.distanceNumberText,
                                unit: state.distanceUnitText,
                                label: "当前里程",
                                highlight: false
                            )
                            Divider()
                                .frame(height: 26)
                                .overlay(Color.white.opacity(0.14))
                            islandMetricItem(
                                value: state.averageSpeedText,
                                unit: "km/h",
                                label: "平均时速",
                                highlight: false
                            )
                        }
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))

                        HStack {
                            Text(state.isActiveRiding
                                ? "峰值 \(state.maxSpeedText) km/h · 姿态：\(state.activityLabel)"
                                : "骑出起步门槛后将自动转为正式路线记录")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.68))
                                .lineLimit(1)
                            Spacer()
                            Text("已采 \(state.pointCount) 点")
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }
                    .padding(.top, 2)
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Image(systemName: "scooter")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(accent)
                    if state.isActiveRiding {
                        HStack(alignment: .lastTextBaseline, spacing: 1) {
                            Text(state.speedRoundedText)
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .contentTransition(.numericText())
                            Text("km/h")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.72))
                        }
                    } else {
                        Text("待起步")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.cyan)
                    }
                }
            } compactTrailing: {
                Text(state.compactDistanceText)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(state.isActiveRiding ? .green : .white.opacity(0.75))
                    .contentTransition(.numericText())
            } minimal: {
                if state.isActiveRiding && state.speedKmh >= 1.0 {
                    Text(state.speedRoundedText)
                        .font(.caption2.weight(.heavy).monospacedDigit())
                        .foregroundStyle(.green)
                        .contentTransition(.numericText())
                } else {
                    Image(systemName: "scooter")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(accent)
                }
            }
            .widgetURL(deepLinkURL)
            .keylineTint(accent)
        }
    }

    private func islandMetricItem(value: String, unit: String, label: String, highlight: Bool) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(value)
                    .font(.callout.weight(.bold).monospacedDigit())
                    .foregroundStyle(highlight ? .green : .white)
                    .contentTransition(.numericText())
                Text(unit)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.68))
            }
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity)
    }
}

private struct RideLockScreenBannerView: View {
    let vehicleName: String
    let state: RideLiveActivityAttributes.ContentState

    var body: some View {
        let accent: Color = state.isActiveRiding ? .green : .cyan
        let safeStart = min(state.rideStartTime, Date())

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                ZStack {
                    Circle()
                        .fill(accent.opacity(0.22))
                        .frame(width: 28, height: 28)
                    Image(systemName: "scooter")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(accent)
                }

                Text(vehicleName)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text(state.isActiveRiding ? "骑行采集中" : "起步监测中")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(accent.opacity(0.2), in: Capsule())
                    .foregroundStyle(accent)

                Spacer()

                if state.isActiveRiding {
                    Text("00:00:00")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .hidden()
                        .overlay(alignment: .trailing) {
                            Text(timerInterval: safeStart...Date.distantFuture, countsDown: false)
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .multilineTextAlignment(.trailing)
                                .foregroundStyle(.green)
                        }
                } else {
                    Text("连车待发")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }

            HStack(spacing: 0) {
                lockMetricCell(value: state.speedDecimalText, unit: "km/h", title: "实时时速", emphasize: state.isActiveRiding)
                lockMetricCell(value: state.distanceNumberText, unit: state.distanceUnitText, title: "当前里程", emphasize: false)
                lockMetricCell(value: state.averageSpeedText, unit: "km/h", title: "平均时速", emphasize: false)
                lockMetricCell(value: state.maxSpeedText, unit: "km/h", title: "最高时速", emphasize: false)
            }
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))

            HStack {
                Text(state.isActiveRiding
                    ? "姿态：\(state.activityLabel) · 关车锁车后自动保存轨迹与车位"
                    : "已连接车蓝牙 · 正常骑出后自动切换为路线记录")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
                Spacer()
                Text("\(state.pointCount) 点")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func lockMetricCell(value: String, unit: String, title: String, emphasize: Bool) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(value)
                    .font(.headline.weight(.bold).monospacedDigit())
                    .foregroundStyle(emphasize ? .green : .white)
                    .contentTransition(.numericText())
                Text(unit)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.68))
            }
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity)
    }
}
