import SwiftUI
import UIKit

// MARK: - التبويبات

enum AppTab: Int, CaseIterable {
    case speed, router, playstation, dns, map

    var title: String {
        switch self {
        case .speed: return "السرعة"
        case .playstation: return "بلايستيشن"
        case .dns: return "DNS"
        case .router: return "الراوتر"
        case .map: return "الخريطة"
        }
    }

    var icon: String {
        switch self {
        case .speed: return "speedometer"
        case .playstation: return "gamecontroller.fill"
        case .dns: return "globe"
        case .router: return "network"
        case .map: return "map.fill"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var router: RouterController
    @EnvironmentObject var store: StoreManager

    private var tab: AppTab { AppTab(rawValue: router.selectedTab) ?? .speed }

    var body: some View {
        ZStack {
            GlassBackground()
            VStack(spacing: 0) {
                #if STORE
                TrialBanner()
                    .padding(.horizontal, 20)
                    .fixedSize(horizontal: false, vertical: true)
                #endif
                Group {
                    switch tab {
                    case .speed: SpeedView()
                    case .playstation: LockedGate { PlayStationView() }
                    case .dns: LockedGate { DNSView() }
                    case .router: RouterView()
                    case .map: LockedGate { PingMapScreen() }
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .transition(.opacity)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !(tab == .router && router.fullScreen) {
                GlassTabBar(selection: $router.selectedTab)
            }
        }
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        .font(.pulse(size: 16))
        .environment(\.layoutDirection, .rightToLeft)
    }
}

struct GlassTabBar: View {
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases, id: \.rawValue) { t in
                let selected = selection == t.rawValue
                Button {
                    hideKeyboard()
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selection = t.rawValue }
                } label: {
                    VStack(spacing: 6) {
                        Text(t.title)
                            .font(.pulse(size: 13, weight: selected ? .medium : .regular))
                            .foregroundColor(selected ? Theme.text : Theme.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Circle()
                            .fill(Theme.accent)
                            .frame(width: 5, height: 5)
                            .opacity(selected ? 1 : 0)
                            .scaleEffect(selected ? 1 : 0.2)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.top, 8)
        .padding(.horizontal, 12)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(Theme.base.opacity(0.98).ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 0.5) }
    }
}

struct ConnectionPill: View {
    @EnvironmentObject var net: NetworkStatus

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(net.isConnected ? Theme.green : Color.red).frame(width: 8, height: 8)
            Text(net.isWiFi ? "واي فاي" : (net.isConnected ? "بيانات" : "غير متصل"))
                .font(.pulse(size: 12, weight: .medium))
        }
        .foregroundColor(Theme.text)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassCapsule()
    }
}

private func fmt(_ v: Double?, _ f: String = "%.1f") -> String? { v.map { String(format: f, $0) } }

/// على الآيباد: عمودين أو ثلاثة حسب العرض (يتغير تلقائي مع الدوران)
private func twoColumns(_ regular: Bool, minimum: CGFloat = 360) -> [GridItem] {
    regular
        ? [GridItem(.adaptive(minimum: minimum), spacing: 16, alignment: .top)]
        : [GridItem(.flexible(), alignment: .top)]
}

// MARK: - السرعة

struct GaugeView: View {
    let value: Double
    let caption: String
    var maxValue: Double = 1000

    /// تدريج مثل Speedtest: كل جزء بنفس الزاوية
    private var marks: [Double] {
        switch maxValue {
        case ..<600: return [0, 5, 10, 25, 50, 100, 250, 375, 500]
        case ..<1100: return [0, 5, 10, 50, 100, 250, 500, 750, 1000]
        default: return [0, 10, 50, 100, 250, 500, 750, 1000, 1500]
        }
    }

    private var fraction: Double {
        let v = max(0, value), m = marks
        if v >= m.last! { return 1 }
        for i in 1..<m.count where v <= m[i] {
            let seg = 1.0 / Double(m.count - 1)
            return seg * (Double(i - 1) + (v - m[i - 1]) / (m[i] - m[i - 1]))
        }
        return 1
    }

    private func point(_ f: Double, _ r: CGFloat) -> CGPoint {
        let a = (135 + 270 * f) * .pi / 180
        return CGPoint(x: 120 + r * CGFloat(cos(a)), y: 120 + r * CGFloat(sin(a)))
    }

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: max(0.001, 0.75 * fraction))
                .stroke(AngularGradient(colors: [Theme.cyan, Theme.purple], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(270)),
                        style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(135))
            ZStack {
                ForEach(Array(marks.enumerated()), id: \.offset) { i, m in
                    Text("\(Int(m))")
                        .font(.pulse(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(fraction * Double(marks.count - 1) >= Double(i) - 0.01 ? Theme.text : Theme.secondaryText)
                        .position(point(Double(i) / Double(marks.count - 1), 84))
                }
            }
            .frame(width: 240, height: 240)
            // الإبرة
            Canvas { ctx, _ in
                let tip = point(fraction, 96)
                let a = (135 + 270 * fraction) * .pi / 180
                let side = CGFloat(a + .pi / 2)
                let base1 = CGPoint(x: 120 + 6 * cos(side), y: 120 + 6 * sin(side))
                let base2 = CGPoint(x: 120 - 6 * cos(side), y: 120 - 6 * sin(side))
                var p = Path()
                p.move(to: base1); p.addLine(to: tip); p.addLine(to: base2); p.closeSubpath()
                ctx.fill(p, with: .linearGradient(Gradient(colors: [Theme.text.opacity(0.1), Theme.text]),
                                                  startPoint: CGPoint(x: 120, y: 120), endPoint: tip))
                ctx.fill(Path(ellipseIn: CGRect(x: 111, y: 111, width: 18, height: 18)), with: .color(Theme.text))
                ctx.fill(Path(ellipseIn: CGRect(x: 115, y: 115, width: 10, height: 10)), with: .color(Theme.base))
            }
            .frame(width: 240, height: 240)
            VStack(spacing: 2) {
                Text(String(format: value >= 100 ? "%.1f" : "%.2f", value))
                    .font(.pulse(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(Theme.text)
                Text(caption).font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
            }
            .offset(y: 92)
        }
        .frame(width: 240, height: 266)
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct RegionPicker: View {
    @Binding var selection: SpeedRegion

    var body: some View {
        HStack(spacing: 8) {
            ForEach(SpeedRegion.allCases) { r in
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { selection = r }
                } label: {
                    Text(r.title)
                        .font(.pulse(size: 14, weight: selection == r ? .semibold : .regular))
                        .foregroundColor(Theme.text)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .glass(cornerRadius: 14, highlighted: selection == r)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct SpeedView: View {
    @EnvironmentObject var tester: SpeedTester
    @EnvironmentObject var router: RouterController
    @EnvironmentObject var store: StoreManager
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var showResults = false
    @State private var showServers = false
    @AppStorage("gaugeMax") private var gaugeMax = 1000.0
    @State private var smoother = GaugeSmoother()
    @State private var upSmoother = GaugeSmoother()

    var body: some View {
        ScreenScroll {
            ScreenHeader(title: "فحص الشبكة", subtitle: "نسخة build-" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?")) {
                HStack(spacing: 8) {
                    ConnectionPill()
                    Button { showResults = true } label: {
                        Label("النتائج", systemImage: "clock.arrow.circlepath")
                            .font(.pulse(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                }
            }
            gaugeCard
            startButton

            #if STORE
            HStack(spacing: 8) {
                Image(systemName: "server.rack").foregroundColor(Theme.cyan)
                Text(store.premium && !PremiumServers.servers.isEmpty ? "سيرفرات بِنقة (الأفضل)" : "سيرفر Cloudflare (الأقرب)")
                    .font(.pulse(size: 14, weight: .semibold)).foregroundColor(Theme.text)
                Spacer()
            }
            .padding(12)
            .glass(cornerRadius: 16)
            #else
            operatorPicker
                .disabled(tester.isRunning)
            RegionPicker(selection: $tester.region)
                .disabled(tester.isRunning)
            serverRow
            #endif

            if let n = tester.notice {
                Text(n).font(.pulse(size: 13)).foregroundColor(Theme.orange)
            }
            if case .failed(let msg) = tester.phase {
                Text(msg).font(.pulse(size: 13)).foregroundColor(.red)
            }
            Text("للألعاب: بنق أقل من 40ms وتذبذب أقل من 10ms ممتاز.")
                .font(.pulse(size: 13))
                .foregroundColor(Theme.secondaryText)

            LockedGate {
                LazyVGrid(columns: twoColumns(hSize == .regular), alignment: .leading, spacing: 16) {
                    BufferbloatCard()
                    PingMonitorCard()
                }
            }
        }
        .onAppear {
            tester.router = router
            tester.premium = store.premium
            if tester.operatorChoice != .auto { tester.operatorChoice = .auto }
        }
        .onReceive(store.$purchased) { _ in tester.premium = store.premium }
        .task { await tester.detectOperator(plmn: router.plmnNumeric) }
        .onChange(of: router.plmnNumeric) { p in Task { await tester.detectOperator(plmn: p) } }
        .sheet(isPresented: $showResults) { SpeedResultsView().environmentObject(tester) }
        .sheet(isPresented: $showServers) { SpeedServersView().environmentObject(tester) }
    }

    private var operatorPicker: some View {
        HStack(spacing: 8) {
            ForEach([SpeedOperator.auto]) { op in
                let on = tester.operatorChoice == op
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { tester.operatorChoice = op }
                } label: {
                    VStack(spacing: 1) {
                        Text(op.title).font(.pulse(size: 14, weight: on ? .semibold : .regular))
                        if op == .auto, let d = tester.detectedOperator {
                            Text(d.title).font(.pulse(size: 10)).foregroundColor(Theme.mint)
                        }
                    }
                    .foregroundColor(Theme.text)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .glass(cornerRadius: 14, highlighted: on)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var serverRow: some View {
        Button { showServers = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "server.rack").foregroundColor(Theme.cyan)
                VStack(alignment: .leading, spacing: 2) {
                    Text("السيرفر").font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                    Text(tester.selectedServer.map { $0.label + ($0.distance.map { String(format: " · %.0f كم", $0) } ?? "") }
                         ?? (tester.effectiveOperator == .any ? "الأقرب تلقائي" : "أقرب سيرفر \(tester.effectiveOperator.title) تلقائي"))
                        .font(.pulse(size: 15, weight: .semibold)).foregroundColor(Theme.text).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.left").foregroundColor(Theme.secondaryText)
            }
            .padding(14)
            .glass(cornerRadius: 18)
        }
        .buttonStyle(.plain)
        .disabled(tester.isRunning)
    }

    private var gaugeValue: Double {
        tester.liveMbps > 0 ? tester.liveMbps : (tester.downloadMbps ?? 0)
    }

    private var gaugeCard: some View {
        // 120Hz: الأرقام تنزلق بين القراءات، والحلقات تتنفس وقت الفحص
        TimelineView(.animation(paused: !tester.isRunning)) { ctx in
            let live: Double? = {
                switch tester.phase {
                case .download: return smoother.next(target: tester.liveMbps, at: ctx.date)
                case .upload: return upSmoother.next(target: tester.liveMbps, at: ctx.date)
                default: return tester.downloadMbps
                }
            }()
            VStack(spacing: 22) {
                PulseHero(value: live,
                          label: tester.phase == .upload ? "ميقابت/ث رفع" : (tester.isRunning && tester.phase != .download ? tester.phaseTitle : "ميقابت/ث تنزيل"),
                          running: tester.isRunning, date: ctx.date,
                          progress: { () -> Double? in
                              switch tester.phase {
                              case .download, .upload:
                                  return tester.transferStart.map { min(1, max(0, ctx.date.timeIntervalSince($0) / tester.testSeconds)) } ?? 0
                              case .finding, .ping: return 0
                              case .done: return 1
                              default: return nil
                              }
                          }(),
                          tint: tester.phase == .upload ? Theme.purple : Theme.accent)
                HStack(spacing: 0) {
                    pulseStat(tester.phase == .upload ? fmtSpeed(live) : fmtSpeed(tester.uploadMbps), "رفع", accent: tester.phase == .upload)
                    Rectangle().fill(Theme.line).frame(width: 1, height: 36)
                    pulseStat(tester.pingMs.map { String(format: "%.0f", $0) } ?? "—", "بنق ms", accent: true)
                    Rectangle().fill(Theme.line).frame(width: 1, height: 36)
                    pulseStat(tester.jitterMs.map { String(format: "%.0f", $0) } ?? "—", "تذبذب ms", accent: false)
                }
                PingPulseBars(samples: tester.pingSamples)
                Text(tester.serverLabel ?? (tester.region == .auto ? "Cloudflare (الأقرب)" : "سيرفر \(tester.region.title)"))
                    .font(.pulse(size: 12))
                    .foregroundColor(Theme.secondaryText)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
    }

    private func fmtSpeed(_ v: Double?) -> String {
        guard let v else { return "—" }
        return String(format: v >= 100 ? "%.0f" : (v >= 10 ? "%.1f" : "%.2f"), v)
    }

    private func pulseStat(_ value: String, _ label: String, accent: Bool) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.pulse(size: 30, weight: .light))
                .foregroundColor(accent && value != "—" ? Theme.accent : Theme.text)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .environment(\.layoutDirection, .leftToRight)
            Text(label).font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var metrics: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            MetricTile(title: "التحميل", value: fmt(tester.downloadMbps), unit: "Mbps", icon: "arrow.down", tint: Theme.cyan)
            MetricTile(title: "الرفع", value: fmt(tester.uploadMbps), unit: "Mbps", icon: "arrow.up", tint: Theme.purple)
            MetricTile(title: "البنق", value: fmt(tester.pingMs, "%.0f"), unit: "ms", icon: "bolt.fill", tint: Theme.orange)
            MetricTile(title: "التذبذب", value: fmt(tester.jitterMs, "%.0f"), unit: "ms", icon: "waveform.path", tint: Theme.mint)
        }
    }

    private var startButton: some View {
        let fresh = tester.downloadMbps == nil && tester.pingMs == nil
        return Button {
            if tester.isRunning { tester.stop() } else { tester.start() }
        } label: {
            Image(systemName: tester.isRunning ? "stop.fill" : (fresh ? "play.fill" : "arrow.clockwise"))
                .font(.system(size: 26, weight: .medium))
                .foregroundColor(Theme.accent)
                .frame(width: 76, height: 76)
                .background(Circle().fill(Theme.accent.opacity(0.08)))
                .overlay(Circle().stroke(Theme.accent, lineWidth: 1.5))
        }
        .buttonStyle(PressScaleStyle())
        .frame(maxWidth: .infinity)
        .accessibilityLabel(tester.isRunning ? "إيقاف الاختبار" : (fresh ? "ابدأ الاختبار" : "ابدأ من جديد"))
    }
}

// MARK: - بلايستيشن

struct PlayStationView: View {
    @EnvironmentObject var net: NetworkStatus
    @EnvironmentObject var router: RouterController
    @EnvironmentObject var model: PlayStationModel
    @EnvironmentObject var mtu: MTUTester
    @Environment(\.horizontalSizeClass) private var hSize
    @AppStorage("psIP") private var psIP = ""
    @StateObject private var ps = PS5Model()
    @AppStorage("routerIP") private var routerIP = "192.168.8.1"

    private var gateway: String { routerIP.isEmpty ? net.gatewayGuess : routerIP }

    var body: some View {
        ScreenScroll {
            ScreenHeader(title: "بلايستيشن", subtitle: "البورتات و NAT و MTU")
            LazyVGrid(columns: twoColumns(hSize == .regular), alignment: .leading, spacing: 16) {
                PS5StabilityCard(ps: ps)
                if router.supportsHiLink { PS5StaticIPCard(model: ps) }
                if router.supportsCellular { BandGameTestCard() }
                devicesCard
                if !model.verdict.isEmpty { verdictCard }
                if model.publicIP != nil || model.routerExternalIP != nil { ipCard }
                upnpCard
                PortsCard()
                if !model.portResults.isEmpty { portsCard }
                mtuCard
                officialCard
            }
        }
        .task { if router.connected && ps.info == nil { await ps.load(router: router) } }
    }

    private var devicesCard: some View {
        GlassCard(title: "الأجهزة", icon: "gamecontroller.fill") {
            VStack(alignment: .leading, spacing: 8) {
                Text("IP البلايستيشن").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                GlassField(placeholder: "مثال 192.168.8.20", text: $psIP)
                Text("IP الراوتر").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                GlassField(placeholder: net.gatewayGuess, text: $routerIP)
                Text("IP البلايستيشن تلقاه في: الإعدادات ← الشبكة ← حالة الاتصال.")
                    .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                Button {
                    hideKeyboard()
                    Task { await model.run(psIP: psIP, gateway: gateway) }
                } label: {
                    HStack(spacing: 8) {
                        if model.isRunning { ProgressView().tint(Theme.accent) }
                        Text(model.isRunning ? "جاري الفحص..." : "افحص البورتات و NAT")
                    }
                }
                .buttonStyle(PrimaryGlassButtonStyle())
                .disabled(model.isRunning || !net.isWiFi)
                .padding(.top, 4)
                if !net.isWiFi {
                    Text("لازم تكون على نفس الواي فاي حق البلايستيشن.")
                        .font(.pulse(size: 13)).foregroundColor(Theme.orange)
                }
            }
        }
    }

    private var verdictCard: some View {
        GlassCard(title: "النتيجة", icon: "checkmark.seal.fill", highlighted: true) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(model.verdict, id: \.self) { line in
                    Text(line).font(.pulse(size: 15)).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var ipCard: some View {
        GlassCard(title: "عناوين IP", icon: "number") {
            VStack(spacing: 10) {
                InfoRow(label: "IP العام", value: model.publicIP ?? "—")
                InfoRow(label: "IP الراوتر الخارجي", value: model.routerExternalIP ?? "—")
                InfoRow(label: "أقرب سيرفر Cloudflare", value: model.colo ?? "—")
            }
        }
    }

    private var upnpCard: some View {
        GlassCard(title: "البورتات المفتوحة في الراوتر", icon: "door.left.hand.open") {
            if model.mappings.isEmpty {
                if router.forwards.isEmpty {
                    Text("اتصل بالراوتر من تبويب الراوتر، واضغط ↻ في \"بورتات الألعاب\" عشان أقرأ البورتات من الراوتر مباشرة.")
                        .font(.pulse(size: 14)).foregroundColor(Theme.secondaryText)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(router.forwards) { f in
                            let isPS = !psIP.isEmpty && f.ip == psIP
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(f.kind == "sa" ? "\(f.proto) \(f.lan)" : "\(f.proto) \(f.wan) → \(f.ip):\(f.lan)")
                                        .font(.pulse(size: 14, weight: .semibold, design: .monospaced)).foregroundColor(Theme.text)
                                        .environment(\.layoutDirection, .leftToRight)
                                    Text([f.name, f.kindTitle].filter { !$0.isEmpty }.joined(separator: " • "))
                                        .font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                                }
                                Spacer()
                                if isPS { Image(systemName: "gamecontroller.fill").foregroundColor(Theme.cyan) }
                            }
                        }
                        Text("من الراوتر مباشرة • UPnP: \(router.upnp["UpnpStatus"] == "1" ? "مفعّل" : (router.upnp.isEmpty ? "—" : "مقفل"))")
                            .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                    }
                }
            } else {
                VStack(spacing: 10) {
                    ForEach(model.mappings) { m in
                        let isPS = !psIP.isEmpty && m.internalClient == psIP
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(m.proto) \(m.externalPort) → \(m.internalClient):\(m.internalPort)")
                                    .font(.pulse(size: 14, weight: .semibold, design: .monospaced))
                                    .foregroundColor(Theme.text)
                                    .environment(\.layoutDirection, .leftToRight)
                                if !m.description.isEmpty {
                                    Text(m.description).font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                                }
                            }
                            Spacer()
                            if isPS { Image(systemName: "gamecontroller.fill").foregroundColor(Theme.cyan) }
                        }
                    }
                }
            }
        }
    }

    private var portsCard: some View {
        GlassCard(title: "بورتات البلايستيشن نفسه", icon: "cable.connector") {
            VStack(spacing: 10) {
                ForEach(model.portResults) { r in
                    HStack {
                        Text("TCP \(r.port.port)").font(.pulse(size: 14, design: .monospaced)).foregroundColor(Theme.text)
                        Text(r.port.label).font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                        Spacer()
                        Image(systemName: r.open ? "checkmark.circle.fill" : "xmark.circle")
                            .foregroundColor(r.open ? Theme.green : Theme.secondaryText)
                    }
                }
                Text("طبيعي تطلع أغلبها مغلقة على الجهاز نفسه؛ المهم بورتات الراوتر. 9295 يفتح إذا Remote Play مفعّل.")
                    .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            }
        }
    }

    private var mtuCard: some View {
        GlassCard(title: "أفضل MTU", icon: "ruler") {
            VStack(alignment: .leading, spacing: 10) {
                if let best = mtu.bestMTU {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(best)")
                            .font(.pulse(size: 44, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(Theme.green)
                        Spacer()
                    }
                    Text(best >= 1500
                         ? "شبكتك تتحمل 1500، خل MTU في البلايستيشن تلقائي."
                         : "حط MTU يدوي = \(best) في البلايستيشن.")
                        .font(.pulse(size: 15)).foregroundColor(Theme.text)
                    Button {
                        Task { await router.setMTU(best) }
                    } label: {
                        Text("ثبّت \(best) في الراوتر").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryGlassButtonStyle())
                    if let st = router.mtuStatus {
                        Text(st).font(.pulse(size: 13)).foregroundColor(Theme.text)
                    }
                }
                if let e = mtu.error { Text(e).font(.pulse(size: 13)).foregroundColor(Theme.orange) }
                if !mtu.log.isEmpty {
                    Text(mtu.log.joined(separator: "  "))
                        .font(.pulse(size: 11, design: .monospaced))
                        .foregroundColor(Theme.secondaryText)
                }
                Button {
                    Task { await mtu.run() }
                } label: {
                    HStack(spacing: 8) {
                        if mtu.isRunning { ProgressView().tint(Theme.text) }
                        Text(mtu.isRunning ? "جاري الاختبار..." : "اختبر أفضل MTU")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryGlassButtonStyle())
                .disabled(mtu.isRunning)
                Text("البلايستيشن 5: الإعدادات ← الشبكة ← الإعدادات ← إعداد اتصال الإنترنت ← شبكتك ← الإعدادات المتقدمة ← MTU ← يدوي.")
                    .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            }
        }
    }

    private var officialCard: some View {
        GlassCard(title: "بورتات PSN الرسمية", icon: "list.bullet.rectangle") {
            VStack(alignment: .leading, spacing: 10) {
                Text(PSCatalog.officialText)
                    .font(.pulse(size: 14, design: .monospaced))
                    .foregroundColor(Theme.text)
                    .environment(\.layoutDirection, .leftToRight)
                Button("انسخ البورتات") { UIPasteboard.general.string = PSCatalog.officialText }
                    .buttonStyle(SecondaryGlassButtonStyle())
            }
        }
    }
}

// MARK: - DNS

struct DNSView: View {
    @EnvironmentObject var net: NetworkStatus
    @EnvironmentObject var router: RouterController
    @EnvironmentObject var bench: DNSBenchmark
    @Environment(\.horizontalSizeClass) private var hSize
    @AppStorage("dns1") private var dns1 = "1.1.1.1"
    @AppStorage("dns2") private var dns2 = "1.0.0.1"
    @AppStorage("routerIP") private var routerIP = "192.168.8.1"
    @AppStorage("autoApplyDNS") private var autoApply = false

    private var best: DNSResult? {
        bench.results.first { $0.medianMs != nil }
    }
    private var maxMs: Double { bench.results.compactMap(\.medianMs).max() ?? 1 }

    /// يثبت الـ DNS في الراوتر مباشرة (يسجل دخول تلقائي بالباسورد المحفوظ)
    private func sendToRouter(_ r: DNSResolver) {
        guard router.supportsHiLink else {
            UIPasteboard.general.string = r.isRouter ? "" : "\(r.primary)\n\(r.secondary == "—" ? "" : r.secondary)"
            router.status = "نسخت لك العناوين. ثبّتها من صفحة \(router.detected?.name ?? "الراوتر") (تبويب الراوتر ← صفحة الراوتر) في إعدادات DNS/LAN."
            return
        }
        if r.isRouter {
            Task { await router.setAutoDNS() }
            return
        }
        dns1 = r.primary
        dns2 = r.secondary == "—" ? "" : r.secondary
        Task { await router.applyDNS(primary: dns1, secondary: dns2) }
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScreenScroll {
            ScreenHeader(title: "أفضل DNS", subtitle: "\(DNSCatalog.resolvers.count) شركة عالمية + الراوتر")

            Button {
                Task {
                    await bench.run(gateway: routerIP.isEmpty ? net.gatewayGuess : routerIP)
                    if autoApply, let b = best { sendToRouter(b.resolver) }
                }
            } label: {
                HStack(spacing: 8) {
                    if bench.isRunning { ProgressView().tint(Theme.accent) }
                    Text(bench.isRunning ? "جاري اختبار السيرفرات..." : "اختبر كل سيرفرات DNS")
                }
            }
            .buttonStyle(PrimaryGlassButtonStyle())
            .disabled(bench.isRunning)

            if bench.isRunning { GlassProgressBar(value: bench.progress) }

            Toggle(isOn: $autoApply) {
                Text("ثبّت الأفضل في الراوتر تلقائي بعد الفحص")
                    .font(.pulse(size: 15)).foregroundColor(Theme.text)
            }
            .tint(Theme.cyan)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glass(cornerRadius: 18)

            if router.isBusy || router.status != nil {
                HStack(alignment: .top, spacing: 8) {
                    if router.isBusy { ProgressView().tint(Theme.text) }
                    Text(router.status ?? "").font(.pulse(size: 14)).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .glass(cornerRadius: 18, highlighted: true)
            }

            if let best, !bench.isRunning {
                GlassCard(title: "الأفضل لك", icon: "rosette", highlighted: true) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(best.resolver.name).font(.pulse(size: 26, weight: .bold)).foregroundColor(Theme.text)
                        Text(best.resolver.isRouter ? "\(best.resolver.primary) (تلقائي من مزود الخدمة)" : "\(best.resolver.primary)   \(best.resolver.secondary)")
                            .font(.pulse(size: 15, design: .monospaced)).foregroundColor(Theme.text)
                            .environment(\.layoutDirection, .leftToRight)
                        Text(String(format: "%.0f ms • نجاح %.0f%%", best.medianMs ?? 0, best.successRate * 100))
                            .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                        HStack(spacing: 8) {
                            Button("ثبّته في الراوتر") { sendToRouter(best.resolver) }
                                .buttonStyle(SecondaryGlassButtonStyle())
                                .disabled(router.isBusy)
                            Button("انسخ") {
                                UIPasteboard.general.string = "\(best.resolver.primary)\n\(best.resolver.secondary)"
                            }
                            .buttonStyle(SecondaryGlassButtonStyle())
                        }
                    }
                }
            }

            if !bench.results.isEmpty {
                LazyVGrid(columns: twoColumns(hSize == .regular, minimum: 300), spacing: 10) {
                    ForEach(Array(bench.results.enumerated()), id: \.element.id) { index, r in
                        DNSRow(rank: index + 1, result: r, maxMs: maxMs, onManual: r.resolver.isRouter ? nil : {
                            bench.draftName = r.resolver.name
                            bench.draftPrimary = r.resolver.primary
                            bench.draftSecondary = r.resolver.secondary == "—" ? "" : r.resolver.secondary
                            withAnimation { proxy.scrollTo("customDNS", anchor: .top) }
                            Task { await bench.testCustom(name: bench.draftName, primary: bench.draftPrimary, secondary: bench.draftSecondary) }
                        })
                            .contextMenu {
                                Button("ثبّته في الراوتر") { sendToRouter(r.resolver) }
                                if !r.resolver.isRouter {
                                    Button("انسخ العناوين") {
                                        UIPasteboard.general.string = "\(r.resolver.primary)\n\(r.resolver.secondary)"
                                    }
                                }
                            }
                    }
                }
            }

            CustomDNSCard(apply: sendToRouter)
                .id("customDNS")

            if router.supportsHiLink {
                CurrentDNSCard()
                DMZCard()
            }

            GlassCard(title: "كيف أغيّر الـ DNS؟", icon: "questionmark.circle") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("البلايستيشن 5: الإعدادات ← الشبكة ← الإعدادات ← إعداد اتصال الإنترنت ← شبكتك ← الإعدادات المتقدمة ← إعدادات DNS ← يدوي.")
                    Text("الآيفون: الإعدادات ← Wi-Fi ← زر (i) ← إعداد DNS ← يدوي.")
                    Text("أو ثبّته في الراوتر من تبويب الراوتر عشان يطبق على كل الأجهزة.")
                }
                .font(.pulse(size: 14))
                .foregroundColor(Theme.secondaryText)
            }
        }
        }
    }
}

struct DNSRow: View {
    let rank: Int
    let result: DNSResult
    let maxMs: Double
    var onManual: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("\(rank)")
                    .font(.pulse(size: 15, weight: .bold, design: .rounded))
                    .foregroundColor(Theme.text)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.white.opacity(rank <= 3 ? 0.25 : 0.1)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(result.resolver.name).font(.pulse(size: 15, weight: .semibold)).foregroundColor(Theme.text)
                    Text(result.resolver.primary).font(.pulse(size: 12, design: .monospaced)).foregroundColor(Theme.secondaryText)
                }
                Spacer()
                if let ms = result.medianMs {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(String(format: "%.0f ms", ms))
                            .font(.pulse(size: 16, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(Theme.text)
                        Text(String(format: "%.0f%%", result.successRate * 100))
                            .font(.pulse(size: 11))
                            .foregroundColor(result.successRate < 0.9 ? Theme.orange : Theme.secondaryText)
                    }
                } else {
                    Text("ما رد").font(.pulse(size: 14)).foregroundColor(.red)
                }
                if let onManual {
                    Button(action: onManual) {
                        Label("يدوي", systemImage: "arrow.down.circle.fill")
                            .font(.pulse(size: 12, weight: .semibold))
                            .foregroundColor(Theme.cyan)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(Capsule().fill(Theme.cyan.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                }
            }
            if let ms = result.medianMs {
                GeometryReader { geo in
                    Capsule()
                        .fill(color(ms))
                        .frame(width: max(6, geo.size.width * ms / maxMs), height: 5)
                }
                .frame(height: 5)
            }
        }
        .padding(14)
        .glass(cornerRadius: 20)
    }

    private func color(_ ms: Double) -> Color {
        ms < 30 ? Theme.green : (ms < 80 ? Theme.orange : Color.red)
    }
}

// MARK: - الراوتر

struct RouterView: View {
    @EnvironmentObject var router: RouterController
    @EnvironmentObject var store: StoreManager
    @AppStorage("routerIP") private var routerIP = "192.168.8.1"
    @AppStorage("dns1") private var dns1 = "1.1.1.1"
    @AppStorage("dns2") private var dns2 = "1.0.0.1"
    @State private var showDNS = false
    @State private var showAdvanced = false
    @State private var showLog = false
    @State private var showModes = false
    @State private var showWeb = false
    @State private var showCell = false
    @State private var showAlign = false
    @State private var showSignal = false
    @State private var showWiFi = false

    private var ip: String { routerIP.isEmpty ? "192.168.8.1" : routerIP }

    @Environment(\.horizontalSizeClass) private var hSize

    private var webPanel: some View {
        ZStack(alignment: .topLeading) {
                WebViewContainer(webView: router.webView)
                if !router.pageOpened {
                    VStack(spacing: 10) {
                        Image(systemName: "network").font(.pulse(size: 34)).foregroundColor(Theme.cyan)
                        Text("صفحة الراوتر مقفلة").font(.pulse(size: 16, weight: .semibold)).foregroundColor(Theme.text)
                        Text("اضغط \"اتصال\" في بيانات الراوتر عشان تفتحها.")
                            .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.base.opacity(0.92))
                }
                if router.isLoading { ProgressView().tint(.gray).frame(maxWidth: .infinity, maxHeight: .infinity) }
                HStack(spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) { router.fullScreen.toggle() }
                    } label: {
                        Image(systemName: router.fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.pulse(size: 15, weight: .bold))
                            .foregroundColor(Theme.text)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(Theme.base.opacity(0.75)))
                    }
                    .accessibilityLabel(router.fullScreen ? "تصغير" : "تكبير")
                    if router.fullScreen {
                        Button { router.webView.goBack() } label: {
                            Image(systemName: "chevron.forward")
                                .font(.pulse(size: 15, weight: .bold))
                                .foregroundColor(Theme.text)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(Theme.base.opacity(0.75)))
                        }
                        .accessibilityLabel("رجوع")
                        Button { router.webView.reload() } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.pulse(size: 15, weight: .bold))
                                .foregroundColor(Theme.text)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(Theme.base.opacity(0.75)))
                        }
                        .accessibilityLabel("تحديث")
                    }
                }
                .padding(10)
            }
        .clipShape(RoundedRectangle(cornerRadius: router.fullScreen ? 16 : 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.opacity(0.2), lineWidth: 1))
    }

    var body: some View {
        Group {
            if router.fullScreen {
                webPanel
                    .padding(.horizontal, 6)
                    .padding(.bottom, 8)
            } else {
                // كل التبويب ينسحب، وصفحة الراوتر لها طول ثابت (عشان ما تتزاحم وتعلق)
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
            ScreenHeader(title: "الراوتر", subtitle: "سجّل دخولك وثبّت الـ DNS") {
                HStack(spacing: 8) {
                    Button { showAdvanced = true } label: {
                        Image(systemName: "slider.horizontal.3").frame(width: 20)
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                    .accessibilityLabel("متقدم")
                    #if !STORE
                    Button { showLog = true } label: {
                        Image(systemName: router.recording ? "record.circle.fill" : "record.circle")
                            .foregroundColor(router.recording ? Theme.bad : Theme.text)
                            .frame(width: 20)
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                    .accessibilityLabel("سجل الأوامر")
                    #endif
                    Button { router.open(ip: ip) } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 20)
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                    .accessibilityLabel("فتح الصفحة")
                }
            }

            RouterCredentialsCard()

            if !router.supportsHiLink {
                GlassCard(title: "التحكم في \(router.detected?.name ?? "الراوتر")", icon: "info.circle") {
                    Text("التحكم المباشر (DNS والبورتات والإشارة) متاح الحين لراوترات هواوي و ZOWEE. مع هالجهاز تقدر تفتح صفحته من تحت والتطبيق يعبّي الباسورد المحفوظ، وكل أدوات الفحص والسرعة والـ DNS تشتغل عادي. دعم مودمات الألياف بالتفصيل يجي بالتحديثات.")
                        .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                }
            }

            if store.unlocked && router.supportsHiLink {
            GlassCard {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { showDNS.toggle() }
                } label: {
                    HStack {
                        Image(systemName: "globe").foregroundColor(Theme.cyan)
                        Text("تثبيت DNS في الراوتر").font(.pulse(size: 16, weight: .semibold))
                        Spacer()
                        Image(systemName: "chevron.down").rotationEffect(.degrees(showDNS ? 180 : 0))
                    }
                    .foregroundColor(Theme.text)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showDNS {
                    HStack(spacing: 8) {
                        GlassField(placeholder: "الأساسي", text: $dns1)
                        GlassField(placeholder: "الاحتياطي", text: $dns2)
                    }
                    HStack(spacing: 8) {
                        Menu {
                            ForEach(DNSCatalog.resolvers, id: \.name) { r in
                                Button(r.name) {
                                    dns1 = r.primary
                                    dns2 = r.secondary == "—" ? "" : r.secondary
                                }
                            }
                        } label: {
                            Text("اختر شركة")
                                .font(.pulse(size: 15, weight: .semibold))
                                .foregroundColor(Theme.text)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .glassCapsule()
                        }
                        Button {
                            hideKeyboard()
                            Task { await router.applyDNS(primary: dns1, secondary: dns2) }
                        } label: {
                            HStack(spacing: 6) {
                                if router.isBusy { ProgressView().tint(Theme.accent) }
                                Text("ثبّت")
                            }
                        }
                        .buttonStyle(PrimaryGlassButtonStyle())
                        .disabled(router.isBusy || dns1.isEmpty)
                    }
                    Text("إذا حفظت الباسورد فوق، التطبيق يسجل دخول ويثبّت تلقائي.")
                        .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                }
            }

            }

            if router.supportsCellular {
            Button { showSignal = true } label: {
                HStack {
                    Image(systemName: "antenna.radiowaves.left.and.right").foregroundColor(Theme.cyan)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("إشارة الراوتر").font(.pulse(size: 16, weight: .semibold))
                        Text("الإشارة، البرج، دمج الترددات، وضع الشبكة").font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                    }
                    Spacer()
                    Text(RouterController.modeName(router.netMode["NetworkMode"]))
                        .font(.pulse(size: 13, weight: .semibold)).foregroundColor(Theme.green)
                    Image(systemName: "chevron.left")
                }
                .foregroundColor(Theme.text)
                .padding(16)
                .glass(cornerRadius: 24)
            }
            .buttonStyle(.plain)
            }

            if !store.unlocked {
                PaywallView().frame(maxWidth: .infinity).glass(cornerRadius: 24)
            }

            if let s = router.status {
                Text(s)
                    .font(.pulse(size: 13))
                    .foregroundColor(Theme.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

                        if store.unlocked {
                        if router.supportsHiLink {
                        Button { showWiFi = true } label: {
                            HStack {
                                Image(systemName: "wifi").foregroundColor(Theme.cyan)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("الواي فاي").font(.pulse(size: 16, weight: .semibold))
                                    Text("الشبكات، دمج 2.4/5GHz، الأجهزة وقوتها").font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "chevron.left")
                            }
                            .foregroundColor(Theme.text)
                            .padding(16)
                            .glass(cornerRadius: 24)
                        }
                        .buttonStyle(.plain)

                        }
                        if router.supportsCellular {
                        Button { showAlign = true } label: {
                            HStack {
                                Image(systemName: "location.north.line.fill").foregroundColor(Theme.cyan)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("توجيه الأنتينا").font(.pulse(size: 16, weight: .semibold))
                                    Text("بوصلة + رادار + خريطة الأبراج").font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "chevron.left")
                            }
                            .foregroundColor(Theme.text)
                            .padding(16)
                            .glass(cornerRadius: 24)
                        }
                        .buttonStyle(.plain)

                        }
                        Button { showWeb = true } label: {
                            HStack {
                                Image(systemName: "safari").foregroundColor(Theme.cyan)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("صفحة الراوتر").font(.pulse(size: 16, weight: .semibold))
                                    Text(router.pageOpened ? "مفتوحة • اضغط عشان تتصفح" : "اضغط عشان تفتحها وتتصفح")
                                        .font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "chevron.left")
                            }
                            .foregroundColor(Theme.text)
                            .padding(16)
                            .glass(cornerRadius: 24)
                        }
                        .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 16)
                    .frame(maxWidth: 1400)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .sheet(isPresented: $showWiFi) {
            WiFiView().environmentObject(router)
        }
        .fullScreenCover(isPresented: $showSignal) {
            RouterSignalView()
                .environmentObject(router)
                .environmentObject(store)
        }
        .fullScreenCover(isPresented: $showAlign) {
            AntennaAlignView()
                .environmentObject(router)
        }
        .sheet(isPresented: $showCell) {
            ConnectedCellView()
                .environmentObject(router)
        }
        .fullScreenCover(isPresented: $showWeb) {
            RouterBrowserView()
                .environmentObject(router)
        }
        .sheet(isPresented: $showAdvanced) {
            RouterAdvancedView()
                .environmentObject(router)
        }
        .sheet(isPresented: $showModes) {
            NetworkModeView()
                .environmentObject(router)
        }
        .sheet(isPresented: $showLog) {
            NetLogView()
                .environmentObject(router)
        }
    }
}

// MARK: - إعدادات الراوتر المتقدمة

private func signalNumber(_ s: String?) -> Double? {
    guard let s else { return nil }
    let cleaned = s.filter { "-0123456789.".contains($0) }
    return Double(cleaned)
}

struct Quality {
    let text: String
    let color: Color
}

func quality(_ value: Double?, excellent: Double, good: Double, fair: Double) -> Quality? {
    guard let v = value else { return nil }
    if v >= excellent { return Quality(text: "ممتاز", color: Theme.green) }
    if v >= good { return Quality(text: "جيد", color: Theme.mint) }
    if v >= fair { return Quality(text: "متوسط", color: Theme.orange) }
    return Quality(text: "ضعيف", color: .red)
}

struct SignalTile: View {
    let title: String
    let raw: String?
    let q: Quality?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.pulse(size: 12, weight: .medium)).foregroundColor(Theme.secondaryText)
            Text(raw ?? "—")
                .font(.pulse(size: 20, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .monospacedDigit()
                .foregroundColor(Theme.text)
                .environment(\.layoutDirection, .leftToRight)
                .numericTransition()
            if let q {
                Text(q.text).font(.pulse(size: 12, weight: .semibold)).foregroundColor(q.color)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glass(cornerRadius: 18)
    }
}

struct RouterAdvancedView: View {
    @EnvironmentObject var router: RouterController
    @Environment(\.presentationMode) private var presentationMode
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var selectedBands: Set<Int> = []
    @State private var confirmReboot = false
    @State private var loaded = false

    private struct ModeOption: Hashable { let code: String; let title: String }
    private var modes: [ModeOption] {
        if !router.accessModes.isEmpty {
            var codes = router.accessModes
            if !codes.contains("00") { codes.insert("00", at: 0) }
            return codes.map { ModeOption(code: $0, title: RouterController.modeName($0)) }
        }
        return [ModeOption(code: "00", title: "تلقائي"), ModeOption(code: "08", title: "5G"),
                ModeOption(code: "03", title: "4G فقط"), ModeOption(code: "0302", title: "4G + 3G")]
    }

    var body: some View {
        ZStack {
            GlassBackground()
            ScreenScroll {
                ScreenHeader(title: "إعدادات متقدمة", subtitle: router.operatorName ?? "راوتر هواوي") {
                    Button("تم") { presentationMode.wrappedValue.dismiss() }
                        .buttonStyle(SecondaryGlassButtonStyle())
                }

                if let e = router.advancedError {
                    GlassCard(title: "تنبيه", icon: "exclamationmark.triangle.fill", highlighted: true) {
                        Text(e).font(.pulse(size: 15)).foregroundColor(Theme.text)
                        Button("أعد المحاولة") { Task { await router.loadAdvanced() } }
                            .buttonStyle(SecondaryGlassButtonStyle())
                    }
                }

                if let s = router.advancedStatus {
                    Text(s).font(.pulse(size: 13)).foregroundColor(Theme.text)
                }

                LazyVGrid(columns: twoColumns(hSize == .regular), alignment: .leading, spacing: 16) {
                    signalCard
                    NRSignalCard()
                    modeCard
                    bandCard
                    NRBandCard()
                    PortsCard()
                    DMZCard()
                    infoCard
                    rebootCard
                    RawInfoCard()
                }
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
        .task {
            await router.loadAdvanced()
            selectedBands = RouterBands.parse(router.netMode["LTEBand"])
            loaded = true
            // تحديث الإشارة كل ثانيتين طول ما الصفحة مفتوحة
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if router.advancedError == nil { await router.refreshSignal() }
            }
        }
        .confirmationDialog("إعادة تشغيل الراوتر؟", isPresented: $confirmReboot, titleVisibility: .visible) {
            Button("إعادة التشغيل", role: .destructive) { Task { await router.rebootRouter() } }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("النت بينقطع حوالي دقيقتين.")
        }
    }

    private var signalCard: some View {
        let sig = router.signal
        return GlassCard(title: "الإشارة (مباشر)", icon: "antenna.radiowaves.left.and.right") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                SignalTile(title: "RSRP", raw: sig["rsrp"], q: quality(signalNumber(sig["rsrp"]), excellent: -80, good: -90, fair: -100))
                SignalTile(title: "SINR", raw: sig["sinr"], q: quality(signalNumber(sig["sinr"]), excellent: 20, good: 13, fair: 0))
                SignalTile(title: "RSRQ", raw: sig["rsrq"], q: quality(signalNumber(sig["rsrq"]), excellent: -10, good: -15, fair: -20))
                SignalTile(title: "RSSI", raw: sig["rssi"], q: nil)
            }
            VStack(spacing: 8) {
                InfoRow(label: "الباند", value: sig["band"].map { "B\($0)" } ?? "—")
                InfoRow(label: "PCI", value: sig["pci"] ?? "—")
                InfoRow(label: "Cell ID", value: sig["cell_id"] ?? "—")
                if let dl = sig["dlbandwidth"] { InfoRow(label: "عرض النطاق", value: dl) }
            }
            Text("حرّك الراوتر وراقب SINR و RSRP: كل ما زادت الأرقام (أقرب للصفر في RSRP) كان أفضل.")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
        }
    }

    private var modeCard: some View {
        let current = router.netMode["NetworkMode"]
        return GlassCard(title: "وضع الشبكة", icon: "chart.bar.fill") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(modes, id: \.self) { m in
                    Button {
                        Task { await router.setNetworkMode(m.code) }
                    } label: {
                        Text(m.title)
                            .font(.pulse(size: 14, weight: current == m.code ? .bold : .regular))
                            .foregroundColor(Theme.text)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .glass(cornerRadius: 14, highlighted: current == m.code)
                    }
                    .buttonStyle(.plain)
                }
            }
            if let current, !modes.contains(where: { $0.code == current }) {
                Text("الوضع الحالي: \(current)").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            }
        }
    }

    private var bandCard: some View {
        GlassCard(title: "قفل الباند (LTE)", icon: "lock.fill") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                ForEach(RouterBands.common, id: \.self) { b in
                    let on = selectedBands.contains(b)
                    Button {
                        if on { selectedBands.remove(b) } else { selectedBands.insert(b) }
                    } label: {
                        Text("B\(b)")
                            .font(.pulse(size: 14, weight: on ? .bold : .regular, design: .rounded))
                            .foregroundColor(Theme.text)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .glass(cornerRadius: 12, highlighted: on)
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                Button("الكل") {
                    selectedBands = Set(RouterBands.common)
                    Task { await router.setLTEBands(selectedBands) }
                }
                .buttonStyle(SecondaryGlassButtonStyle())
                Button("ثبّت المختار") { Task { await router.setLTEBands(selectedBands) } }
                    .buttonStyle(PrimaryGlassButtonStyle())
                    .disabled(!loaded || selectedBands.isEmpty)
            }
            Text("تحذير: إذا قفلت على باند ما يغطي منطقتك بينقطع النت. ارجع اضغط \"الكل\".")
                .font(.pulse(size: 13)).foregroundColor(Theme.orange)
        }
    }

    private var infoCard: some View {
        let d = router.deviceInfo
        let imei = d["Imei"].map { $0.count > 4 ? "•••• " + String($0.suffix(4)) : $0 }
        return GlassCard(title: "معلومات الراوتر", icon: "info.circle") {
            VStack(spacing: 8) {
                InfoRow(label: "الموديل", value: d["DeviceName"] ?? "—")
                InfoRow(label: "السوفتوير", value: d["SoftwareVersion"] ?? "—")
                InfoRow(label: "الهاردوير", value: d["HardwareVersion"] ?? "—")
                InfoRow(label: "IP الخارجي", value: d["WanIPAddress"] ?? "—")
                InfoRow(label: "IMEI", value: imei ?? "—")
            }
        }
    }

    private var rebootCard: some View {
        GlassCard(title: "إعادة تشغيل", icon: "power") {
            Text("يفيد إذا النت ثقيل أو بعد تغيير الباند.").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            Button("أعد تشغيل الراوتر") { confirmReboot = true }
                .buttonStyle(SecondaryGlassButtonStyle())
        }
    }
}

// MARK: - قائمة سيرفرات المشغل

struct SpeedServersView: View {
    @EnvironmentObject var tester: SpeedTester
    @Environment(\.presentationMode) private var presentationMode

    var body: some View {
        ZStack {
            GlassBackground()
            ScreenScroll {
                ScreenHeader(title: "السيرفرات", subtitle: tester.effectiveOperator == .any ? "كل الشبكات" : "سيرفرات \(tester.effectiveOperator.title) • الأقرب أول") {
                    Button("تم") { presentationMode.wrappedValue.dismiss() }.buttonStyle(SecondaryGlassButtonStyle())
                }
                Button {
                    tester.selectedServer = nil
                    presentationMode.wrappedValue.dismiss()
                } label: {
                    row(title: "الأقرب تلقائي", sub: "يجرب أقرب السيرفرات بالمسافة ويختار أقرب واحد يرد", on: tester.selectedServer == nil)
                }
                .buttonStyle(.plain)

                if tester.loadingServers {
                    ProgressView().tint(Theme.text).frame(maxWidth: .infinity)
                } else if tester.servers.isEmpty {
                    Text("ما لقيت سيرفرات. جرب مدينة ثانية أو \"الكل\".").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                }
                ForEach(tester.servers) { e in
                    Button {
                        tester.selectedServer = e
                        presentationMode.wrappedValue.dismiss()
                    } label: {
                        row(title: e.label, sub: e.distance.map { String(format: "%.0f كم عنك", $0) } ?? "", on: tester.selectedServer?.id == e.id)
                    }
                    .buttonStyle(.plain)
                }
                Button("حدّث القائمة") { Task { await tester.loadServers() } }
                    .buttonStyle(SecondaryGlassButtonStyle())
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
        .task { if tester.servers.isEmpty { await tester.loadServers() } }
    }

    private func row(title: String, sub: String, on: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.pulse(size: 22))
                .foregroundColor(on ? Theme.mint : Theme.secondaryText)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.pulse(size: 15, weight: .semibold)).foregroundColor(Theme.text)
                if !sub.isEmpty { Text(sub).font(.pulse(size: 12)).foregroundColor(Theme.secondaryText) }
            }
            Spacer()
        }
        .padding(12)
        .glass(cornerRadius: 16, highlighted: on)
    }
}

// MARK: - النتائج المحفوظة

struct SpeedResultsView: View {
    @EnvironmentObject var tester: SpeedTester
    @Environment(\.presentationMode) private var presentationMode
    @State private var confirmClear = false
    @State private var detail: SpeedResult?

    private static let df: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ar")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        ZStack {
            GlassBackground()
            ScreenScroll {
                ScreenHeader(title: "النتائج", subtitle: "\(tester.results.count) اختبار محفوظ") {
                    Button("تم") { presentationMode.wrappedValue.dismiss() }.buttonStyle(SecondaryGlassButtonStyle())
                }
                if tester.results.isEmpty {
                    Text("ما فيه نتائج للحين. كل اختبار يخلص ينحفظ هنا.").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                }
                ForEach(tester.results) { r in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(Self.df.string(from: r.date)).font(.pulse(size: 13, weight: .semibold)).foregroundColor(Theme.text)
                            Spacer()
                            Button { tester.deleteResult(r) } label: { Image(systemName: "trash").foregroundColor(.red) }
                                .buttonStyle(.plain)
                        }
                        Text(([r.operatorName, r.server].filter { !$0.isEmpty }).joined(separator: " • "))
                            .font(.pulse(size: 12)).foregroundColor(Theme.secondaryText).lineLimit(1)
                        if let radio = r.radio {
                            HStack(spacing: 6) {
                                Text(radio.summary).font(.pulse(size: 13, weight: .semibold)).foregroundColor(Theme.accent)
                                    .environment(\.layoutDirection, .leftToRight)
                                if radio.totalMHz > 0 { Text("• \(mhzNumber(radio.totalMHz)) MHz").font(.pulse(size: 12)).foregroundColor(Theme.secondaryText) }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.left").font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                            }
                        }
                        HStack(spacing: 8) {
                            stat("arrow.down", r.down.map { String(format: "%.1f", $0) }, "Mbps", Theme.cyan)
                            stat("arrow.up", r.up.map { String(format: "%.1f", $0) }, "Mbps", Theme.purple)
                            stat("bolt.fill", r.ping.map { String(format: "%.0f", $0) }, "ms", Theme.orange)
                            stat("waveform.path", r.jitter.map { String(format: "%.0f", $0) }, "ms", Theme.mint)
                        }
                    }
                    .padding(14)
                    .glass(cornerRadius: 18)
                    .contentShape(Rectangle())
                    .onTapGesture { detail = r }
                }
                if !tester.results.isEmpty {
                    Button("امسح كل النتائج") { confirmClear = true }
                        .buttonStyle(SecondaryGlassButtonStyle())
                }
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
        .sheet(item: $detail) { r in SpeedResultDetailView(result: r) }
        .confirmationDialog("تمسح كل النتائج؟", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("امسح", role: .destructive) { tester.results = [] }
            Button("إلغاء", role: .cancel) {}
        }
    }

    private func stat(_ icon: String, _ v: String?, _ unit: String, _ c: Color) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).font(.pulse(size: 12)).foregroundColor(c)
            Text(v ?? "—").font(.pulse(size: 16, weight: .bold, design: .rounded)).foregroundColor(Theme.text)
            Text(unit).font(.pulse(size: 10)).foregroundColor(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .environment(\.layoutDirection, .leftToRight)
    }
}

// MARK: - DNS يدوي

struct CustomDNSCard: View {
    @EnvironmentObject var bench: DNSBenchmark
    @EnvironmentObject var router: RouterController
    let apply: (DNSResolver) -> Void
    @State private var error: String?

    private var rank: Int? {
        guard let r = bench.customResult else { return nil }
        return bench.results.firstIndex { $0.resolver == r.resolver }.map { $0 + 1 }
    }

    var body: some View {
        GlassCard(title: "أضف DNS يدوي", icon: "plus.circle") {
            FieldLabel("الاسم (اختياري)")
            GlassField(placeholder: "مثلًا: DNS ألعاب", text: $bench.draftName, keyboard: .default)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    FieldLabel("الأساسي")
                    GlassField(placeholder: "1.1.1.1", text: $bench.draftPrimary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    FieldLabel("الثانوي")
                    GlassField(placeholder: "1.0.0.1", text: $bench.draftSecondary)
                }
            }
            Button {
                hideKeyboard()
                let p = bench.draftPrimary.trimmingCharacters(in: .whitespaces), s2 = bench.draftSecondary.trimmingCharacters(in: .whitespaces)
                guard DNSBenchmark.validIP(p) else { error = "اكتب عنوان أساسي صحيح مثل 1.1.1.1"; return }
                guard s2.isEmpty || DNSBenchmark.validIP(s2) else { error = "العنوان الثانوي غلط"; return }
                error = nil
                Task { await bench.testCustom(name: bench.draftName, primary: p, secondary: s2) }
            } label: {
                HStack(spacing: 6) {
                    if bench.customTesting { ProgressView().tint(Theme.accent) }
                    Text(bench.customTesting ? "أختبره..." : "اختبر")
                }
            }
            .buttonStyle(PrimaryGlassButtonStyle())
            .disabled(bench.customTesting)
            if let error { Text(error).font(.pulse(size: 13)).foregroundColor(.red) }

            if let r = bench.customResult, !bench.customTesting {
                VStack(alignment: .leading, spacing: 6) {
                    Text(r.resolver.name).font(.pulse(size: 17, weight: .bold)).foregroundColor(Theme.text)
                    if let ms = r.medianMs {
                        Text(String(format: "%.0f ms • نجاح %.0f%%", ms, r.successRate * 100) + (rank.map { " • ترتيبه \($0) من \(bench.results.count)" } ?? ""))
                            .font(.pulse(size: 14)).foregroundColor(Theme.text)
                        Text(r.successRate >= 0.9 ? (ms < 40 ? "✅ شغال وسريع، تقدر تثبّته." : "✅ شغال، بس فيه أسرع منه في القائمة.") : "⚠️ يرد أحيانًا بس، ما أنصح فيه.")
                            .font(.pulse(size: 14, weight: .semibold))
                            .foregroundColor(r.successRate >= 0.9 ? Theme.green : Theme.orange)
                    } else {
                        Text("❌ ما رد. هالعنوان ما يشتغل كـ DNS من شبكتك، لا تثبّته.")
                            .font(.pulse(size: 14, weight: .semibold)).foregroundColor(.red)
                    }
                    if let ok = bench.customSecondaryOK {
                        Text(ok ? "الثانوي شغال ✅" : "الثانوي ما رد ❌").font(.pulse(size: 13)).foregroundColor(ok ? Theme.green : .red)
                    }
                    if r.medianMs != nil {
                        Button("ثبّته في الراوتر") { apply(r.resolver) }
                            .buttonStyle(SecondaryGlassButtonStyle())
                            .disabled(router.isBusy)
                    }
                }
                .padding(12)
                .glass(cornerRadius: 16, highlighted: r.medianMs != nil)
            }

            if !bench.custom.isEmpty {
                Text("اللي أضفتها").font(.pulse(size: 13, weight: .semibold)).foregroundColor(Theme.text)
                ForEach(bench.custom, id: \.self) { c in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name).font(.pulse(size: 14, weight: .semibold)).foregroundColor(Theme.text)
                            Text(c.primary + (c.secondary == "—" ? "" : "  " + c.secondary))
                                .font(.pulse(size: 12, design: .monospaced)).foregroundColor(Theme.secondaryText)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                        Spacer()
                        Button { bench.draftName = c.name; bench.draftPrimary = c.primary; bench.draftSecondary = c.secondary == "—" ? "" : c.secondary } label: {
                            Image(systemName: "arrow.clockwise").foregroundColor(Theme.cyan)
                        }.buttonStyle(.plain)
                        Button { apply(c) } label: { Image(systemName: "square.and.arrow.down").foregroundColor(Theme.green) }
                            .buttonStyle(.plain).padding(.horizontal, 8)
                        Button { bench.removeCustom(c) } label: { Image(systemName: "trash").foregroundColor(.red) }
                            .buttonStyle(.plain)
                    }
                    .padding(10)
                    .glass(cornerRadius: 12)
                }
            }
            Text("اللي تضيفه ينحفظ، ويدخل في \"اختبر كل سيرفرات DNS\" مع الباقي.")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
        }
    }
}

/// يلحّق الرقم المعروض بالقراءة الحقيقية بنعومة على كل فريم (60–120Hz)
final class GaugeSmoother {
    private var shown: Double = 0
    private var last = Date()

    func next(target: Double, at now: Date) -> Double {
        let dt = min(max(now.timeIntervalSince(last), 0), 0.1)
        last = now
        // انتقال هادئ: يقترب من القيمة الجديدة خلال ~نص ثانية عشان الرقم ينقرا بالعين
        let k = 1 - exp(-dt / 0.45)
        shown += (target - shown) * k
        if abs(target - shown) < 0.05 { shown = target }
        return shown
    }
}

// MARK: - لوحة السرعة المزدوجة (تحميل + رفع)

struct DualSpeedPanel: View {
    let down: Double?
    let up: Double?
    let ping: Double?
    let jitter: Double?
    let active: SpeedTester.Phase
    let maxValue: Double

    /// الشريط يكبر تلقائي: 500 ثم 1000 ثم 2000
    private func scale(_ v: Double?) -> Double {
        if maxValue > 0 { return maxValue }
        let x = v ?? 0
        return x <= 500 ? 500 : (x <= 1000 ? 1000 : 2000)
    }

    private func fmt(_ v: Double?) -> String {
        guard let v else { return "—" }
        return String(format: v >= 100 ? "%.1f" : "%.2f", v)
    }

    private func card(_ title: String, _ icon: String, _ v: Double?, _ tint: Color, on: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.pulse(size: 12, weight: .bold))
                Text(title).font(.pulse(size: 13, weight: .semibold))
                Spacer()
                if on { Circle().fill(tint).frame(width: 7, height: 7) }
            }
            .foregroundColor(tint)
            Text(fmt(v))
                .font(.pulse(size: 34, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .environment(\.layoutDirection, .leftToRight)
            Text("Mbps").font(.pulse(size: 11)).foregroundColor(Theme.secondaryText)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule().fill(tint).frame(width: g.size.width * CGFloat(min(1, max(0, (v ?? 0) / scale(v)))))
                }
                .environment(\.layoutDirection, .leftToRight)
            }
            .frame(height: 6)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .glass(cornerRadius: 18, highlighted: on)
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                card("تحميل", "arrow.down", down, Theme.cyan, on: active == .download)
                card("رفع", "arrow.up", up, Theme.purple, on: active == .upload)
            }
            HStack {
                stat("بنق", ping, active == .ping)
                Divider().frame(height: 24).background(Color.white.opacity(0.2))
                stat("تذبذب", jitter, false)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .glass(cornerRadius: 14)
        }
    }

    private func stat(_ t: String, _ v: Double?, _ on: Bool) -> some View {
        HStack(spacing: 6) {
            Text(t).font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            Text(v.map { String(format: "%.0f", $0) } ?? "—")
                .font(.pulse(size: 18, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundColor(on ? Theme.orange : Theme.text)
            Text("ms").font(.pulse(size: 11)).foregroundColor(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity)
    }
}


// MARK: - تصميم "نبض حيّ": حلقات السرعة وشريط نبض البنق

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct PulseHero: View {
    let value: Double?
    let label: String
    let running: Bool
    let date: Date
    /// تقدّم الاختبار (0 إلى 1): الدائرة تمشي لين تقفل
    var progress: Double? = nil
    var tint: Color = Theme.accent

    /// المقياس يكبر تلقائي: 500 ثم 1000 ثم 2000
    private var fraction: Double {
        if let progress { return min(1, max(0, progress)) }
        let v = value ?? 0
        let top = v <= 500 ? 500.0 : (v <= 1000 ? 1000 : 2000)
        return min(1, max(0, v / top))
    }

    private var text: String {
        guard let v = value else { return "—" }
        // أثناء الفحص أرقام صحيحة بس، عشان الخانات العشرية ما ترجف
        if running { return String(format: v >= 10 ? "%.0f" : "%.1f", v) }
        return String(format: v >= 100 ? "%.0f" : (v >= 10 ? "%.1f" : "%.2f"), v)
    }

    var body: some View {
        let t = date.timeIntervalSinceReferenceDate
        let breathe = running ? 1 + 0.035 * sin(t * 2.4) : 1
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .stroke(Theme.accent.opacity([0.10, 0.18, 0.30][i]), lineWidth: 1)
                    .scaleEffect([1.0, 0.87, 0.73][i] * (running ? 1 + 0.02 * sin(t * 2.4 - Double(i) * 0.7) : 1))
            }
            Circle()
                .fill(Theme.accent.opacity(0.06))
                .overlay(Circle().stroke(Theme.accent.opacity(0.55), lineWidth: 1.5))
                .scaleEffect(0.59 * breathe)
            // قوس التقدم على الحلقة الخارجية + النقطة اللي تدور معه
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
            GeometryReader { g in
                let r = min(g.size.width, g.size.height) / 2
                let a = (fraction * 360 - 90) * .pi / 180
                Circle()
                    .fill(tint)
                    .frame(width: 10, height: 10)
                    .shadow(color: tint.opacity(0.8), radius: running ? 8 : 0)
                    .position(x: g.size.width / 2 + r * cos(a), y: g.size.height / 2 + r * sin(a))
            }
            .environment(\.layoutDirection, .leftToRight)
            VStack(spacing: 4) {
                Text(text)
                    .font(.pulse(size: 112, weight: .ultraLight))
                    .tracking(-4)
                    .monospacedDigit()
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .environment(\.layoutDirection, .leftToRight)
                Text(label)
                    .font(.pulse(size: 14))
                    .foregroundColor(Theme.secondaryText)
            }
            .padding(.horizontal, 40)
        }
        .frame(width: 320, height: 320)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(text) \(label)")
    }
}

struct PingPulseBars: View {
    let samples: [Double]
    private let count = 26

    private func bar(_ i: Int, pts: [Double], maxV: Double, height: CGFloat) -> some View {
        let idx = i - (count - pts.count)
        let has = idx >= 0
        let h: CGFloat = has ? max(6, CGFloat(pts[idx] / maxV) * height) : 6
        let last = has && idx == pts.count - 1
        let fade: Double = has ? 0.25 + 0.55 * Double(idx + 1) / Double(max(pts.count, 1)) : 0.12
        return Capsule()
            .fill(last ? Theme.accent : Color.white.opacity(fade))
            .frame(width: 4, height: h)
            .frame(maxWidth: .infinity, alignment: .bottom)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                let pts = Array(samples.suffix(count))
                let maxV = max(pts.max() ?? 1, 1)
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(0..<count, id: \.self) { i in
                        bar(i, pts: pts, maxV: maxV, height: g.size.height)
                    }
                }
                .frame(height: g.size.height, alignment: .bottom)
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: samples.count)
            }
            .frame(height: 44)
            .environment(\.layoutDirection, .leftToRight)
            Text(samples.isEmpty ? "نبض البنق يظهر أثناء الفحص" : "نبض البنق · \(samples.count) قراءة")
                .font(.pulse(size: 12))
                .foregroundColor(Theme.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(samples.isEmpty ? "نبض البنق" : "نبض البنق، آخر قراءة \(Int(samples.last ?? 0)) ملي ثانية")
    }
}
