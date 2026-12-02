import SwiftUI

struct BlePairSheetView: View {
    @EnvironmentObject private var store: LocalStore
    @EnvironmentObject private var bleManager: TailgBleManager
    @Environment(\.dismiss) private var dismiss

    @State private var showAllBleDevices = false

    private var filteredDevices: [ScannedBleDevice] {
        if showAllBleDevices {
            return bleManager.scannedDevices
        }
        let likely = bleManager.scannedDevices.filter { $0.isLikelyTailg || $0.matchesCloudVehicle }
        return likely.isEmpty ? bleManager.scannedDevices : likely
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("请站在您的台铃妙恋旁边（建议刷一次 NFC 让车处于通电唤醒状态），点击列表中信号最强的车辆完成绑定。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("显示周围全部蓝牙设备（含非台铃前缀）", isOn: $showAllBleDevices)
                        .font(.caption)
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground))

                if filteredDevices.isEmpty {
                    ContentUnavailableView {
                        Label(bleManager.isScanning ? "正在搜索附近车辆蓝牙…" : "未搜索到蓝牙设备", systemImage: "wave.3.right")
                    } description: {
                        Text(bleManager.bluetoothStateText)
                    } actions: {
                        if !bleManager.isScanning {
                            Button("重新扫描") {
                                bleManager.startScanning()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                } else {
                    List(filteredDevices) { item in
                        Button {
                            bleManager.bindScannedDevice(item, toVehicleId: store.activeVehicle?.id)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.isLikelyTailg ? "scooter" : "dot.radiowaves.left.and.right")
                                    .font(.title3)
                                    .foregroundStyle(item.matchesCloudVehicle ? .green : (item.isLikelyTailg ? .accentColor : .secondary))
                                    .frame(width: 32)

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(item.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        if item.matchesCloudVehicle {
                                            Text("匹配账号车辆")
                                                .font(.caption2.bold())
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.green.opacity(0.18), in: Capsule())
                                                .foregroundStyle(.green)
                                        } else if item.isLikelyTailg {
                                            Text("疑似台铃")
                                                .font(.caption2)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.accentColor.opacity(0.15), in: Capsule())
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    if let mfg = item.manufacturerHex {
                                        Text("广播特征：\(mfg)")
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }

                                Spacer()

                                Text("\(item.rssi) dBm")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(item.rssi > -65 ? .green : .secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("扫描绑定妙恋蓝牙")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") {
                        bleManager.stopScanning()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if bleManager.isScanning {
                        ProgressView()
                    } else {
                        Button("重扫") { bleManager.startScanning() }
                    }
                }
            }
            .onAppear {
                bleManager.startScanning()
            }
            .onDisappear {
                bleManager.stopScanning()
            }
        }
    }
}
