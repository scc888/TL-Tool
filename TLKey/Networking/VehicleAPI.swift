import Foundation
import UIKit

final class VehicleAPI {
    private let http: TailgHTTPClient

    init(http: TailgHTTPClient) {
        self.http = http
    }

    func carStatus(token: String) async throws -> Vehicle {
        let model = await MainActor.run { UIDevice.current.model }
        let response = try await http.post(
            path: "app/centralControl/carStatus",
            body: ["phoneMode": model.isEmpty ? "iPhone" : model],
            token: token
        )
        let data = try response.dataDictionary()
        guard let vehicle = Vehicle.fromServerJSON(data, isDetail: true) else {
            throw TailgAPIError("解析当前车辆详情失败")
        }
        return vehicle
    }

    func changeUsingCar(token: String, carId: String) async throws {
        _ = try await http.post(
            path: "app/centralControl/changeUsingCar",
            body: ["carId": carId],
            token: token
        )
    }

    func userCarList(token: String) async throws -> [Vehicle] {
        let response = try await http.post(
            path: "app/userCarList",
            body: ["containShare": false],
            token: token
        )
        guard let rawData = response.json["data"] else { return [] }

        let array: [[String: Any]]
        if let direct = rawData as? [[String: Any]] {
            array = direct
        } else if let obj = rawData as? [String: Any] {
            array = (obj["list"] as? [[String: Any]])
                ?? (obj["records"] as? [[String: Any]])
                ?? (obj["data"] as? [[String: Any]])
                ?? []
        } else {
            array = []
        }

        return array.compactMap { Vehicle.fromServerJSON($0, isDetail: false) }
    }
}
