import SwiftUI

@main
struct NetCheckApp: App {
    @StateObject private var net = NetworkStatus()
    @StateObject private var router = RouterController()
    @StateObject private var speed = SpeedTester()
    @StateObject private var playstation = PlayStationModel()
    @StateObject private var mtu = MTUTester()
    @StateObject private var dns = DNSBenchmark()
    @StateObject private var store = StoreManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(net)
                .environmentObject(router)
                .environmentObject(speed)
                .environmentObject(playstation)
                .environmentObject(mtu)
                .environmentObject(dns)
                .environmentObject(store)
                .onAppear {
                    // التسجيل بالخلفية يبدأ مع فتح التطبيق، ما ينتظر شاشة الإشارة
                    if UserDefaults.standard.bool(forKey: "bgSignal") { RouterTools.shared.attach(router) }
                }
        }
    }
}
