import SwiftUI

@main
struct NetCheckApp: App {
    @StateObject private var net = NetworkStatus()
    @StateObject private var router = RouterController()

    var body: some Scene {
        WindowGroup {
            TabView(selection: $router.selectedTab) {
                SpeedView()
                    .tabItem { Label("السرعة", systemImage: "speedometer") }.tag(0)
                PlayStationView()
                    .tabItem { Label("بلايستيشن", systemImage: "gamecontroller.fill") }.tag(1)
                DNSView()
                    .tabItem { Label("DNS", systemImage: "globe") }.tag(2)
                RouterView()
                    .tabItem { Label("الراوتر", systemImage: "wifi.router") }.tag(3)
            }
            .environmentObject(net)
            .environmentObject(router)
            .environment(\.layoutDirection, .rightToLeft)
        }
    }
}
