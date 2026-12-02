import SwiftUI
import MapKit

struct RideDetailMapView: View {
    let ride: RideRecord

    private var polylineCoordinates: [CLLocationCoordinate2D] {
        ride.points.map(\.gcjCoordinate)
    }

    private var cameraPosition: MapCameraPosition {
        guard !polylineCoordinates.isEmpty else {
            return .automatic
        }
        var minLat = polylineCoordinates[0].latitude
        var maxLat = polylineCoordinates[0].latitude
        var minLon = polylineCoordinates[0].longitude
        var maxLon = polylineCoordinates[0].longitude

        for c in polylineCoordinates {
            minLat = min(minLat, c.latitude)
            maxLat = max(maxLat, c.latitude)
            minLon = min(minLon, c.longitude)
            maxLon = max(maxLon, c.longitude)
        }

        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2.0,
            longitude: (minLon + maxLon) / 2.0
        )
        let span = MKCoordinateSpan(
            latitudeDelta: max(0.0035, (maxLat - minLat) * 1.45),
            longitudeDelta: max(0.0035, (maxLon - minLon) * 1.45)
        )
        return .region(MKCoordinateRegion(center: center, span: span))
    }

    var body: some View {
        VStack(spacing: 0) {
            Map(initialPosition: cameraPosition) {
                if polylineCoordinates.count >= 2 {
                    MapPolyline(coordinates: polylineCoordinates)
                        .stroke(.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }

                if let first = ride.points.first {
                    Annotation("起点", coordinate: first.gcjCoordinate) {
                        Text("起")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Color.green, in: Circle())
                            .shadow(radius: 3)
                    }
                }

                if let last = ride.points.last {
                    Annotation("停放终点", coordinate: last.gcjCoordinate) {
                        Text("停")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Color.orange, in: Circle())
                            .shadow(radius: 3)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 0) {
                    metricCell(value: ride.distanceKmText, title: "骑行里程")
                    metricCell(value: ride.durationText, title: "骑行用时")
                    metricCell(value: String(format: "%.1f km/h", ride.averageSpeedKmh), title: "平均速度")
                    metricCell(value: String(format: "%.1f km/h", ride.maxSpeedKmh), title: "最高速度")
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        Text("起")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .frame(width: 18, height: 18)
                            .background(.green, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ride.startAddress ?? "起点坐标 \(String(format: "%.5f, %.5f", ride.points.first?.gcjLatitude ?? 0, ride.points.first?.gcjLongitude ?? 0))")
                                .font(.subheadline.weight(.medium))
                            Text(ride.startTime.formatted(date: .abbreviated, time: .standard))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(alignment: .top, spacing: 8) {
                        Text("停")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .frame(width: 18, height: 18)
                            .background(.orange, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ride.endAddress ?? "终点坐标 \(String(format: "%.5f, %.5f", ride.points.last?.gcjLatitude ?? 0, ride.points.last?.gcjLongitude ?? 0))")
                                .font(.subheadline.weight(.medium))
                            Text("\(ride.endTime.formatted(date: .abbreviated, time: .standard)) · \(ride.endTrigger.title)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(16)
            .background(Color(.systemBackground))
        }
        .navigationTitle("骑行轨迹详情")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func metricCell(value: String, title: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.subheadline.bold().monospacedDigit())
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
