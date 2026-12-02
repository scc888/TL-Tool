import Foundation
import CoreBluetooth

enum BleConstants {
    static let restoreIdentifier = "com.ywpc.tlkey.ios.central.restore"

    // 78帧 / 85帧 GATT UUID
    static let serviceFee5 = CBUUID(string: "0000FEE5-0000-1000-8000-00805F9B34FB")
    static let charFeb5Tx = CBUUID(string: "0000FEB5-0000-1000-8000-00805F9B34FB")
    static let charFeb6Rx = CBUUID(string: "0000FEB6-0000-1000-8000-00805F9B34FB")

    // QGJ (Kuyi SDK) V2 ECU
    static let serviceQgjV2 = CBUUID(string: "0000FEB0-0000-1000-8000-00805F9B34FB")
    static let charQgjV2Tx = CBUUID(string: "0000FEB1-0000-1000-8000-00805F9B34FB")
    static let charQgjV2Rx = CBUUID(string: "0000FEB2-0000-1000-8000-00805F9B34FB")

    // QGJ (Kuyi SDK) V1 ECU
    static let serviceQgjV1 = CBUUID(string: "0000FFE1-0000-1000-8000-00805F9B34FB")
    static let charQgjV1Tx = CBUUID(string: "0000FEE2-0000-1000-8000-00805F9B34FB")
    static let charQgjV1Rx = CBUUID(string: "0000FEE3-0000-1000-8000-00805F9B34FB")

    // 设备信息与 ECU 通道
    static let serviceDeviceInfo = CBUUID(string: "0000180A-0000-1000-8000-00805F9B34FB")
    static let charSystemId = CBUUID(string: "00002A23-0000-1000-8000-00805F9B34FB")
    static let serviceEcuFcc0 = CBUUID(string: "0000FCC0-0000-1000-8000-00805F9B34FB")
    static let charEcuFcc1 = CBUUID(string: "0000FCC1-0000-1000-8000-00805F9B34FB")
    static let charEcuFbb1 = CBUUID(string: "0000FBB1-0000-1000-8000-00805F9B34FB")

    /// 台铃全系已知蓝牙广播名前缀 -> modelType（长前缀优先，与 TL-key BindingNames 对齐）
    static let knownNamePrefixes: [(prefix: String, modelType: Int)] = [
        ("TAILG_BGPSBEOZB", 401),
        ("TAILG_BGPSJLBXW", 928),
        ("TAILG_BGPSYSACY", 2201),
        ("TAILG_BGPSXIAIL", 2103),
        ("TAILG_BEUOZB", 3),
        ("TAILG_AAIFDX", 1601),
        ("TAILG_JIFSAD", 1501),
        ("TAILG_HGSAIJ", 1701),
        ("TAILG_JLFBXW", 10),
        ("TAILG_JW", 10),
        ("Hi-TAILING", 8),
        ("Q_BASH", 8),
        ("QBIKE_2002", 8),
        ("QDemo_2002", 8),
        ("TL_2002", 8),
        ("QDemo_2012", 283),
        ("TL_2012", 283),
        ("TL_2022", 283)
    ]

    static func inferModelType(fromName name: String?) -> Int? {
        guard let name, !name.isEmpty else { return nil }
        for item in knownNamePrefixes where name.hasPrefix(item.prefix) {
            return item.modelType
        }
        let upper = name.uppercased()
        if upper.hasPrefix("TL_") || upper.contains("TAILG") || upper.contains("TAILING") {
            return 8
        }
        return nil
    }

    static func looksLikeTailg(name: String?, serviceUUIDs: [CBUUID]?) -> Bool {
        if inferModelType(fromName: name) != nil {
            return true
        }
        if let uuids = serviceUUIDs {
            let knownServices: Set<CBUUID> = [serviceFee5, serviceQgjV2, serviceQgjV1]
            if uuids.contains(where: { knownServices.contains($0) }) {
                return true
            }
        }
        return false
    }
}

struct ScannedBleDevice: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
    var manufacturerHex: String?
    var inferredModelType: Int?
    var isLikelyTailg: Bool
    var matchesCloudVehicle: Bool
    var lastSeen: Date
}
