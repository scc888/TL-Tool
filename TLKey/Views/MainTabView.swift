import SwiftUI

struct MainTabView: View {
    @EnvironmentObject private var store: LocalStore
    @State private var selectedTab: Int = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeDashboardView()
                .tabItem {
                    Label("妙恋钥匙", systemImage: "scooter")
                }
                .tag(0)

            ParkingHistoryView()
                .tabItem {
                    Label("停车本", systemImage: "parkingsign.circle.fill")
                }
                .tag(1)

            RideListView()
                .tabItem {
                    Label("骑行路线", systemImage: "point.topleft.down.curvedto.point.bottomright.up.fill")
                }
                .tag(2)

            SettingsDiagnosticsView()
                .tabItem {
                    Label("设置与实测", systemImage: "gearshape.2.fill")
                }
                .tag(3)
        }
        .onOpenURL { url in
            if url.scheme == "tlkey" {
                selectedTab = 0
            }
        }
    }
}
